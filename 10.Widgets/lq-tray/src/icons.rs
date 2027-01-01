//! The four icons. There are no picture files: each icon is a function that says, for a point of a
//! square from (0,0) top left to (1,1) bottom right, what ink is there. `Canvas::icon` asks it for
//! 16 points per pixel, so the icons are sharp in every size.
//!
//! State is shown by shape, not by colour: Qubes may tint the icons in the colour of their qube.

use crate::status::{Link, Status, Widget};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Ink {
    None,
    /// The part of the icon that is not lit
    Dim,
    Full,
}

fn lit(yes: bool) -> Ink {
    if yes { Ink::Full } else { Ink::Dim }
}

fn distance(x: f32, y: f32, to_x: f32, to_y: f32) -> f32 {
    (x - to_x).hypot(y - to_y)
}

/// What is at a point of a widget's icon
pub fn ink(widget: Widget, status: &Status, x: f32, y: f32) -> Ink {
    // a line across the icon, with a gap on both sides, for "switched off" and "not connected"
    let crossed = match widget {
        Widget::Wifi => status.wifi.link == Link::Off && !status.wifi.wired,
        Widget::Tor => matches!(status.tor.link, Link::Down | Link::Inactive),
        Widget::Vpn => status.vpn.link == Link::Down,
        Widget::Sound => status.sound.known && status.sound.muted,
    };
    if crossed && (0.08..0.92).contains(&x) {
        let away = (x - y).abs();
        if away < 0.06 {
            return Ink::Full;
        }
        if away < 0.14 {
            return Ink::None;
        }
    }
    match widget {
        Widget::Wifi if status.wifi.wired => socket(x, y),
        Widget::Wifi => {
            let bars = match status.wifi.link {
                Link::Up => status.wifi.bars(),
                Link::Connecting => 1,
                _ => 0,
            };
            wifi(bars, x, y)
        }
        Widget::Tor => {
            let height = match status.tor.link {
                Link::Up => 1.0,
                Link::Connecting => status.tor.percent as f32 / 100.0,
                _ => 0.0,
            };
            onion(height, x, y)
        }
        Widget::Vpn => padlock(status.vpn.link, x, y),
        Widget::Sound => speaker(if status.sound.known && !status.sound.muted { status.sound.volume } else { 0 }, x, y),
    }
}

/// A dot and three arcs above it; `bars` of these four are lit
pub fn wifi(bars: u8, x: f32, y: f32) -> Ink {
    let away = distance(x, y, 0.5, 0.86);
    if away < 0.09 {
        return lit(bars >= 1);
    }
    let above = 0.86 - y > (x - 0.5).abs();
    for (bar, radius) in [(2, 0.26), (3, 0.44), (4, 0.62)] {
        if above && (away - radius).abs() < 0.055 {
            return lit(bars >= bar);
        }
    }
    Ink::None
}

/// The socket for a network cable: a square with a hole that gets narrower in two steps, and contacts
/// in it. Measured in the pixels of a tray's usual 22 x 22, where it is sharp that way.
fn socket(x: f32, y: f32) -> Ink {
    let (from_mid, y) = ((x - 0.5).abs() * 22.0, y * 22.0);
    let square = from_mid < 10.0 && (2.0..20.0).contains(&y);
    let half = if y < 13.0 { 8.0 } else if y < 15.0 { 5.0 } else { 3.0 };
    let hole = (4.0..17.0).contains(&y) && from_mid < half;
    let contact = y < 8.0 && ((1.0..2.0).contains(&from_mid) || (4.0..5.0).contains(&from_mid));
    if square && (!hole || contact) { Ink::Full } else { Ink::None }
}

/// An onion cut in half, lit from below up to `height` (0 to 1)
fn onion(height: f32, x: f32, y: f32) -> Ink {
    let (mid, bottom) = (0.5, 0.94);
    // half the width of the onion of this size at the height y: a round bulb with a pointed tip
    let inside = |size: f32| {
        let up = (bottom - (1.0 - size) * 0.16 - y) / (0.88 * size);
        if !(0.0..=1.0).contains(&up) {
            return false;
        }
        let half = if up < 0.6 { (1.0 - ((up - 0.38) / 0.40).powi(2)).max(0.0).sqrt() } else { 0.835 * ((1.0 - up) / 0.4).powf(1.6) };
        (x - mid).abs() < 0.42 * size * half.max(if up > 0.6 { 0.09 } else { 0.0 })
    };
    let skin = inside(1.0) && !inside(0.80);
    let ring = inside(0.58) && !inside(0.36);
    if skin || ring { lit(height > 0.0 && 1.0 - (y - 0.06) / 0.88 <= height) } else { Ink::None }
}

/// Closed when the VPN is connected, open when it isn't
fn padlock(link: Link, x: f32, y: f32) -> Ink {
    let body = (0.18..0.82).contains(&x) && (0.46..0.92).contains(&y);
    let keyhole = distance(x, y, 0.5, 0.66) < 0.07 || ((x - 0.5).abs() < 0.03 && (0.66..0.80).contains(&y));
    if body {
        return if keyhole { Ink::None } else { lit(link == Link::Up) };
    }
    let lift = if link == Link::Up { 0.0 } else { 0.08 };
    let (from_mid, top) = ((x - 0.5).abs(), 0.34 - lift);
    let arc = y < top && (distance(x, y, 0.5, top) - 0.20).abs() < 0.055;
    let legs = (top..0.46).contains(&y) && (from_mid - 0.20).abs() < 0.055 && (link == Link::Up || x < 0.5 || y < top + 0.04);
    if arc || legs { lit(matches!(link, Link::Up | Link::Connecting)) } else { Ink::None }
}

/// A loudspeaker with three arcs, lit by volume
fn speaker(volume: u8, x: f32, y: f32) -> Ink {
    let from_mid = (y - 0.5).abs();
    let magnet = (0.06..0.24).contains(&x) && from_mid < 0.15;
    let cone = (0.24..0.46).contains(&x) && from_mid < 0.15 + (x - 0.24);
    if magnet || cone {
        return lit(volume > 0);
    }
    let away = distance(x, y, 0.42, 0.5);
    for (least, radius) in [(1, 0.18), (34, 0.34), (67, 0.50)] {
        if x - 0.42 > from_mid && (away - radius).abs() < 0.045 {
            return lit(volume >= least);
        }
    }
    Ink::None
}

#[cfg(test)]
mod tests {
    use super::*;

    /// How much of the icon is lit, and how much is there at all, in points of 100 x 100
    fn count(widget: Widget, status: &Status) -> (usize, usize) {
        let all = (0..10000).map(|n| ink(widget, status, (n % 100) as f32 / 100.0, (n / 100) as f32 / 100.0));
        all.fold((0, 0), |(full, any), ink| (full + (ink == Ink::Full) as usize, any + (ink != Ink::None) as usize))
    }

    #[test]
    fn more_signal_is_more_light() {
        let mut status = Status::default();
        for widget in crate::status::WIDGETS {
            let (full, any) = count(widget, &status);
            assert_eq!(full, 0, "{widget:?} is grey until its qube has answered");
            assert!(any > 1000, "{widget:?} can be seen");
        }
        let mut last = 0;
        for argument in ["ST-30", "SI-26", "SI-51", "SI-76"] {
            status.apply("qube", "SignalWifi", argument);
            if argument == "SI-26" {
                status.apply("qube", "SignalWifi", "ST-100");
            }
            let (full, _) = count(Widget::Wifi, &status);
            assert!(full > last);
            last = full;
        }
        status.apply("qube", "SignalWifi", "EN-0");
        status.apply("qube", "SignalWifi", "LN-1");
        let (full, any) = count(Widget::Wifi, &status);
        assert!(full > 2000 && full == any, "the cable is in use: another icon, and no line across");
        last = 0;
        for argument in ["10", "50", "100"] {
            status.apply("qube", "SignalTor", argument);
            let (full, any) = count(Widget::Tor, &status);
            assert!(full > last && (full == any) == (argument == "100"));
            last = full;
        }
    }
}
