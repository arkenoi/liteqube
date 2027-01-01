//! The settings file, lines like "wifi=core-net". See lq-tray.conf for what they mean.

use crate::status::{Widget, WIDGETS};
use std::collections::HashMap;

pub struct Settings(HashMap<String, String>);

impl Settings {
    pub fn parse(text: &str) -> Settings {
        let lines = text.lines().map(str::trim).filter(|line| !line.starts_with('#'));
        let pairs = lines.filter_map(|line| line.split_once('='));
        Settings(pairs.map(|(name, value)| (name.trim().into(), value.trim().into())).collect())
    }

    pub fn get(&self, name: &str) -> &str {
        self.0.get(name).map_or("", String::as_str)
    }

    pub fn yes(&self, name: &str) -> bool {
        self.get(name) == "yes"
    }

    /// The qube a widget belongs to: the one it asks and gives commands to. For Tor there can be
    /// several, separated by spaces.
    pub fn qube(&self, widget: Widget) -> &str {
        self.get(match widget {
            Widget::Wifi => "wifi",
            Widget::Tor => "tor",
            Widget::Vpn => "vpn",
            Widget::Sound => "sound",
        })
    }

    /// Only the widgets that have a qube
    pub fn widgets(&self) -> Vec<Widget> {
        WIDGETS.into_iter().filter(|&widget| !self.qube(widget).is_empty()).collect()
    }
}

#[test]
fn lines_of_all_kinds() {
    let settings = Settings::parse("# a comment\nwifi=core-net\n tor = core-tor-u \nvpn=\nnonsense\nnotify=yes\n");
    assert_eq!(settings.qube(Widget::Wifi), "core-net");
    assert_eq!(settings.qube(Widget::Tor), "core-tor-u");
    assert_eq!(settings.widgets(), [Widget::Wifi, Widget::Tor]);
    assert!(settings.yes("notify") && !settings.yes("other"));
}
