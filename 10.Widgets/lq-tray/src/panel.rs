//! The menu that opens at an icon when it is clicked: a list of rows, some of which do something.
//!
//! The rows are made anew from the status each time something changes. `rows` says what is in the
//! menu, `draw` paints it, and `App` in main.rs does what an `Action` says.

use crate::draw::Canvas;
use crate::icons::{self, Ink};
use crate::networks::Network;
use crate::status::{Link, Status, Widget};
use fontdue::Font;

/// Sizes in pixels, for a screen of normal resolution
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

/// How a menu looks: two colours from the settings (the others lie between them), and the size
pub struct Look {
    pub text: u32,
    pub paper: u32,
    /// 2 on a screen with very small pixels
    pub scale: usize,
}

impl Look {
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
}

/// What the menu shows besides the status
pub struct Panel {
    pub widget: Widget,
    /// None: the list has not come yet
    pub networks: Option<Vec<Network>>,
    /// The first network to show
    pub first: usize,
    /// What went wrong last
    pub problem: Option<&'static str>,
    pub under_mouse: Option<usize>,
}

impl Panel {
    pub fn new(widget: Widget) -> Panel {
        Panel { widget, networks: None, first: 0, problem: None, under_mouse: None }
    }

    /// Move the list of networks with the mouse wheel
    pub fn scroll(&mut self, down: bool) {
        let last = self.networks.as_ref().map_or(0, |networks| networks.len().saturating_sub(NETWORKS));
        self.first = if down { (self.first + 1).min(last) } else { self.first.saturating_sub(1) };
    }

    /// The rows of the menu. `profiles` are the names of the VPN connections, from the settings.
    pub fn rows(&self, status: &Status, profiles: &str) -> Vec<Row> {
        let call = |text: String, service: String| Row::Button(text, Action::Call(service));
        let mut rows = vec![Row::Title(status.describe(self.widget)), Row::Line];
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

    pub fn draw(&self, rows: &[Row], font: &Font, look: &Look) -> Canvas {
        let scale = look.scale;
        let (width, edge) = (WIDTH * scale, EDGE * scale);
        let (text, faint, line) = (look.text, look.shade(55), look.shade(18));
        let rows_height: usize = rows.iter().map(height).sum();
        let total = (rows_height + 2 * MARGIN) * scale;

        let mut canvas = Canvas::new(width, total, 0xff00_0000 | line);
        canvas.rectangle(scale, scale, width - 2 * scale, total - 2 * scale, look.paper);
        let (size, room) = (13.0 * scale as f32, width - 2 * edge);
        let mut top = MARGIN * scale;
        for (n, what) in rows.iter().enumerate() {
            let row = height(what) * scale;
            let bottom = top + row * 2 / 3;
            if self.under_mouse == Some(n) && action(what).is_some() {
                canvas.rectangle(scale, top, width - 2 * scale, row, look.shade(12));
            }
            match what {
                Row::Title(title) => canvas.text(font, size, edge, bottom, room, text, title),
                Row::Line => canvas.rectangle(scale, top + row / 2, width - 2 * scale, scale, line),
                Row::Note(note) => canvas.text(font, size * 0.9, edge, bottom, room, faint, note),
                Row::Button(label, _) => canvas.text(font, size, edge, bottom, room, text, label),
                Row::Network(network, action) => {
                    let (icon, gap) = (16 * scale, 8 * scale);
                    canvas.icon(edge, top + (row - icon) / 2, icon, text, |x, y| icons::wifi(1 + network.signal.min(99) / 25, x, y));
                    // the note ends at the right edge, the name has the room between
                    let note = network_note(network);
                    let note_width = canvas.text_width(font, size * 0.85, note).ceil() as usize;
                    canvas.text(font, size * 0.85, edge + room - note_width, bottom, note_width + 1, faint, note);
                    let color = if action.is_some() || network.active { text } else { faint };
                    canvas.text(font, size, edge + icon + gap, bottom, room - icon - 2 * gap - note_width, color, &network.name);
                }
                Row::Slider(volume) => {
                    let (middle, end) = (top + row / 2, room * *volume as usize / 100);
                    canvas.rectangle(edge, middle - scale, room, 2 * scale, look.shade(30));
                    canvas.rectangle(edge, middle - scale, end, 2 * scale, text);
                    let knob = 12 * scale;
                    let round = |x: f32, y: f32| if (x - 0.5).hypot(y - 0.5) < 0.5 { Ink::Full } else { Ink::None };
                    canvas.icon(edge + end - knob / 2, middle - knob / 2, knob, text, round);
                }
            }
            top += row;
        }
        canvas
    }
}

fn height(row: &Row) -> usize {
    if *row == Row::Line { LINE } else { ROW }
}

fn network_row(network: &Network) -> Row {
    // by its UUID and not by its name: anybody can give a network the name of yours
    let connect = |uuid: &String| Action::Call(format!("liteqube.WifiConnect+{uuid}"));
    Row::Network(network.clone(), network.uuid.as_ref().filter(|_| !network.active).map(connect))
}

fn network_note(network: &Network) -> &'static str {
    match (network.active, &network.uuid, network.security.as_str()) {
        (true, _, _) => "connected",
        (_, Some(_), _) => "saved",
        (_, _, "open") => "open",
        _ => "",
    }
}

pub fn action(row: &Row) -> Option<Action> {
    match row {
        Row::Button(_, action) => Some(action.clone()),
        Row::Network(_, action) => action.clone(),
        Row::Slider(_) => Some(Action::Volume),
        Row::Title(_) | Row::Line | Row::Note(_) => None,
    }
}

/// Which row is at this height of the menu?
pub fn row_at(rows: &[Row], y: i16, scale: usize) -> Option<usize> {
    let mut bottom = MARGIN;
    let y = y.max(0) as usize / scale;
    (y >= MARGIN).then(|| rows.iter().position(|row| { bottom += height(row); y < bottom }))?
}

/// The volume at this point of the slider. The qube doesn't go below 5.
pub fn volume_at(x: i16, scale: usize) -> u8 {
    let (edge, room) = (EDGE * scale, (WIDTH - 2 * EDGE) * scale);
    let percent = (x.max(0) as usize).saturating_sub(edge) * 100 / room;
    percent.clamp(5, 100) as u8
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
        let (mut panel, mut status) = (Panel::new(Widget::Wifi), Status::default());
        assert_eq!(calls(&panel, &status, ""), [""; 0], "nothing to do before core-net has answered");
        status.apply("SignalWifi", "EN-0");
        assert_eq!(calls(&panel, &status, ""), ["liteqube.WifiSetState+on"]);
        status.apply("SignalWifi", "EN-1");
        let uuid = "5b3c1e52-1f0b-4f5a-9d6e-0a4c2f1b7d11";
        panel.networks = Some(networks::parse(&format!("41 50 wpa-psk {uuid} yes\n42 40 wpa-psk {uuid} no\n43 90 wpa-psk - no"), false));
        // only the saved network that we are not connected to
        assert_eq!(calls(&panel, &status, ""), [&format!("liteqube.WifiConnect+{uuid}"), "LookAgain", "liteqube.WifiSetState+off"]);
    }

    #[test]
    fn long_list_scrolls() {
        let mut panel = Panel::new(Widget::Wifi);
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
        let vpn = Panel::new(Widget::Vpn);
        assert_eq!(calls(&vpn, &status, ""), [""; 0], "without profiles there is nothing to choose");
        assert_eq!(calls(&vpn, &status, "home work"), ["liteqube.VpnConnect+home", "liteqube.VpnConnect+work", "liteqube.VpnDisconnect"]);
        status.apply("SignalSound", "M30");
        assert_eq!(calls(&Panel::new(Widget::Sound), &status, ""), ["Volume", "liteqube.SoundVolume+UNMUTE"]);
        assert_eq!((volume_at(-5, 1), volume_at(135, 1), volume_at(900, 1)), (5, 50, 100));
        // margin, title, line, slider: at twice the size
        let rows = Panel::new(Widget::Sound).rows(&status, "");
        assert_eq!((volume_at(270, 2), row_at(&rows, 7, 2), row_at(&rows, 61, 2), row_at(&rows, 81, 2)), (50, None, Some(0), Some(2)));
    }
}
