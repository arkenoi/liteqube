//! lq-tray: Liteqube's tray icons for WiFi, Tor, VPN and sound.
//!
//!   lq-tray SETTINGS                  Show the icons. SETTINGS is a file, see lq-tray.conf.
//!   lq-tray signal SERVICE ARGUMENT   Pass a status call on to the running program.
//!
//! The same program runs in core-control and in dom0. It knows nothing of qrexec: statuses come in
//! through a socket (the liteqube.Signal* scripts run "lq-tray signal"), and whatever it asks of
//! other qubes goes through the script lq-tray-call, which lies next to it and differs between the two.
//!
//! How it works: three kinds of threads wait for something, X events, statuses and answers of
//! lq-tray-call. Each puts what it gets into one queue, and `App::run` handles them one by one.
//!
//!   status.rs    what the qubes have told us
//!   icons.rs     what the icons look like
//!   pictures.rs  or pictures from files in their place
//!   panel.rs     the menu at an icon, and what can be done in it
//!   networks.rs  the list of WiFi networks
//!   draw.rs      a picture in memory
//!   x11.rs       tray, windows and the X server
//!   settings.rs  the settings file

mod draw;
mod icons;
mod networks;
mod panel;
mod pictures;
mod settings;
mod status;
mod x11;

use draw::{Canvas, Letters};
use panel::{Action, Look, Panel};
use settings::Settings;
use status::{Link, Status, Widget};
use std::io::{Read, Write};
use std::os::unix::net::UnixDatagram;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::time::Duration;
use std::{env, fs, thread};
use x11::{Display, Icon, Result};
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{ButtonPressEvent, NotifyDetail};
use x11rb::protocol::Event as XEvent;

enum Event {
    X(XEvent),
    Status { qube: String, service: String, argument: String },
    /// A call to a widget's qube has ended
    Answer { widget: Widget, qube: String, service: String, output: Answer },
    /// The pointer has come to an icon a moment ago
    Resting { widget: Widget, visit: u32 },
    /// It is time to look if the states are still true
    AskAgain,
}

/// What a call has brought: the output, or the exit code of lq-tray-call if it failed
type Answer = std::result::Result<String, i32>;

/// lq-tray-call's exit code when the qube isn't running. It is qrexec's own for "refused", which is
/// all that core-control learns: dom0's policy doesn't let it start a qube.
const NOT_RUNNING: i32 = 126;
const FAILED: i32 = 1;

struct App {
    settings: Settings,
    status: Status,
    display: Arc<Display>,
    /// Is this KDE's desktop? Its panel is dark, and it reads half-transparent pixels in its own way
    kde: bool,
    icons: Vec<(Widget, Icon)>,
    /// The window of the tray that has our icons
    tray: Option<u32>,
    queue: Sender<Event>,
    /// Only while a menu is open
    look: Option<Look>,
    /// The open window, if there is one, and what it shows
    panel: Option<(u32, Panel)>,
    volume: Volume,
    /// Goes up when the pointer comes to an icon, leaves it, or clicks: then an older `Event::Resting`
    /// means nothing any more
    visit: u32,
}

/// Moving the slider or the mouse wheel gives many volumes in a short time. Only one call is made at
/// a time; when it has ended, the latest volume follows, if there is a newer one.
#[derive(Default)]
struct Volume {
    calling: bool,
    next: Option<u8>,
}

/// The state of an icon is shown when the pointer has been on it for so long
const REST: Duration = Duration::from_millis(300);

/// A qube that is shut down doesn't tell us: ask it this often. So long can an icon be wrong
const ASK_AGAIN: Duration = Duration::from_secs(60);

/// In pixels, unless the settings say something else: 10 points, as in most desktops
const FONT_SIZE: f32 = 13.3;

/// So much louder or softer with each step of the mouse wheel, in percent
const VOLUME_STEP: u8 = 5;

// The mouse buttons, as X numbers them
const LEFT: u8 = 1;
const MIDDLE: u8 = 2;
const RIGHT: u8 = 3;
const WHEEL_UP: u8 = 4;
const WHEEL_DOWN: u8 = 5;

fn main() {
    let arguments: Vec<String> = env::args().skip(1).collect();
    let arguments: Vec<&str> = arguments.iter().map(String::as_str).collect();
    let result = match arguments[..] {
        ["signal", service, argument] => send_signal(service, argument),
        [settings] => run(settings),
        _ => Err("Usage: lq-tray SETTINGS, or lq-tray signal SERVICE ARGUMENT".into()),
    };
    if let Err(error) = result {
        eprintln!("lq-tray: {error}");
        std::process::exit(1);
    }
}

/// The socket is in the directory for running programs, which only our user can enter. A qrexec
/// service isn't told where that is, so it has to know the usual place.
fn socket_path() -> Result<PathBuf> {
    use std::os::unix::fs::MetadataExt;
    let user = fs::metadata("/proc/self")?.uid();
    let directory = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| format!("/run/user/{user}"));
    Ok(PathBuf::from(directory).join("lq-tray"))
}

fn send_signal(service: &str, argument: &str) -> Result<()> {
    // qrexec tells each service which qube has called it
    let qube = env::var("QREXEC_REMOTE_DOMAIN").unwrap_or_default();
    UnixDatagram::unbound()?.send_to(format!("{qube} {service} {argument}").as_bytes(), socket_path()?)?;
    Ok(())
}

fn run(settings: &str) -> Result<()> {
    let settings = Settings::parse(&fs::read_to_string(settings)?);
    let display = Arc::new(Display::open()?);
    let (queue, events) = channel();

    // Thread 1: statuses
    let path = socket_path()?;
    if UnixDatagram::unbound()?.connect(&path).is_ok() {
        return Err("it is running already".into());
    }
    let _ = fs::remove_file(&path);
    let socket = UnixDatagram::bind(&path)?;
    let statuses = queue.clone();
    thread::spawn(move || {
        let mut buffer = [0; 256];
        while let Ok(length) = socket.recv(&mut buffer) {
            let text = String::from_utf8_lossy(&buffer[..length]);
            if let [qube, service, argument] = text.splitn(3, ' ').collect::<Vec<_>>()[..] {
                let _ = statuses.send(Event::Status { qube: qube.into(), service: service.into(), argument: argument.into() });
            }
        }
    });

    // Thread 2: the X server. When it goes away, so do we.
    let (x_display, x_events) = (display.clone(), queue.clone());
    thread::spawn(move || {
        while let Ok(event) = x_display.connection.wait_for_event() {
            let _ = x_events.send(Event::X(event));
        }
        std::process::exit(1);
    });

    // Thread 3: the clock
    let clock = queue.clone();
    thread::spawn(move || loop {
        thread::sleep(ASK_AGAIN);
        let _ = clock.send(Event::AskAgain);
    });

    let mut app = App {
        settings,
        status: Status::default(),
        display,
        kde: env::var("XDG_CURRENT_DESKTOP").is_ok_and(|desktop| desktop == "KDE"),
        icons: Vec::new(),
        tray: None,
        queue,
        look: None,
        panel: None,
        volume: Volume::default(),
        visit: 0,
    };
    app.dock()?;
    for widget in app.settings.widgets() {
        app.ask(widget);
    }
    for event in events {
        app.handle(event)?;
    }
    Ok(())
}

impl App {
    fn handle(&mut self, event: Event) -> Result<()> {
        match event {
            // a Tor qube that we don't ask could go away unnoticed
            Event::Status { qube, service, .. } if service == "SignalTor" && !self.settings.qube(Widget::Tor).split_whitespace().any(|name| name == qube) => {}
            Event::Status { qube, service, argument } => {
                let before = self.status.wifi.link;
                let news = self.status.apply(&qube, &service, &argument);
                // core-net measures only once a minute, but it can be asked
                if before != Link::Up && self.status.wifi.link == Link::Up && self.status.wifi.signal.is_none() {
                    self.ask(Widget::Wifi);
                }
                if let Some(news) = news.filter(|_| self.settings.yes("notify")) {
                    self.notify(&news);
                }
                self.redraw()?;
            }
            Event::Answer { widget, qube, service, output } => self.answered(widget, &qube, &service, output)?,
            Event::Resting { widget, visit } if visit == self.visit && self.panel.is_none() => self.open_panel(widget, false)?,
            Event::Resting { .. } => {}
            Event::AskAgain => self.settings.widgets().into_iter().filter(|widget| self.status.knows(*widget)).for_each(|widget| self.ask(widget)),
            Event::X(event) => self.handle_x(event)?,
        }
        Ok(())
    }

    /// A call to a qube has ended
    fn answered(&mut self, widget: Widget, qube: &str, service: &str, output: Answer) -> Result<()> {
        // of the service, what is before the argument
        let name = service.split('+').next().unwrap_or("");
        let problem = match (name, output) {
            ("liteqube.VpnStatus", Ok(output)) => {
                // "connected: ...": the first word is what SignalVPN would send
                let state = output.split(|c: char| !c.is_ascii_alphabetic()).next().unwrap_or("");
                self.status.apply(qube, "SignalVPN", state);
                None
            }
            ("liteqube.VpnStatus", Err(NOT_RUNNING)) => {
                self.status.forget(widget, qube);
                None
            }
            // only the unikernel has this call; the other VPN qube tells us each change by itself
            ("liteqube.VpnStatus", Err(_)) => None,
            ("liteqube.TorMonitor", Ok(_)) => {
                self.status.tor_has_answered(qube);
                None
            }
            ("liteqube.TorMonitor", Err(NOT_RUNNING)) => {
                self.status.tor_is_off(qube);
                None
            }
            ("liteqube.WifiMonitor" | "liteqube.TorMonitor", Err(_)) => {
                self.status.forget(widget, qube);
                None
            }
            ("liteqube.WifiList", Ok(output)) => {
                if let Some((_, panel)) = &mut self.panel {
                    panel.networks = Some(networks::parse(&output, self.settings.yes("ascii")));
                    panel.first = 0;
                }
                None
            }
            ("liteqube.SoundVolume", output) => {
                self.volume.calling = false;
                if output.is_err() {
                    self.status.forget(widget, qube);
                }
                self.send_volume();
                None
            }
            // a new connection changes the list
            ("liteqube.WifiConnect" | "liteqube.WifiNew", Ok(_)) => {
                self.call(widget, "liteqube.WifiList");
                None
            }
            (_, Ok(_)) => None,
            ("liteqube.WifiConnect", Err(_)) => Some("It did not connect"),
            // dom0 has said why in its own window
            ("liteqube.WifiNew", Err(_)) => None,
            (_, Err(_)) => Some("That did not work"),
        };
        if let Some((_, panel)) = self.panel.as_mut().filter(|(_, panel)| panel.widget == widget) {
            panel.problem = problem;
        }
        self.redraw()
    }

    fn handle_x(&mut self, event: XEvent) -> Result<()> {
        let panel_window = self.panel.as_ref().map(|(window, _)| *window);
        match event {
            XEvent::Expose(_) => self.redraw()?,
            XEvent::ConfigureNotify(event) => {
                if let Some((_, icon)) = self.icons.iter_mut().find(|(_, icon)| icon.window == event.window) {
                    icon.size = (event.width, event.height);
                    self.redraw()?;
                }
            }
            XEvent::ClientMessage(message) if self.display.is_new_tray(&message) => self.dock()?,
            XEvent::DestroyNotify(event) if Some(event.window) == self.tray => {
                // the tray's program has ended; the next one gets new icons
                self.tray = None;
                self.remove_icons()?;
                self.dock()?;
            }
            XEvent::KeyPress(key) if self.display.is_escape(&key)? => self.close_panel()?,
            // the user has clicked elsewhere, see take_keys
            XEvent::FocusOut(event) if event.detail != NotifyDetail::POINTER && Some(event.event) == self.panel_icon().map(|icon| icon.window) => {
                self.close_panel()?
            }
            XEvent::ButtonPress(click) if Some(click.event) == panel_window => self.panel_clicked(&click)?,
            XEvent::ButtonPress(click) => {
                if let Some((widget, _)) = self.icons.iter().find(|(_, icon)| icon.window == click.event) {
                    self.icon_clicked(*widget, &click)?;
                }
            }
            XEvent::MotionNotify(event) => self.mouse_at(Some(event.event_y))?,
            XEvent::LeaveNotify(event) if Some(event.event) == panel_window => self.mouse_at(None)?,
            XEvent::LeaveNotify(_) => {
                self.visit += 1;
                if self.panel.as_ref().is_some_and(|(_, panel)| !panel.clicked) {
                    self.close_panel()?;
                }
            }
            XEvent::EnterNotify(event) => {
                if let Some((widget, _)) = self.icons.iter().find(|(_, icon)| icon.window == event.event) {
                    self.visit += 1;
                    let (widget, visit, queue) = (*widget, self.visit, self.queue.clone());
                    thread::spawn(move || {
                        thread::sleep(REST);
                        let _ = queue.send(Event::Resting { widget, visit });
                    });
                }
            }
            _ => {}
        }
        Ok(())
    }

    fn icon_clicked(&mut self, widget: Widget, click: &ButtonPressEvent) -> Result<()> {
        let volume = self.status.sound.volume;
        match (widget, click.detail) {
            (Widget::Sound, WHEEL_UP) => self.set_volume((volume + VOLUME_STEP).min(100))?,
            (Widget::Sound, WHEEL_DOWN) => self.set_volume(volume.saturating_sub(VOLUME_STEP).max(VOLUME_STEP))?,
            (Widget::Sound, MIDDLE) => {
                self.call(widget, if self.status.sound.muted { "liteqube.SoundVolume+UNMUTE" } else { "liteqube.SoundVolume+MUTE" });
            }
            (_, LEFT | RIGHT) => {
                self.visit += 1;
                let close = self.panel.as_ref().is_some_and(|(_, panel)| panel.widget == widget && panel.clicked);
                self.close_panel()?;
                if !close {
                    self.open_panel(widget, true)?;
                }
            }
            _ => {}
        }
        Ok(())
    }

    fn open_panel(&mut self, widget: Widget, clicked: bool) -> Result<()> {
        let size = self.settings.get("font-size").parse().unwrap_or(FONT_SIZE);
        self.look = Some(Look {
            text: self.color("menu-text", 0x2e3436),
            paper: self.color("menu-background", 0xf6f5f4),
            letters: Letters::new(self.settings.get("font"), size.clamp(6.0, 60.0))?,
        });
        // what we know may be old
        self.ask(widget);
        if widget == Widget::Wifi && clicked {
            self.call(widget, "liteqube.WifiList");
        }
        let panel = Panel::new(widget, clicked);
        let canvas = self.draw_panel(&panel);
        if let Some((_, icon)) = self.icons.iter().find(|(of, _)| *of == widget) {
            let window = self.display.open_menu(&format!("{widget:?}"), icon, (canvas.width as u16, canvas.height as u16))?;
            if clicked {
                self.display.take_keys(icon)?;
            }
            self.panel = Some((window, panel));
        }
        Ok(())
    }

    fn close_panel(&mut self) -> Result<()> {
        self.look = None;
        self.panel.take().map_or(Ok(()), |(window, _)| self.display.close(window))
    }

    /// The icon that the open menu belongs to
    fn panel_icon(&self) -> Option<&Icon> {
        let (_, panel) = self.panel.as_ref()?;
        self.icons.iter().find(|(widget, _)| *widget == panel.widget).map(|(_, icon)| icon)
    }

    fn draw_panel(&self, panel: &Panel) -> Canvas {
        let rows = panel.rows(&self.status, self.settings.get("vpn-profiles"));
        self.look.as_ref().map_or(Canvas::new(1, 1, 0), |look| panel.draw(&rows, look))
    }

    fn panel_clicked(&mut self, click: &ButtonPressEvent) -> Result<()> {
        let (Some((_, panel)), Some(look)) = (&mut self.panel, &self.look) else { return Ok(()) };
        if click.detail == WHEEL_UP || click.detail == WHEEL_DOWN {
            panel.scroll(click.detail == WHEEL_DOWN);
            return self.redraw();
        }
        let widget = panel.widget;
        let rows = panel.rows(&self.status, self.settings.get("vpn-profiles"));
        let action = look.row_at(&rows, click.event_y).and_then(|row| panel::action(&rows[row]));
        if click.detail != LEFT || action.is_none() {
            return Ok(());
        }
        let volume = look.volume_at(click.event_x);
        panel.problem = None;
        match action {
            Some(Action::Call(service)) => self.call(widget, &service),
            Some(Action::NewNetwork(network)) => {
                self.call_qube(widget, "dom0", "liteqube.WifiNew", format!("{}\n{}\n", network.hex, network.security));
                return self.close_panel();
            }
            Some(Action::LookAgain) => {
                panel.networks = None;
                self.call(widget, "liteqube.WifiList");
            }
            Some(Action::Volume) => self.set_volume(volume)?,
            None => {}
        }
        self.redraw()
    }

    /// Light up the row under the mouse
    fn mouse_at(&mut self, y: Option<i16>) -> Result<()> {
        let (Some((_, panel)), Some(look)) = (&mut self.panel, &self.look) else { return Ok(()) };
        let rows = panel.rows(&self.status, self.settings.get("vpn-profiles"));
        let row = y.and_then(|y| look.row_at(&rows, y));
        if panel.under_mouse == row {
            return Ok(());
        }
        panel.under_mouse = row;
        self.redraw()
    }

    fn set_volume(&mut self, volume: u8) -> Result<()> {
        if self.status.sound.known {
            // show it at once; core-sound will tell us what it became
            self.status.sound.volume = volume;
            self.volume.next = Some(volume);
            self.send_volume();
        }
        self.redraw()
    }

    fn send_volume(&mut self) {
        if let Some(volume) = self.volume.next.take_if(|_| !self.volume.calling) {
            self.volume.calling = true;
            self.call(Widget::Sound, &format!("liteqube.SoundVolume+{volume}"));
        }
    }

    /// Put the icons into the tray, unless they are there already or there is no tray yet
    fn dock(&mut self) -> Result<()> {
        let tray = self.display.tray()?;
        if tray.is_none() || tray == self.tray {
            return Ok(());
        }
        self.close_panel()?;
        self.remove_icons()?;
        self.tray = tray;
        for widget in self.settings.widgets() {
            self.icons.push((widget, self.display.new_icon(tray.unwrap())?));
        }
        self.redraw()
    }

    fn remove_icons(&mut self) -> Result<()> {
        use x11rb::protocol::xproto::ConnectionExt;
        for (_, icon) in self.icons.drain(..) {
            self.display.connection.destroy_window(icon.window)?;
        }
        self.display.connection.flush()?;
        Ok(())
    }

    fn redraw(&self) -> Result<()> {
        for (widget, icon) in &self.icons {
            let (width, height) = (icon.size.0 as usize, icon.size.1 as usize);
            let background = if icon.see_through { 0 } else { self.color("background", 0xf6f5f4) };
            let mut canvas = Canvas::new(width, height, background);
            let picture = pictures::find(self.settings.get("pictures"), *widget, &self.status);
            // a tray may give more room than the icon needs
            let size = width.min(height).min(64);
            let color = if self.kde { self.color("foreground-kde", 0xfcfcfc) } else { self.color("foreground", 0x404040) };
            match picture.filter(|picture| picture.width <= width && picture.height <= height) {
                Some(picture) => canvas.picture(&picture),
                None => canvas.icon((width - size) / 2, (height - size) / 2, size, color, |x, y| icons::ink(*widget, &self.status, x, y)),
            }
            if self.kde {
                canvas.brighten_edges();
            }
            self.display.set_title(icon.window, &self.status.describe(*widget))?;
            self.display.show(icon, &canvas)?;
        }
        if let (Some((window, panel)), Some(icon)) = (&self.panel, self.panel_icon()) {
            let canvas = self.draw_panel(panel);
            self.display.resize_menu(*window, icon, (canvas.width as u16, canvas.height as u16))?;
            self.display.paint(*window, &canvas)?;
        }
        Ok(())
    }

    /// A colour from the settings, written like #ffffff
    fn color(&self, name: &str, default: u32) -> u32 {
        let digits = self.settings.get(name).trim_start_matches('#');
        u32::from_str_radix(digits, 16).map_or(default, |color| color & 0xff_ffff)
    }

    /// Ask a widget's qube for its state. It comes as a status call; only the VPN's is the answer itself.
    fn ask(&self, widget: Widget) {
        let service = match widget {
            Widget::Wifi => "liteqube.WifiMonitor",
            Widget::Tor => "liteqube.TorMonitor",
            Widget::Vpn => "liteqube.VpnStatus",
            Widget::Sound => "liteqube.SoundVolume+NOOP",
        };
        // there can be two Tor qubes
        for qube in self.settings.qube(widget).split_whitespace() {
            self.call_qube(widget, qube, service, String::new());
        }
    }

    /// Make a qrexec call to a widget's qube, without waiting for it
    fn call(&self, widget: Widget, service: &str) {
        self.call_qube(widget, self.settings.qube(widget), service, String::new());
    }

    /// Call this qube on behalf of a widget, and send it a text
    fn call_qube(&self, widget: Widget, qube: &str, service: &str, input: String) {
        let (qube, service) = (qube.to_string(), service.to_string());
        let queue = self.queue.clone();
        thread::spawn(move || {
            let output = call_and_wait(&qube, &service, &input).unwrap_or(Err(FAILED));
            let _ = queue.send(Event::Answer { widget, qube, service, output });
        });
    }

    /// Show a line in dom0's notifications. liteqube.Message takes "_" for a space.
    fn notify(&self, text: &str) {
        let text: String = text.chars().map(|c| if c.is_ascii_alphanumeric() || ".-".contains(c) { c } else { '_' }).collect();
        thread::spawn(move || {
            let _ = call_and_wait("dom0", &format!("liteqube.Message+{text}"), "");
        });
    }
}

/// Run the script that makes qrexec calls: lq-tray-call QUBE SERVICE[+ARGUMENT]. Of what the qube
/// answers we take 16 KiB at most.
fn call_and_wait(qube: &str, service: &str, input: &str) -> Result<Answer> {
    let script = env::current_exe()?.with_file_name("lq-tray-call");
    let mut call = Command::new(script).args([qube, service]).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn()?;
    // a call that ends without reading it is no error of ours
    let _ = call.stdin.take().unwrap().write_all(input.as_bytes());
    let mut output = Vec::new();
    // reading ends here, so a qube that sends more is cut off
    call.stdout.take().unwrap().take(16 * 1024).read_to_end(&mut output)?;
    let end = call.wait()?;
    Ok(if end.success() { Ok(String::from_utf8_lossy(&output).into_owned()) } else { Err(end.code().unwrap_or(FAILED)) })
}
