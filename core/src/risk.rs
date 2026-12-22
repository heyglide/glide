//! A fixed safety gate for destructive actions. It runs locally on every action, so
//! no model call is spent on safety checks, and it asks even when the model forgot
//! to mark an action as sensitive.

/// Shell text that destroys data or escalates privileges.
const COMMANDS: &[&str] = &[
    "rm -rf",
    "rm -fr",
    "rm -r ",
    "sudo ",
    "mkfs",
    "dd if=",
    "diskutil erase",
    ":(){",
    "chmod -r 777 /",
    "> /dev/disk",
    "shutdown -",
    "sudo reboot",
    "git push --force",
    "git push -f",
    "git reset --hard",
    "drop table",
    "drop database",
];

/// Shortcuts that quit, lock, or delete.
const SHORTCUTS: &[&str] =
    &["cmd+q", "cmd+delete", "cmd+backspace", "cmd+shift+delete", "cmd+shift+backspace", "cmd+alt+shift+delete", "ctrl+cmd+q"];

/// Button labels for purchases and irreversible deletions, matched as whole phrases.
const LABELS: &[&str] = &[
    "buy",
    "buy now",
    "purchase",
    "checkout",
    "check out",
    "place order",
    "place your order",
    "complete order",
    "confirm order",
    "complete purchase",
    "pay",
    "pay now",
    "subscribe",
    "start subscription",
    "confirm payment",
    "empty trash",
    "delete account",
    "delete permanently",
    "erase",
];

/// Why an action needs the user's OK, if it does.
pub fn check(tool: &str, text: &str, keys: &str, target_label: Option<&str>) -> Option<String> {
    let t = text.to_lowercase();
    if let Some(c) = COMMANDS.iter().find(|c| t.contains(*c)) {
        return Some(format!("This types “{}”, which can delete data or change your system", c.trim()));
    }
    if tool == "key" {
        let combo = normalize_combo(keys);
        if SHORTCUTS.contains(&combo.as_str()) {
            return Some(format!("{keys} can quit an app or delete items"));
        }
    }
    if let Some(label) = target_label {
        let l = words(label);
        if LABELS.iter().any(|p| l.contains(&words(p))) {
            return Some(format!("“{label}” may buy something or delete data"));
        }
    }
    None
}

/// Lowercase words joined by single spaces, padded so `contains` matches whole words.
fn words(s: &str) -> String {
    let w: Vec<String> = s.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).map(str::to_lowercase).collect();
    format!(" {} ", w.join(" "))
}

/// `Command+Shift+Q` and `shift+cmd+q` both become `cmd+shift+q` (modifiers in a fixed order).
fn normalize_combo(keys: &str) -> String {
    let mut mods = vec![];
    let mut rest = vec![];
    for k in keys.to_lowercase().split('+').map(str::trim).filter(|k| !k.is_empty()) {
        match k {
            "ctrl" | "control" => mods.push((0, "ctrl")),
            "cmd" | "command" | "meta" | "super" | "mod" => mods.push((1, "cmd")),
            "alt" | "option" | "opt" => mods.push((2, "alt")),
            "shift" => mods.push((3, "shift")),
            "del" => rest.push("delete".to_string()),
            other => rest.push(other.to_string()),
        }
    }
    mods.sort();
    mods.dedup();
    mods.into_iter().map(|(_, m)| m.to_string()).chain(rest).collect::<Vec<_>>().join("+")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flags_destructive_actions() {
        assert!(check("type", "sudo rm -rf ~/Library", "", None).is_some());
        assert!(check("key", "", "Command+Q", None).is_some());
        assert!(check("key", "", "shift+cmd+delete", None).is_some());
        assert!(check("click", "", "", Some("Place your order")).is_some());
        assert!(check("click", "", "", Some("Buy Now")).is_some());
    }

    #[test]
    fn allows_ordinary_actions() {
        assert!(check("type", "hello world", "", None).is_none());
        assert!(check("key", "", "cmd+c", None).is_none());
        assert!(check("key", "", "cmd+shift+q", None).is_none());
        assert!(check("click", "", "", Some("Buyer guide")).is_none());
        assert!(check("click", "", "", Some("Payment history")).is_none());
        assert!(check("click", "", "", Some("Send")).is_none());
    }
}
