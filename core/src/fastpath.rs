//! Commands simple enough to run without asking the model: no tokens, no wait.

use enigo::Key;

#[derive(Debug, PartialEq)]
pub enum Command {
    OpenApp(String),
    OpenUrl(String),
    Screenshot,
    Media(Key, &'static str),
    Keys(String),
}

/// A task this short with one of these verbs is one action. Anything longer, or with
/// "and"/"then", goes to the model.
pub fn parse(task: &str) -> Option<Command> {
    let t = task.trim().trim_end_matches(['.', '!', '?']).trim().to_lowercase();
    let words: Vec<&str> = t.split_whitespace().collect();
    if words.is_empty() || words.len() > 5 || words.iter().any(|w| matches!(*w, "and" | "then" | "&" | "after")) || t.contains(',') {
        return None;
    }
    let media = |k: Key, done: &'static str| Some(Command::Media(k, done));
    match t.as_str() {
        "play" | "pause" | "resume" | "play music" | "pause music" | "play/pause" | "pause the music" | "resume music" => {
            return media(Key::MediaPlayPause, "Toggled play/pause.");
        }
        "next" | "next track" | "next song" | "skip" | "skip song" | "skip track" => {
            return media(Key::MediaNextTrack, "Skipped to the next track.");
        }
        "previous" | "previous track" | "previous song" | "last song" | "go back a song" => {
            return media(Key::MediaPrevTrack, "Went back a track.");
        }
        "volume up" | "louder" | "turn it up" | "turn up the volume" => return media(Key::VolumeUp, "Turned the volume up."),
        "volume down" | "quieter" | "turn it down" | "turn down the volume" => return media(Key::VolumeDown, "Turned the volume down."),
        "mute" | "unmute" | "mute sound" | "toggle mute" => return media(Key::VolumeMute, "Toggled mute."),
        "screenshot" | "take a screenshot" | "take screenshot" | "screenshot my screen" | "take a screen shot" => {
            return Some(Command::Screenshot);
        }
        _ => {}
    }
    let rest = |n: usize| task.trim().trim_end_matches(['.', '!', '?']).split_whitespace().skip(n).collect::<Vec<_>>().join(" ");
    match words.as_slice() {
        ["press", combo] if crate::control::parse_keys(combo).is_ok() => Some(Command::Keys(combo.to_string())),
        ["open" | "launch" | "start", ..] if words.len() > 1 => target(rest(1)),
        ["switch" | "go", "to", ..] if words.len() > 2 => target(rest(2)),
        ["focus", ..] if words.len() > 1 => target(rest(1)),
        _ => None,
    }
}

/// `youtube.com` and `https://…` are URLs; anything else is an app name.
fn target(name: String) -> Option<Command> {
    let name = name.trim_start_matches("the ").trim().to_string();
    if name.is_empty() || name.split_whitespace().count() > 3 {
        return None;
    }
    let url = name.starts_with("http://")
        || name.starts_with("https://")
        || (!name.contains(' ') && name.contains('.') && !name.ends_with(".app"));
    Some(if url { Command::OpenUrl(name) } else { Command::OpenApp(name.trim_end_matches(".app").to_string()) })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn handles_single_commands() {
        assert_eq!(parse("Open Safari"), Some(Command::OpenApp("Safari".into())));
        assert_eq!(parse("open the App Store."), Some(Command::OpenApp("App Store".into())));
        assert_eq!(parse("switch to Notes"), Some(Command::OpenApp("Notes".into())));
        assert_eq!(parse("open github.com"), Some(Command::OpenUrl("github.com".into())));
        assert_eq!(parse("Pause"), Some(Command::Media(Key::MediaPlayPause, "Toggled play/pause.")));
        assert_eq!(parse("take a screenshot"), Some(Command::Screenshot));
        assert_eq!(parse("press cmd+shift+t"), Some(Command::Keys("cmd+shift+t".into())));
    }

    #[test]
    fn leaves_real_tasks_to_the_model() {
        assert_eq!(parse("open Safari and search for cats"), None);
        assert_eq!(parse("open the file I was working on yesterday"), None);
        assert_eq!(parse("play 2048 for me"), None);
        assert_eq!(parse("go to"), None);
        assert_eq!(parse("press the blue button"), None);
    }
}
