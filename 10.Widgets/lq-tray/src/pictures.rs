//! Pictures in place of our own icons, for a desktop that has its own style. The setting `pictures`
//! names a directory with a file for each state, such as wifi-3.xpm. The files are XPM, a text format
//! of X: a header "WIDTH HEIGHT COLOURS 1", a line for each colour, then a letter for each pixel.

use crate::draw::Pixel;
use crate::status::{Link, Status, Widget};
use std::fs;
use std::path::Path;

/// A bigger picture doesn't fit into a tray, and a bigger file is no icon
const LARGEST: usize = 64;
const LARGEST_FILE: u64 = 16 * 1024;

pub struct Picture {
    pub width: usize,
    pub height: usize,
    /// Either opaque or 0, see-through
    pub pixels: Vec<Pixel>,
}

/// The picture for the state of this widget, or None if there is no file that can be read
pub fn find(directory: &str, widget: Widget, status: &Status) -> Option<Picture> {
    let file = Path::new(directory).join(format!("{}.xpm", name(widget, status)));
    let about = fs::metadata(&file).ok()?;
    if directory.is_empty() || !about.is_file() || about.len() > LARGEST_FILE {
        return None;
    }
    parse(&fs::read_to_string(file).ok()?)
}

/// What the file for this state is called
fn name(widget: Widget, status: &Status) -> String {
    let link = |link: Link| match link {
        Link::Inactive => "inactive",
        Link::Unknown => "unknown",
        Link::Off => "off",
        Link::Down => "down",
        Link::Connecting => "connecting",
        Link::Up => "up",
    };
    match widget {
        Widget::Wifi if status.wifi.wired => "wired".into(),
        Widget::Wifi if status.wifi.link == Link::Up => format!("wifi-{}", status.wifi.bars()),
        Widget::Wifi => format!("wifi-{}", link(status.wifi.link)),
        Widget::Tor => format!("tor-{}", link(status.tor.link)),
        Widget::Vpn => format!("vpn-{}", link(status.vpn.link)),
        Widget::Sound if !status.sound.known => "sound-unknown".into(),
        Widget::Sound if status.sound.muted => "sound-muted".into(),
        Widget::Sound => format!("sound-{}", status.sound.arcs()),
    }
}

/// None for everything that isn't exactly as described above
fn parse(text: &str) -> Option<Picture> {
    // XPM is a piece of C: only what is in quotes matters
    let mut lines = text.split('"').skip(1).step_by(2);
    let header: Vec<usize> = lines.next()?.split_whitespace().map(|number| number.parse().ok()).collect::<Option<_>>()?;
    let [width, height, colors, 1] = header[..] else { return None };
    if !(1..=LARGEST).contains(&width) || !(1..=LARGEST).contains(&height) || colors > 256 {
        return None;
    }
    // the colour of each letter
    let mut palette = [None; 256];
    for _ in 0..colors {
        let (letter, kinds) = lines.next()?.as_bytes().split_first()?;
        let kinds: Vec<&str> = std::str::from_utf8(kinds).ok()?.split_whitespace().collect();
        // pairs such as "c #ff0000"; the other kinds are for screens without colours
        let color = kinds.chunks_exact(2).find(|pair| pair[0] == "c")?[1];
        palette[*letter as usize] = Some(if color == "None" { 0 } else { 0xff00_0000 | rgb(color)? });
    }
    let mut pixels = Vec::new();
    for _ in 0..height {
        let line = lines.next()?.as_bytes();
        if line.len() != width {
            return None;
        }
        for letter in line {
            pixels.push(palette[*letter as usize]?);
        }
    }
    Some(Picture { width, height, pixels })
}

/// "#rrggbb"
fn rgb(color: &str) -> Option<u32> {
    let digits = color.strip_prefix('#').filter(|digits| digits.len() == 6 && digits.bytes().all(|c| c.is_ascii_hexdigit()))?;
    u32::from_str_radix(digits, 16).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    const GOOD: &str = "/* XPM */\nstatic char *a[] = {\n\"2 2 2 1\",\n\"  c None\",\n\". s light m white c #ff8000\",\n\". \",\n\" .\"\n};\n";

    #[test]
    fn good_and_broken_files() {
        let picture = parse(GOOD).unwrap();
        assert_eq!((picture.width, picture.height), (2, 2));
        assert_eq!(picture.pixels, [0xffff_8000, 0, 0, 0xffff_8000]);
        for (from, to) in [
            ("2 2 2 1", "2 3 2 1"),              // a line is missing
            ("2 2 2 1", "3 2 2 1"),              // lines too short
            ("2 2 2 1", "2 2 2 2"),              // two letters per pixel
            ("2 2 2 1", "2 2 99999999999 1"),
            ("2 2 2 1", "99999999999999999999 2 2 1"),
            ("2 2 2 1", "65 2 2 1"),
            ("2 2 2 1", "-2 2 2 1"),
            ("2 2 2 1", ""),
            ("#ff8000", "orange"),
            ("#ff8000", "#+f8000"),
            (" .\"", " x\""),                    // a letter without a colour
            (" .\"", " \u{20ac}\""),
            ("/* XPM */", "\""),
        ] {
            assert!(parse(&GOOD.replacen(from, to, 1)).is_none(), "{from} {to}");
        }
        for end in 0..GOOD.len() - 6 {
            assert!(parse(&GOOD[..end]).is_none(), "cut off at {end}");
        }
    }

    #[test]
    fn names_of_states() {
        let mut status = Status::default();
        let names = |status: &Status| crate::status::WIDGETS.map(|widget| name(widget, status)).join(" ");
        assert_eq!(names(&status), "wifi-unknown tor-unknown vpn-unknown sound-unknown");
        for (service, argument) in [("SignalWifi", "ST-100"), ("SignalTor", "40"), ("SignalSound", "U50")] {
            status.apply("qube", service, argument);
        }
        assert_eq!(names(&status), "wifi-0 tor-connecting vpn-unknown sound-2");
        for (service, argument) in [("SignalWifi", "SI-100"), ("SignalTor", "100"), ("SignalSound", "U0")] {
            status.apply("qube", service, argument);
        }
        assert_eq!(names(&status), "wifi-4 tor-up vpn-unknown sound-0");
        status.apply("qube", "SignalWifi", "LN-1");
        assert_eq!(names(&status), "wired tor-up vpn-unknown sound-0");
    }
}
