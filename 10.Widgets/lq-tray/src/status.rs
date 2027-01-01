//! What the service qubes have told us, and how the icons say it.
//!
//! The statuses are the calls that Liteqube's qubes make already: liteqube.SignalWifi, SignalTor,
//! SignalVPN and SignalSound, each with an argument. A qube that sends nonsense must do no more
//! harm than show a wrong icon, so everything here is checked and what isn't understood is dropped.

use std::collections::BTreeMap;

/// How a connection is doing. Until a qube has told us, it is `Unknown`: a grey icon.
/// In this order: of two Tor qubes, the icon shows the one that comes later here.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug, Default)]
pub enum Link {
    /// Only Tor: its qube isn't running, or has nothing to say because Tor isn't
    Inactive,
    #[default]
    Unknown,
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
    /// The cable is in use. Then the icon shows that, whatever WiFi does.
    pub wired: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Default)]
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
    /// The best of `tors`
    pub tor: Tor,
    /// The state of each Tor qube, by its name
    tors: BTreeMap<String, Tor>,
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
    /// Take in one status call of a qube, such as ("SignalWifi", "ST-100"). Returns what to tell the
    /// user, if the call brought news.
    pub fn apply(&mut self, qube: &str, service: &str, argument: &str) -> Option<String> {
        match service {
            "SignalWifi" => self.wifi.apply(argument),
            "SignalTor" => {
                let before = self.tor.link;
                self.set_tor(qube, Tor::parse(argument)?);
                news("Tor", before, self.tor.link)
            }
            "SignalVPN" => self.vpn.apply(argument),
            "SignalSound" => {
                self.sound.apply(argument);
                None
            }
            _ => None,
        }
    }

    fn set_tor(&mut self, qube: &str, tor: Tor) {
        self.tors.insert(qube.into(), tor);
        self.tor = self.tors.values().max().copied().unwrap_or_default();
    }

    /// This Tor qube isn't running
    pub fn tor_is_off(&mut self, qube: &str) {
        self.set_tor(qube, Tor { link: Link::Inactive, percent: 0 });
    }

    /// This Tor qube has answered. Its state comes as a status call of its own, unless Tor is down.
    pub fn tor_has_answered(&mut self, qube: &str) {
        if self.tors.get(qube).is_none_or(|tor| tor.link == Link::Unknown) {
            self.tor_is_off(qube);
        }
    }

    /// This qube of the widget doesn't answer
    pub fn forget(&mut self, widget: Widget, qube: &str) {
        match widget {
            Widget::Wifi => self.wifi = Wifi::default(),
            Widget::Tor => self.set_tor(qube, Tor::default()),
            Widget::Vpn => self.vpn = Vpn::default(),
            Widget::Sound => self.sound = Sound::default(),
        }
    }

    /// Has the qube of this widget told us its state?
    pub fn knows(&self, widget: Widget) -> bool {
        match widget {
            Widget::Wifi => self.wifi.link != Link::Unknown || self.wifi.wired,
            Widget::Tor => !matches!(self.tor.link, Link::Unknown | Link::Inactive),
            Widget::Vpn => self.vpn.link != Link::Unknown,
            Widget::Sound => self.sound.known,
        }
    }

    /// One line about a widget: the title of its window
    pub fn describe(&self, widget: Widget) -> String {
        match widget {
            Widget::Wifi => match (self.wifi.wired, self.wifi.link) {
                (true, Link::Unknown) => "Wired network".into(),
                // core-net-u has only a cable, but calls that ST-100, too. It never sends a level.
                (true, Link::Up) if self.wifi.signal.is_none() => "Wired network".into(),
                (true, _) => format!("Wired network, {}", self.wifi.describe()),
                _ => self.wifi.describe(),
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
    fn describe(&self) -> String {
        match self.link {
            Link::Unknown => "WiFi: no answer".into(),
            Link::Off => "WiFi is switched off".into(),
            Link::Connecting => "WiFi is connecting".into(),
            Link::Up => match self.signal {
                Some(signal) => format!("WiFi: {}, {signal} %", self.network),
                None => format!("WiFi: {}", self.network),
            },
            _ => "WiFi is not connected".into(),
        }
    }

    /// 1 to 4, or 0 until the first level has come
    pub fn bars(&self) -> u8 {
        self.signal.map_or(0, |signal| 1 + signal.min(99) / 25)
    }

    /// EN-0, EN-1: switched off or on. ST-N: 0 not connected, 30 connecting, 100 connected.
    /// AP-NAME: the network. SI-N: signal strength. LN-0, LN-1: the cable is not in use, or is.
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
            ("LN", "0" | "1") => {
                let was = std::mem::replace(&mut self.wired, value == "1");
                return match (before, was, self.wired) {
                    (Link::Unknown, _, _) => None,
                    (_, false, true) => Some("Cable connected".into()),
                    (_, true, false) => Some("Cable disconnected".into()),
                    _ => None,
                };
            }
            _ => {}
        }
        if self.link != before && self.link != Link::Up {
            // the next network has a level of its own
            self.signal = None;
        }
        // with the cable in use, WiFi coming and going is no news
        if self.link == before || before == Link::Unknown || self.wired {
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
    fn parse(argument: &str) -> Option<Tor> {
        if argument == "200" {
            return Some(Tor { link: Link::Down, percent: 0 });
        }
        let percent = percent(argument)?;
        Some(Tor { link: if percent == 100 { Link::Up } else { Link::Connecting }, percent })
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
    /// How many of the three arcs are lit
    pub fn arcs(&self) -> usize {
        [1, 34, 67].into_iter().filter(|&least| self.volume >= least).count()
    }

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
            assert_eq!(s.apply("qube", "SignalWifi", argument), None);
            assert_eq!(s.wifi.link, link);
        }
        assert_eq!(s.apply("qube", "SignalWifi", "ST-100"), Some("Connected to Home".into()));
        assert_eq!(s.describe(Widget::Wifi), "WiFi: Home", "no level before the first one has come");
        assert_eq!(s.apply("qube", "SignalWifi", "SI-73"), None);
        assert_eq!(s.describe(Widget::Wifi), "WiFi: Home, 73 %");
        // the same again is no news
        for argument in ["EN-1", "AP-Home", "ST-100", "SI-73"] {
            assert_eq!(s.apply("qube", "SignalWifi", argument), None);
        }
        assert_eq!(s.apply("qube", "SignalWifi", "ST-30"), Some("WiFi connecting".into()));
        assert_eq!(s.wifi.signal, None, "the level belongs to the last network");
        assert_eq!(s.apply("qube", "SignalWifi", "ST-0"), Some("WiFi disconnected".into()));
        assert_eq!(s.apply("qube", "SignalWifi", "EN-0"), Some("WiFi disabled".into()));
        assert_eq!(s.apply("qube", "SignalWifi", "EN-1"), Some("WiFi enabled".into()));
    }

    #[test]
    fn cable() {
        let mut s = Status::default();
        assert_eq!(s.apply("qube", "SignalWifi", "LN-1"), None, "the first state is no news");
        assert_eq!((s.describe(Widget::Wifi).as_str(), s.knows(Widget::Wifi)), ("Wired network", true));
        s.apply("qube", "SignalWifi", "EN-0");
        assert_eq!(s.describe(Widget::Wifi), "Wired network, WiFi is switched off");
        assert_eq!(s.apply("qube", "SignalWifi", "LN-1"), None);
        assert_eq!(s.apply("qube", "SignalWifi", "LN-0"), Some("Cable disconnected".into()));
        assert_eq!(s.describe(Widget::Wifi), "WiFi is switched off");
        assert_eq!(s.apply("qube", "SignalWifi", "LN-1"), Some("Cable connected".into()));
        for argument in ["EN-1", "AP-Home", "ST-100", "SI-73"] {
            assert_eq!(s.apply("qube", "SignalWifi", argument), None, "WiFi is no news with the cable in");
        }
        assert_eq!(s.describe(Widget::Wifi), "Wired network, WiFi: Home, 73 %");
        s.forget(Widget::Wifi, "qube");
        assert_eq!(s.describe(Widget::Wifi), "WiFi: no answer");
    }

    #[test]
    fn qube_with_a_cable_only() {
        let mut s = Status::default();
        let mut news = |arguments: &[&str]| -> Vec<String> { arguments.iter().filter_map(|a| s.apply("qube", "SignalWifi", a)).collect() };
        assert!(news(&["LN-1", "AP-Ethernet", "ST-100"]).is_empty());
        assert_eq!(news(&["ST-0", "AP-", "LN-0"]), ["Cable disconnected"]);
        assert_eq!(news(&["LN-1", "AP-Ethernet", "ST-100"]), ["Cable connected"]);
        assert_eq!(s.describe(Widget::Wifi), "Wired network");
    }

    #[test]
    fn tor_and_vpn() {
        let mut s = Status::default();
        assert_eq!(s.apply("qube", "SignalTor", "45"), None);
        assert_eq!(s.describe(Widget::Tor), "Tor is connecting, 45 %");
        assert_eq!(s.apply("qube", "SignalTor", "50"), None);
        assert_eq!(s.apply("qube", "SignalTor", "100"), Some("Tor connected".into()));
        assert_eq!(s.apply("qube", "SignalTor", "200"), Some("Tor disconnected".into()));
        assert_eq!(s.describe(Widget::Tor), "Tor is inactive");
        s.forget(Widget::Tor, "qube");
        assert_eq!(s.describe(Widget::Tor), "Tor: no answer");
        s.tor_has_answered("qube");
        assert_eq!((s.describe(Widget::Tor).as_str(), s.knows(Widget::Tor)), ("Tor is inactive", false));
        assert_eq!(s.apply("qube", "SignalTor", "100"), None, "the first state is no news");
        assert_eq!(s.apply("qube", "SignalVPN", "connecting"), None);
        assert_eq!(s.apply("qube", "SignalVPN", "connected"), Some("VPN connected".into()));
        s.forget(Widget::Vpn, "qube");
        assert_eq!(s.vpn.link, Link::Unknown);
    }

    #[test]
    fn two_tor_qubes() {
        let mut s = Status::default();
        s.tor_is_off("one");
        s.forget(Widget::Tor, "two");
        assert_eq!(s.describe(Widget::Tor), "Tor: no answer", "one is off, the other runs and doesn't reply");
        assert_eq!(s.apply("two", "SignalTor", "100"), None);
        s.tor_has_answered("two");
        s.tor_is_off("one");
        assert_eq!(s.describe(Widget::Tor), "Tor is connected", "one of them is enough");
        assert_eq!(s.apply("one", "SignalTor", "20"), None);
        assert_eq!(s.apply("one", "SignalTor", "200"), None);
        assert_eq!(s.apply("two", "SignalTor", "200"), Some("Tor disconnected".into()));
    }

    #[test]
    fn sound() {
        let mut s = Status::default();
        s.apply("qube", "SignalSound", "U50");
        assert_eq!(s.describe(Widget::Sound), "Volume: 50 %");
        s.apply("qube", "SignalSound", "M50");
        assert_eq!(s.describe(Widget::Sound), "Sound is muted");
    }

    #[test]
    fn nonsense_changes_nothing() {
        let mut s = Status::default();
        for service in ["SignalWifi", "SignalTor", "SignalVPN", "SignalSound", "Other"] {
            for argument in ["", "-", "101", "+5", "300", "ST-", "ST-7", "EN-2", "LN-2", "LN-", "SI-101", "SI--1", "U", "U101", "M-1", "é"] {
                assert_eq!(s.apply("qube", service, argument), None);
            }
        }
        assert_eq!((s.wifi.link, s.tor.link, s.vpn.link, s.sound.known), (Link::Unknown, Link::Unknown, Link::Unknown, false));
        assert_eq!(printable("a\u{202e}b\nc\u{200b}"), "a?b?c?");
        assert_eq!(printable(&"x".repeat(100)).len(), 32);
    }
}
