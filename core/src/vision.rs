//! Decides, each turn, whether the model gets a screenshot, the element map, or a note
//! that nothing changed. Images are the expensive part of every turn.

#[derive(Default)]
pub struct Gate {
    sent_hash: Option<u64>,
    sent_map: Option<String>,
}

/// What to put in this turn's message.
#[derive(Debug, PartialEq)]
pub struct Plan {
    pub image: bool,
    /// The element map, or `None` when it is unchanged since it was last sent.
    pub map: Option<String>,
    pub notes: Vec<&'static str>,
}

pub fn parse_hash(hex: &str) -> Option<u64> {
    u64::from_str_radix(hex.trim_start_matches("0x"), 16).ok()
}

impl Gate {
    /// `want_image`: the model asked to look, or the element map is too sparse to act on.
    pub fn plan(&mut self, map: String, hash: Option<u64>, want_image: bool) -> Plan {
        let mut notes = vec![];
        let map = if self.sent_map.as_deref() == Some(map.as_str()) {
            notes.push("[elements unchanged]");
            None
        } else {
            self.sent_map = Some(map.clone());
            Some(map)
        };
        // The shell hashes a quantized thumbnail, so frames that look the same hash equal.
        let unchanged = hash.is_some() && self.sent_hash == hash;
        let image = want_image && !unchanged;
        if want_image && unchanged {
            notes.push("[screen looks unchanged since the last screenshot]");
        }
        if image {
            self.sent_hash = hash;
        }
        Plan { image, map, notes }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn skips_unchanged_frames_and_maps() {
        let mut g = Gate::default();
        let first = g.plan("[1] btn \"OK\"".into(), Some(0xff00), true);
        assert!(first.image && first.map.is_some());
        // Same frame, same map.
        let again = g.plan("[1] btn \"OK\"".into(), Some(0xff00), true);
        assert_eq!(
            again,
            Plan { image: false, map: None, notes: vec!["[elements unchanged]", "[screen looks unchanged since the last screenshot]"] }
        );
        // Changed frame.
        assert!(g.plan("[1] btn \"OK\"".into(), Some(0x00ff), true).image);
        // No image wanted: the map alone.
        let text = g.plan("[1] btn \"Next\"".into(), Some(0x1234), false);
        assert!(!text.image && text.map.is_some());
        assert_eq!(parse_hash("0xff"), Some(255));
    }
}
