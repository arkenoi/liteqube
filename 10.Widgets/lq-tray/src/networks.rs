//! The list of WiFi networks, the answer of liteqube.WifiList. One line for each:
//!
//!     486f6d65 73 wpa-psk 5b3c1e52-1f0b-4f5a-9d6e-0a4c2f1b7d11 yes
//!
//! The name in hexadecimal digits, signal strength, kind of security, the UUID of the saved
//! connection or "-", and whether we are connected to it. Strangers choose the names.

use crate::status::{percent, printable};

#[derive(Clone, PartialEq, Debug)]
pub struct Network {
    /// The name as the network sends it, in hexadecimal digits
    pub hex: String,
    /// The name to show
    pub name: String,
    pub signal: u8,
    /// open, wpa-psk or sae; anything else has to be set up in core-net
    pub security: String,
    /// The saved connection, if there is one
    pub uuid: Option<String>,
    pub active: bool,
}

/// More lines than this are not read
const MOST: usize = 200;

pub fn parse(answer: &str, ascii_only: bool) -> Vec<Network> {
    let mut networks: Vec<Network> = Vec::new();
    for network in answer.lines().take(MOST).filter_map(|line| parse_line(line, ascii_only)) {
        // one network can have many stations: keep the one in use, or the strongest
        match networks.iter_mut().find(|n| n.hex == network.hex && n.security == network.security) {
            Some(known) if (network.active, network.signal) > (known.active, known.signal) => *known = network,
            Some(_) => {}
            None => networks.push(network),
        }
    }
    // connected, then saved, then the strongest
    networks.sort_by_key(|n| (!n.active, n.uuid.is_none(), 100 - n.signal));
    networks
}

fn parse_line(line: &str, ascii_only: bool) -> Option<Network> {
    let [hex, signal, security, uuid, active] = line.split(' ').collect::<Vec<_>>().try_into().ok()?;
    let is_hex = |text: &str| text.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b));
    // a name has 1 to 32 bytes
    if hex.is_empty() || hex.len() > 64 || hex.len() % 2 != 0 || !is_hex(hex) {
        return None;
    }
    let bytes: Vec<u8> = (0..hex.len()).step_by(2).filter_map(|n| u8::from_str_radix(&hex[n..n + 2], 16).ok()).collect();
    let mut name = printable(&String::from_utf8_lossy(&bytes));
    if ascii_only {
        name = name.chars().map(|c| if c.is_ascii() { c } else { '?' }).collect();
    }
    let is_uuid = uuid.len() == 36 && uuid.split('-').all(is_hex);
    if uuid != "-" && !is_uuid {
        return None;
    }
    let security = if matches!(security, "open" | "wpa-psk" | "sae") { security } else { "other" };
    Some(Network {
        hex: hex.into(),
        name,
        signal: percent(signal)?,
        security: security.into(),
        uuid: is_uuid.then(|| uuid.into()),
        active: active == "yes",
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const UUID: &str = "5b3c1e52-1f0b-4f5a-9d6e-0a4c2f1b7d11";

    #[test]
    fn sorted_and_without_repetition() {
        let answer = format!("4f6e65 90 wpa-psk - no\n54776f 20 open - no\n54776f 60 open - no\n486f6d65 40 sae {UUID} no\n4d79 30 wpa-psk {UUID} yes\n");
        let networks = parse(&answer, false);
        let names: Vec<_> = networks.iter().map(|n| (n.name.as_str(), n.signal)).collect();
        assert_eq!(names, [("My", 30), ("Home", 40), ("One", 90), ("Two", 60)]);
    }

    #[test]
    fn names_from_strangers() {
        // "é" and a character that turns the direction of the text
        assert_eq!(parse("c3a9e280ae41 50 open - no", false)[0].name, "é?A");
        assert_eq!(parse("c3a9e280ae41 50 open - no", true)[0].name, "??A");
        assert_eq!(parse("41 50 wpa-eap - no", true)[0].security, "other");
        for line in ["", "4 50 open - no", "zz 50 open - no", "41 101 open - no", "41 50 open --help no", "41 50 open - no more",
            &format!("{} 50 open - no", "41".repeat(33))] {
            assert!(parse(line, false).is_empty(), "{line}");
        }
        assert_eq!(parse(&"41 50 open - no\n42 50 open - no\n".repeat(1000), false).len(), 2);
    }
}
