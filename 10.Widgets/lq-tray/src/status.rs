//! What the service qubes have told us, and how the icons say it.
//!
//! The statuses are the calls that Liteqube's qubes make already: liteqube.SignalWifi, SignalTor,
//! SignalVPN and SignalSound, each with an argument. A qube that sends nonsense must do no more
//! harm than show a wrong icon, so everything here is checked and what isn't understood is dropped.

/// How a connection is doing. Until a qube has told us, it is `Unknown`: a grey icon.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Link {
    #[default]
    Unknown,
    /// Only Tor: its qube isn't running, or has nothing to say because Tor isn't
    Inactive,
    Off,
    Down,
    Connecting,
    Up,
}

#[derive(Default)]
pub struct Wifi {
    pub link: Link,
    /// The network's name as qrexec lets it through: "_" for anything unusual
    pub network: String,
    /// 0 to 100, or None until core-net has measured it
    pub signal: Option<u8>,
}

#[derive(Default)]
pub struct Tor {
    pub link: Link,
    /// How far the connection has come, 0 to 100
    pub percent: u8,
}

#[derive(Default)]
pub struct Vpn {
    pub link: Link,
}

#[derive(Default)]
pub struct Sound {
    pub known: bool,
    pub muted: bool,
    /// 0 to 100
    pub volume: u8,
}

#[derive(Default)]
pub struct Status {
    pub wifi: Wifi,
    pub tor: Tor,
    pub vpn: Vpn,
    pub sound: Sound,
}

/// The four icons, in the order in which they are put into the tray
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Widget {
    Wifi,
    Tor,
    Vpn,
    Sound,
}

pub const WIDGETS: [Widget; 4] = [Widget::Wifi, Widget::Tor, Widget::Vpn, Widget::Sound];

impl Status {
    /// Take in one status call, such as ("SignalWifi", "ST-100"). Returns what to tell the user,
    /// if the call brought news.
    pub fn apply(&mut self, service: &str, argument: &str) -> Option<String> {
        match service {
            "SignalWifi" => self.wifi.apply(argument),
            "SignalTor" => self.tor.apply(argument),
            "SignalVPN" => self.vpn.apply(argument),
            "SignalSound" => {
                self.sound.apply(argument);
                None
            }
            _ => None,
        }
    }

    /// The qube of this widget doesn't answer
    pub fn forget(&mut self, widget: Widget) {
        match widget {
            Widget::Wifi => self.wifi = Wifi::default(),
            Widget::Tor => self.tor = Tor::default(),
            Widget::Vpn => self.vpn = Vpn::default(),
            Widget::Sound => self.sound = Sound::default(),
        }
    }

    /// Tor's qube isn't running, or has answered without naming a state
    pub fn tor_is_inactive(&mut self) {
        self.tor = Tor { link: Link::Inactive, percent: 0 };
    }

    /// Has the qube of this widget told us its state?
    pub fn knows(&self, widget: Widget) -> bool {
        match widget {
            Widget::Wifi => self.wifi.link != Link::Unknown,
            Widget::Tor => !matches!(self.tor.link, Link::Unknown | Link::Inactive),
            Widget::Vpn => self.vpn.link != Link::Unknown,
            Widget::Sound => self.sound.known,
        }
    }

    /// One line about a widget: the title of its window
    pub fn describe(&self, widget: Widget) -> String {
        match widget {
            Widget::Wifi => match self.wifi.link {
                Link::Unknown => "WiFi: no answer".into(),
                Link::Off => "WiFi is switched off".into(),
                Link::Connecting => "WiFi is connecting".into(),
                Link::Up => match self.wifi.signal {
                    Some(signal) => format!("WiFi: {}, {signal} %", self.wifi.network),
                    None => format!("WiFi: {}", self.wifi.network),
                },
                _ => "WiFi is not connected".into(),
            },
            Widget::Tor => match self.tor.link {
                Link::Unknown => "Tor: no answer".into(),
                Link::Up => "Tor is connected".into(),
                Link::Connecting => format!("Tor is connecting, {} %", self.tor.percent),
                _ => "Tor is inactive".into(),
            },
            Widget::Vpn => match self.vpn.link {
                Link::Unknown => "VPN: no answer".into(),
                Link::Up => "VPN is connected".into(),
                Link::Connecting => "VPN is connecting".into(),
                _ => "VPN is not connected".into(),
            },
            Widget::Sound => match (self.sound.known, self.sound.muted) {
                (false, _) => "Sound: no answer".into(),
                (_, true) => "Sound is muted".into(),
                _ => format!("Volume: {} %", self.sound.volume),
            },
        }
    }
}

impl Wifi {
    /// EN-0, EN-1: switched off or on. ST-N: 0 not connected, 30 connecting, 100 connected.
    /// AP-NAME: the network. SI-N: signal strength.
    fn apply(&mut self, argument: &str) -> Option<String> {
        let before = self.link;
        let (kind, value) = argument.split_once('-')?;
        match (kind, value) {
            ("EN", "0") => self.link = Link::Off,
            // it says nothing about the connection: that comes with the next call
            ("EN", "1") if matches!(before, Link::Unknown | Link::Off) => self.link = Link::Down,
            ("ST", "0") => self.link = Link::Down,
            ("ST", "30") => self.link = Link::Connecting,
            ("ST", "100") => self.link = Link::Up,
            ("AP", name) => self.network = printable(name),
            ("SI", n) => self.signal = Some(percent(n)?),
            _ => {}
        }
        if self.link != before && self.link != Link::Up {
            // the next network has a level of its own
            self.signal = None;
        }
        if self.link == before || before == Link::Unknown {
            return None;
        }
        Some(match self.link {
            Link::Off => "WiFi disabled".into(),
            Link::Down if before == Link::Off => "WiFi enabled".into(),
            Link::Connecting => "WiFi connecting".into(),
            Link::Up => format!("Connected to {}", self.network),
            _ => "WiFi disconnected".into(),
        })
    }
}

impl Tor {
    /// 0 to 99 while Tor is starting, 100 when it is connected, 200 when it isn't running
    fn apply(&mut self, argument: &str) -> Option<String> {
        let before = self.link;
        match argument {
            "200" => self.link = Link::Down,
            _ => {
                self.percent = percent(argument)?;
                self.link = if self.percent == 100 { Link::Up } else { Link::Connecting };
            }
        }
        news("Tor", before, self.link)
    }
}

impl Vpn {
    fn apply(&mut self, argument: &str) -> Option<String> {
        let before = self.link;
        self.link = match argument {
            "connected" => Link::Up,
            "connecting" => Link::Connecting,
            "disconnected" => Link::Down,
            _ => return None,
        };
        news("VPN", before, self.link)
    }
}

impl Sound {
    /// U50: 50 %, M50: 50 % but muted
    fn apply(&mut self, argument: &str) {
        let (muted, volume) = match (argument.strip_prefix('M'), argument.strip_prefix('U')) {
            (Some(volume), _) => (true, volume),
            (_, Some(volume)) => (false, volume),
            _ => return,
        };
        if let Some(volume) = percent(volume) {
            *self = Sound { known: true, muted, volume };
        }
    }
}

fn news(what: &str, before: Link, now: Link) -> Option<String> {
    if now == before || matches!(before, Link::Unknown | Link::Inactive) {
        return None;
    }
    Some(match now {
        Link::Up => format!("{what} connected"),
        Link::Connecting => format!("{what} connecting"),
        _ => format!("{what} disconnected"),
    })
}

/// A number from 0 to 100, in digits only
pub fn percent(text: &str) -> Option<u8> {
    let digits = !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit());
    let number: u8 = text.parse().ok().filter(|_| digits)?;
    (number <= 100).then_some(number)
}

/// The names of networks are chosen by strangers. Leave out what could move, hide or reorder text,
/// and what is too long.
pub fn printable(text: &str) -> String {
    let odd = |c: char| {
        c.is_control()
            || matches!(c, '\u{ad}' | '\u{61c}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}'
                | '\u{2060}'..='\u{206f}' | '\u{fe00}'..='\u{fe0f}' | '\u{feff}' | '\u{fff0}'..='\u{ffff}')
            || c as u32 >= 0xe0000
    };
    text.chars().take(32).map(|c| if odd(c) { '?' } else { c }).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wifi_from_start_to_connected() {
        let mut s = Status::default();
        // what core-net sends when it is asked: no news, because nothing was known before
        for (argument, link) in [("EN-1", Link::Down), ("AP-Home", Link::Down)] {
            assert_eq!(s.apply("SignalWifi", argument), None);
            assert_eq!(s.wifi.link, link);
        }
        assert_eq!(s.apply("SignalWifi", "ST-100"), Some("Connected to Home".into()));
        assert_eq!(s.describe(Widget::Wifi), "WiFi: Home", "no level before the first one has come");
        assert_eq!(s.apply("SignalWifi", "SI-73"), None);
        assert_eq!(s.describe(Widget::Wifi), "WiFi: Home, 73 %");
        // the same again is no news
        for argument in ["EN-1", "AP-Home", "ST-100", "SI-73"] {
            assert_eq!(s.apply("SignalWifi", argument), None);
        }
        assert_eq!(s.apply("SignalWifi", "ST-30"), Some("WiFi connecting".into()));
        assert_eq!(s.wifi.signal, None, "the level belongs to the last network");
        assert_eq!(s.apply("SignalWifi", "ST-0"), Some("WiFi disconnected".into()));
        assert_eq!(s.apply("SignalWifi", "EN-0"), Some("WiFi disabled".into()));
        assert_eq!(s.apply("SignalWifi", "EN-1"), Some("WiFi enabled".into()));
    }

    #[test]
    fn tor_and_vpn() {
        let mut s = Status::default();
        assert_eq!(s.apply("SignalTor", "45"), None);
        assert_eq!(s.describe(Widget::Tor), "Tor is connecting, 45 %");
        assert_eq!(s.apply("SignalTor", "50"), None);
        assert_eq!(s.apply("SignalTor", "100"), Some("Tor connected".into()));
        assert_eq!(s.apply("SignalTor", "200"), Some("Tor disconnected".into()));
        assert_eq!(s.describe(Widget::Tor), "Tor is inactive");
        s.forget(Widget::Tor);
        assert_eq!(s.describe(Widget::Tor), "Tor: no answer");
        s.tor_is_inactive();
        assert_eq!((s.describe(Widget::Tor).as_str(), s.knows(Widget::Tor)), ("Tor is inactive", false));
        assert_eq!(s.apply("SignalTor", "100"), None, "the first state is no news");
        assert_eq!(s.apply("SignalVPN", "connecting"), None);
        assert_eq!(s.apply("SignalVPN", "connected"), Some("VPN connected".into()));
        s.forget(Widget::Vpn);
        assert_eq!(s.vpn.link, Link::Unknown);
    }

    #[test]
    fn sound() {
        let mut s = Status::default();
        s.apply("SignalSound", "U50");
        assert_eq!(s.describe(Widget::Sound), "Volume: 50 %");
        s.apply("SignalSound", "M50");
        assert_eq!(s.describe(Widget::Sound), "Sound is muted");
    }

    #[test]
    fn nonsense_changes_nothing() {
        let mut s = Status::default();
        for service in ["SignalWifi", "SignalTor", "SignalVPN", "SignalSound", "Other"] {
            for argument in ["", "-", "101", "+5", "300", "ST-", "ST-7", "EN-2", "SI-101", "SI--1", "U", "U101", "M-1", "é"] {
                assert_eq!(s.apply(service, argument), None);
            }
        }
        assert_eq!((s.wifi.link, s.tor.link, s.vpn.link, s.sound.known), (Link::Unknown, Link::Unknown, Link::Unknown, false));
        assert_eq!(printable("a\u{202e}b\nc\u{200b}"), "a?b?c?");
        assert_eq!(printable(&"x".repeat(100)).len(), 32);
    }
}
