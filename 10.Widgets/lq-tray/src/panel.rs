//! The menu at an icon: a list of rows, some of which do something. While the pointer only rests on
//! the icon, there is just one row, the state. A click adds what can be done.
//!
//! The rows are made anew from the status each time something changes. `rows` says what is in the
//! menu, `draw` paints it, and `App` in main.rs does what an `Action` says.

use crate::draw::{Canvas, Letters};
use crate::icons::{self, Ink};
use crate::networks::Network;
use crate::status::{Link, Status, Widget};

/// Sizes in pixels, for letters of 13 pixels. With larger letters all of it is larger.
const WIDTH: usize = 270;
const ROW: usize = 27;
/// The height of a line between rows
const LINE: usize = 9;
/// Free space above the first row and below the last one
const MARGIN: usize = 4;
/// Free space to the left and to the right of the text
const EDGE: usize = 12;
/// So many networks are shown at a time; the mouse wheel moves the list
const NETWORKS: usize = 10;

/// How a menu looks: two colours from the settings (the others lie between them), and the letters
pub struct Look {
    pub text: u32,
    pub paper: u32,
    pub letters: Letters,
}

impl Look {
    /// One of the sizes above, on this screen
    fn px(&self, size: usize) -> usize {
        ((size as f32 * self.letters.size / 13.0).round() as usize).max(1)
    }

    fn height(&self, row: &Row) -> usize {
        self.px(if *row == Row::Line { LINE } else { ROW })
    }

    /// Which row is at this height of the menu?
    pub fn row_at(&self, rows: &[Row], y: i16) -> Option<usize> {
        let mut bottom = self.px(MARGIN) as i16;
        if y < bottom {
            return None;
        }
        rows.iter().position(|row| {
            bottom += self.height(row) as i16;
            y < bottom
        })
    }

    /// The volume at this point of the slider. The qube doesn't go below 5.
    pub fn volume_at(&self, x: i16) -> u8 {
        let (edge, width) = (self.px(EDGE), self.px(WIDTH));
        let percent = (x.max(0) as usize).saturating_sub(edge) * 100 / (width - 2 * edge);
        percent.clamp(5, 100) as u8
    }

    /// The paper with so much of the text's colour in it, in percent
    fn shade(&self, percent: u32) -> u32 {
        let mix = |shift: u32| {
            let (text, paper) = (self.text >> shift & 0xff, self.paper >> shift & 0xff);
            (text * percent + paper * (100 - percent)) / 100 << shift
        };
        mix(16) | mix(8) | mix(0)
    }
}

/// What a click on a row does
#[derive(Clone, PartialEq, Debug)]
pub enum Action {
    /// Call this service, with its argument, in the widget's qube
    Call(String),
    /// Ask for the list of networks again
    LookAgain,
    /// Ask for the password of this network
    AskPassword(Network),
    /// Show the password as it is typed, or hide it again
    ShowPassword,
    /// Connect to the network that the password is for
    Join,
    /// Leave the password alone and go back to the list
    Back,
    /// Set the volume to where the slider was clicked
    Volume,
}

#[derive(Clone, PartialEq, Debug)]
pub enum Row {
    /// The state, or a question
    Title(String),
    /// A line between rows
    Line,
    /// Something to know
    Note(String),
    /// Something to do
    Button(String, Action),
    Network(Network, Option<Action>),
    Slider(u8),
    /// The password as far as it is typed; dots if the second is false
    Entry(String, bool),
}

/// A network that isn't saved, and the password for it
pub struct Join {
    pub network: Network,
    pub password: String,
    pub visible: bool,
}

impl Join {
    /// Can this be the password? WPA has from 8 to 63 characters.
    pub fn is_ready(&self) -> bool {
        self.network.security == "open" || (8..=63).contains(&self.password.len())
    }

    /// What liteqube.WifiAdd wants to read
    pub fn message(&self) -> String {
        format!("{}\n{}\n{}\n", self.network.hex, self.network.security, self.password)
    }
}

/// What the menu shows besides the status
pub struct Panel {
    pub widget: Widget,
    /// The icon was clicked. Otherwise the pointer only rests on it.
    pub clicked: bool,
    /// None: the list has not come yet
    pub networks: Option<Vec<Network>>,
    /// The first network to show
    pub first: usize,
    /// What went wrong last
    pub problem: Option<&'static str>,
    pub under_mouse: Option<usize>,
    /// Some: the window asks for a password instead of showing the list
    pub join: Option<Join>,
}

impl Panel {
    pub fn new(widget: Widget, clicked: bool) -> Panel {
        Panel { widget, clicked, networks: None, first: 0, problem: None, under_mouse: None, join: None }
    }

    /// Move the list of networks with the mouse wheel
    pub fn scroll(&mut self, down: bool) {
        let last = self.networks.as_ref().map_or(0, |networks| networks.len().saturating_sub(NETWORKS));
        self.first = if down { (self.first + 1).min(last) } else { self.first.saturating_sub(1) };
    }

    /// The rows of the menu. `profiles` are the names of the VPN connections, from the settings.
    pub fn rows(&self, status: &Status, profiles: &str) -> Vec<Row> {
        if let Some(join) = &self.join {
            return self.join_rows(join);
        }
        let call = |text: String, service: String| Row::Button(text, Action::Call(service));
        let mut rows = vec![Row::Title(status.describe(self.widget))];
        if !self.clicked {
            return rows;
        }
        rows.push(Row::Line);
        match self.widget {
            Widget::Wifi if status.wifi.link == Link::Unknown => {}
            Widget::Wifi if status.wifi.link == Link::Off => rows.push(call("Switch WiFi on".into(), "liteqube.WifiSetState+on".into())),
            Widget::Wifi => {
                match &self.networks {
                    None => rows.push(Row::Note("Looking for networks …".into())),
                    Some(networks) => {
                        rows.extend(networks.iter().skip(self.first).take(NETWORKS).map(network_row));
                        if networks.len() > NETWORKS {
                            rows.push(Row::Note(format!("{} networks, scroll for more", networks.len())));
                        }
                        rows.push(Row::Line);
                        rows.push(Row::Button("Look again".into(), Action::LookAgain));
                    }
                }
                rows.push(call("Switch WiFi off".into(), "liteqube.WifiSetState+off".into()));
            }
            Widget::Tor => {}
            Widget::Vpn => {
                for profile in profiles.split_whitespace() {
                    rows.push(call(format!("Connect {profile}"), format!("liteqube.VpnConnect+{profile}")));
                }
                if !profiles.is_empty() && matches!(status.vpn.link, Link::Up | Link::Connecting) {
                    rows.push(call("Disconnect".into(), "liteqube.VpnDisconnect".into()));
                    rows.push(Row::Note("This cuts off the qubes behind it".into()));
                }
            }
            Widget::Sound if !status.sound.known => {}
            Widget::Sound => {
                rows.push(Row::Slider(status.sound.volume));
                let (text, argument) = if status.sound.muted { ("Sound on", "UNMUTE") } else { ("Mute", "MUTE") };
                rows.push(call(text.into(), format!("liteqube.SoundVolume+{argument}")));
            }
        }
        rows.extend(self.problem.map(|problem| Row::Note(problem.into())));
        // no line at the end, when there is nothing to do
        rows.pop_if(|row| *row == Row::Line);
        rows
    }

    fn join_rows(&self, join: &Join) -> Vec<Row> {
        let open = join.network.security == "open";
        let question = if open { format!("{} is open to everybody", join.network.name) } else { format!("Password for {}", join.network.name) };
        let mut rows = vec![Row::Title(question), Row::Line];
        if !open {
            rows.push(Row::Entry(join.password.clone(), join.visible));
            rows.push(Row::Button(if join.visible { "Hide it" } else { "Show it" }.into(), Action::ShowPassword));
        }
        rows.push(if join.is_ready() { Row::Button("Connect".into(), Action::Join) } else { Row::Note("It has 8 to 63 characters".into()) });
        rows.push(Row::Button("Back".into(), Action::Back));
        rows
    }

    pub fn draw(&self, rows: &[Row], look: &Look) -> Canvas {
        let (letters, edge, thin) = (&look.letters, look.px(EDGE), look.px(1));
        let (text, faint, line) = (look.text, look.shade(55), look.shade(18));
        // a single row is only as wide as it has to be
        let width = match rows {
            [Row::Title(title)] => letters.width(1.0, title).ceil() as usize + 2 * edge,
            _ => look.px(WIDTH),
        };
        let mut top = look.px(MARGIN);
        let total = rows.iter().map(|row| look.height(row)).sum::<usize>() + 2 * top;

        let mut canvas = Canvas::new(width, total, 0xff00_0000 | line);
        canvas.rectangle(thin, thin, width - 2 * thin, total - 2 * thin, look.paper);
        let room = width - 2 * edge;
        for (n, what) in rows.iter().enumerate() {
            let row = look.height(what);
            let bottom = top + row * 2 / 3;
            if self.under_mouse == Some(n) && action(what).is_some() {
                canvas.rectangle(thin, top, width - 2 * thin, row, look.shade(12));
            }
            match what {
                Row::Title(title) => canvas.text(letters, 1.0, edge, bottom, room, text, title),
                Row::Line => canvas.rectangle(thin, top + row / 2, width - 2 * thin, thin, line),
                Row::Note(note) => canvas.text(letters, 0.9, edge, bottom, room, faint, note),
                Row::Button(label, _) => canvas.text(letters, 1.0, edge, bottom, room, text, label),
                Row::Network(network, action) => {
                    let (icon, gap) = (look.px(16), look.px(8));
                    canvas.icon(edge, top + (row - icon) / 2, icon, text, |x, y| icons::wifi(1 + network.signal.min(99) / 25, x, y));
                    // the note ends at the right edge, the name has the room between
                    let note = network_note(network);
                    let note_width = letters.width(0.85, note).ceil() as usize;
                    canvas.text(letters, 0.85, edge + room - note_width, bottom, note_width + 1, faint, note);
                    let color = if action.is_some() || network.active { text } else { faint };
                    canvas.text(letters, 1.0, edge + icon + gap, bottom, room - icon - 2 * gap - note_width, color, &network.name);
                }
                Row::Entry(password, visible) => {
                    canvas.rectangle(edge / 2, top + 2 * thin, width - edge, row - 4 * thin, look.shade(30));
                    canvas.rectangle(edge / 2 + thin, top + 3 * thin, width - edge - 2 * thin, row - 6 * thin, look.shade(4));
                    let mut typed = if *visible { password.clone() } else { "•".repeat(password.len()) };
                    // when it is longer than the field, the end is what matters
                    while letters.width(1.0, &typed) > (room - look.px(8)) as f32 {
                        typed.remove(0);
                    }
                    canvas.text(letters, 1.0, edge, bottom, room, text, &(typed + "|"));
                }
                Row::Slider(volume) => {
                    let (middle, end) = (top + row / 2, room * *volume as usize / 100);
                    canvas.rectangle(edge, middle - thin, room, 2 * thin, look.shade(30));
                    canvas.rectangle(edge, middle - thin, end, 2 * thin, text);
                    let knob = look.px(12);
                    let round = |x: f32, y: f32| if (x - 0.5).hypot(y - 0.5) < 0.5 { Ink::Full } else { Ink::None };
                    canvas.icon(edge + end - knob / 2, middle - knob / 2, knob, text, round);
                }
            }
            top += row;
        }
        canvas
    }
}

fn network_row(network: &Network) -> Row {
    let action = match (&network.uuid, network.security.as_str()) {
        _ if network.active => None,
        // by its UUID and not by its name: anybody can give a network the name of yours
        (Some(uuid), _) => Some(Action::Call(format!("liteqube.WifiConnect+{uuid}"))),
        // such a network needs more than a password: lq-connect opens NetworkManager's own menu
        (None, "other") => None,
        (None, _) => Some(Action::AskPassword(network.clone())),
    };
    Row::Network(network.clone(), action)
}

fn network_note(network: &Network) -> &'static str {
    match (network.active, &network.uuid, network.security.as_str()) {
        (true, _, _) => "connected",
        (_, Some(_), _) => "saved",
        (_, _, "open") => "open",
        (_, _, "other") => "use lq-connect",
        _ => "",
    }
}

pub fn action(row: &Row) -> Option<Action> {
    match row {
        Row::Button(_, action) => Some(action.clone()),
        Row::Network(_, action) => action.clone(),
        Row::Slider(_) => Some(Action::Volume),
        Row::Title(_) | Row::Line | Row::Note(_) | Row::Entry(..) => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::networks;

    fn calls(panel: &Panel, status: &Status, profiles: &str) -> Vec<String> {
        let actions = panel.rows(status, profiles).iter().filter_map(action).collect::<Vec<_>>();
        actions.into_iter().map(|action| match action { Action::Call(call) => call, other => format!("{other:?}") }).collect()
    }

    #[test]
    fn wifi() {
        let (mut panel, mut status) = (Panel::new(Widget::Wifi, true), Status::default());
        assert_eq!(calls(&panel, &status, ""), [""; 0], "nothing to do before core-net has answered");
        status.apply("SignalWifi", "EN-0");
        assert_eq!(calls(&panel, &status, ""), ["liteqube.WifiSetState+on"]);
        status.apply("SignalWifi", "EN-1");
        let uuid = "5b3c1e52-1f0b-4f5a-9d6e-0a4c2f1b7d11";
        panel.networks = Some(networks::parse(&format!("41 50 wpa-psk {uuid} yes\n42 40 wpa-psk {uuid} no\n43 90 wpa-psk - no"), false));
        let calls = calls(&panel, &status, "");
        // nothing for the network in use; the third one needs a password
        assert_eq!(calls[0], format!("liteqube.WifiConnect+{uuid}"));
        assert!(calls[1].starts_with("AskPassword"));
        assert_eq!(calls[2..], ["LookAgain", "liteqube.WifiSetState+off"]);
    }

    #[test]
    fn password() {
        let mut panel = Panel::new(Widget::Wifi, true);
        let network = networks::parse("43 90 wpa-psk - no", false).remove(0);
        panel.join = Some(Join { network, password: "1234567".into(), visible: false });
        assert_eq!(calls(&panel, &Status::default(), ""), ["ShowPassword", "Back"], "too short to connect");
        panel.join.as_mut().unwrap().password.push('8');
        assert_eq!(calls(&panel, &Status::default(), ""), ["ShowPassword", "Join", "Back"]);
        assert_eq!(panel.join.unwrap().message(), "43\nwpa-psk\n12345678\n");
    }

    #[test]
    fn long_list_scrolls() {
        let mut panel = Panel::new(Widget::Wifi, true);
        let answer: String = (10..30).map(|n| format!("{n} 50 open - no\n")).collect();
        panel.networks = Some(networks::parse(&answer, false));
        panel.scroll(false);
        assert_eq!(panel.first, 0);
        (0..99).for_each(|_| panel.scroll(true));
        assert_eq!(panel.first, 10);
    }

    #[test]
    fn vpn_and_sound() {
        let mut status = Status::default();
        status.apply("SignalVPN", "connected");
        let vpn = Panel::new(Widget::Vpn, true);
        assert_eq!(calls(&vpn, &status, ""), [""; 0], "without profiles there is nothing to choose");
        assert_eq!(calls(&vpn, &status, "home work"), ["liteqube.VpnConnect+home", "liteqube.VpnConnect+work", "liteqube.VpnDisconnect"]);
        status.apply("SignalSound", "M30");
        assert_eq!(calls(&Panel::new(Widget::Sound, true), &status, ""), ["Volume", "liteqube.SoundVolume+UNMUTE"]);
        let look = |size| Look { text: 0, paper: 0xffffff, letters: Letters::new("", size).unwrap() };
        let volumes = [-5, 135, 900].map(|x| look(13.0).volume_at(x));
        assert_eq!((volumes, look(26.0).volume_at(270)), ([5, 50, 100], 50));
        // margin, title, line, slider: at twice the size
        let rows = Panel::new(Widget::Sound, true).rows(&status, "");
        assert_eq!([7, 61, 81].map(|y| look(26.0).row_at(&rows, y)), [None, Some(0), Some(2)]);
        assert_eq!(Panel::new(Widget::Sound, false).rows(&status, ""), [Row::Title("Sound is muted".into())]);
    }
}
