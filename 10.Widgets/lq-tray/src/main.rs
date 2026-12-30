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
//!   draw.rs      a picture in memory
//!   x11.rs       tray, windows and the X server
//!   settings.rs  the settings file

mod draw;
mod icons;
mod settings;
mod status;
mod x11;

use draw::Canvas;
use settings::Settings;
use status::{Status, Widget};
use std::io::Read;
use std::os::unix::net::UnixDatagram;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::{env, fs, thread};
use x11::{Display, Icon, Result};
use x11rb::connection::Connection;
use x11rb::protocol::Event as XEvent;

enum Event {
    X(XEvent),
    Status { service: String, argument: String },
    /// A call to a widget's qube has ended, with this output if all went well
    Answer { widget: Widget, service: String, output: Option<String> },
}

struct App {
    settings: Settings,
    status: Status,
    display: Arc<Display>,
    icons: Vec<(Widget, Icon)>,
    /// The window of the tray that has our icons
    tray: Option<u32>,
    queue: Sender<Event>,
}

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
    UnixDatagram::unbound()?.send_to(format!("{service} {argument}").as_bytes(), socket_path()?)?;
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
            if let Some((service, argument)) = text.split_once(' ') {
                let _ = statuses.send(Event::Status { service: service.into(), argument: argument.into() });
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

    let mut app = App { settings, status: Status::default(), display, icons: Vec::new(), tray: None, queue };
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
            Event::Status { service, argument } => {
                let news = self.status.apply(&service, &argument);
                if let Some(news) = news.filter(|_| self.settings.yes("notify")) {
                    self.notify(&news);
                }
                self.redraw()?;
            }
            Event::Answer { widget, output: None, .. } => {
                self.status.forget(widget);
                self.redraw()?;
            }
            Event::Answer { service, output: Some(output), .. } if service == "liteqube.VpnStatus" => {
                // "connected: ...": the first word is what SignalVPN would send
                let state = output.split(|c: char| !c.is_ascii_alphabetic()).next().unwrap_or("");
                self.status.apply("SignalVPN", state);
                self.redraw()?;
            }
            Event::Answer { .. } => {}
            Event::X(XEvent::Expose(_)) => self.redraw()?,
            Event::X(XEvent::ConfigureNotify(event)) => {
                if let Some((_, icon)) = self.icons.iter_mut().find(|(_, icon)| icon.window == event.window) {
                    icon.size = (event.width, event.height);
                    self.redraw()?;
                }
            }
            Event::X(XEvent::ClientMessage(message)) if self.display.is_new_tray(&message) => self.dock()?,
            Event::X(XEvent::DestroyNotify(event)) if Some(event.window) == self.tray => {
                // the tray's program has ended; the next one gets new icons
                self.tray = None;
                self.remove_icons()?;
                self.dock()?;
            }
            Event::X(_) => {}
        }
        Ok(())
    }

    /// Put the icons into the tray, unless they are there already or there is no tray yet
    fn dock(&mut self) -> Result<()> {
        let tray = self.display.tray()?;
        if tray.is_none() || tray == self.tray {
            return Ok(());
        }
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
            let background = if icon.see_through { 0 } else { self.color("background", 0x000000) };
            let mut canvas = Canvas::new(width, height, background);
            // a tray may give more room than the icon needs
            let size = width.min(height).min(64);
            let color = self.color("foreground", 0xffffff);
            canvas.icon((width - size) / 2, (height - size) / 2, size, color, |x, y| icons::ink(*widget, &self.status, x, y));
            self.display.set_title(icon.window, &self.status.describe(*widget))?;
            self.display.show(icon, &canvas)?;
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
        self.call(widget, match widget {
            Widget::Wifi => "liteqube.WifiMonitor",
            Widget::Tor => "liteqube.TorMonitor",
            Widget::Vpn => "liteqube.VpnStatus",
            Widget::Sound => "liteqube.SoundVolume+NOOP",
        });
    }

    /// Make a qrexec call to a widget's qube, without waiting for it
    fn call(&self, widget: Widget, service: &str) {
        let (qube, service) = (self.settings.qube(widget).to_string(), service.to_string());
        let queue = self.queue.clone();
        thread::spawn(move || {
            let output = call_and_wait(&qube, &service).ok();
            let _ = queue.send(Event::Answer { widget, service, output });
        });
    }

    /// Show a line in dom0's notifications. liteqube.Message takes "_" for a space.
    fn notify(&self, text: &str) {
        let text: String = text.chars().map(|c| if c.is_ascii_alphanumeric() || ".-".contains(c) { c } else { '_' }).collect();
        thread::spawn(move || {
            let _ = call_and_wait("dom0", &format!("liteqube.Message+{text}"));
        });
    }
}

/// Run the script that makes qrexec calls: lq-tray-call QUBE SERVICE[+ARGUMENT]. Of what the qube
/// answers we take 16 KiB at most.
fn call_and_wait(qube: &str, service: &str) -> Result<String> {
    let script = env::current_exe()?.with_file_name("lq-tray-call");
    let mut call = Command::new(script).args([qube, service]).stdin(Stdio::null()).stdout(Stdio::piped()).spawn()?;
    let mut output = Vec::new();
    // reading ends here, so a qube that sends more is cut off
    call.stdout.take().unwrap().take(16 * 1024).read_to_end(&mut output)?;
    if !call.wait()?.success() {
        return Err("the call failed".into());
    }
    Ok(String::from_utf8_lossy(&output).into_owned())
}
