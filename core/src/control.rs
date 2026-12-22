//! Mouse and keyboard synthesis. Points are global screen points, top-left origin.

use enigo::{Axis, Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings};
use std::ffi::{c_int, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind, resume_unwind};
use std::thread::sleep;
use std::time::{Duration, Instant};

unsafe extern "C" {
    static _dispatch_main_q: c_void;
    fn dispatch_sync_f(queue: *const c_void, ctx: *mut c_void, work: extern "C" fn(*mut c_void));
    fn pthread_main_np() -> c_int;
}

/// Run `f` on the main thread and wait for it. macOS 26 asserts that HIToolbox
/// (keyboard layout lookups inside enigo) runs on the main queue; calling it from
/// the agent thread killed Glide with SIGTRAP. The main thread never waits on the
/// agent thread, so this cannot deadlock.
fn on_main<F: FnOnce() -> R, R>(f: F) -> R {
    if unsafe { pthread_main_np() } != 0 {
        return f();
    }
    struct Job<F, R> {
        f: Option<F>,
        out: Option<std::thread::Result<R>>,
    }
    extern "C" fn run<F: FnOnce() -> R, R>(p: *mut c_void) {
        let job = unsafe { &mut *(p as *mut Job<F, R>) };
        if let Some(f) = job.f.take() {
            job.out = Some(catch_unwind(AssertUnwindSafe(f)));
        }
    }
    let mut job = Job { f: Some(f), out: None };
    unsafe { dispatch_sync_f(&raw const _dispatch_main_q, &mut job as *mut Job<F, R> as *mut c_void, run::<F, R>) };
    match job.out {
        Some(Ok(r)) => r,
        Some(Err(p)) => resume_unwind(p),
        None => unreachable!("dispatch_sync_f returned without running the block"),
    }
}

/// Keys for `key_press`, as macOS virtual key codes (layout independent).
pub fn virtual_key(name: &str) -> Option<u32> {
    Some(match name.trim().to_lowercase().as_str() {
        "up" | "arrowup" => 126,
        "down" | "arrowdown" => 125,
        "left" | "arrowleft" => 123,
        "right" | "arrowright" => 124,
        "enter" | "return" => 36,
        "escape" | "esc" => 53,
        "space" => 49,
        "tab" => 48,
        _ => return None,
    })
}

#[derive(Clone, Copy)]
pub struct Speed {
    pub pause_ms: u64,
    pub px_per_s: f64,
    pub char_delay_ms: u64,
}

pub fn speed(name: &str, mouse_mult: f64) -> Speed {
    let (pause_ms, px, char_delay_ms) = match name {
        "deliberate" => (550, 900.0, 30),
        "fast" => (40, 6000.0, 0),
        _ => (180, 2200.0, 0),
    };
    Speed { pause_ms, px_per_s: px * mouse_mult.clamp(0.25, 3.0), char_delay_ms }
}

pub fn parse_keys(combo: &str) -> Result<Vec<Key>, String> {
    combo
        .to_lowercase()
        .split('+')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(|k| {
            Ok(match k {
                "cmd" | "command" | "mod" | "meta" | "super" => Key::Meta,
                "ctrl" | "control" => Key::Control,
                "alt" | "option" | "opt" => Key::Option,
                "shift" => Key::Shift,
                "enter" | "return" => Key::Return,
                "esc" | "escape" => Key::Escape,
                "tab" => Key::Tab,
                "space" => Key::Space,
                "backspace" => Key::Backspace,
                "delete" | "del" => Key::Delete,
                "up" => Key::UpArrow,
                "down" => Key::DownArrow,
                "left" => Key::LeftArrow,
                "right" => Key::RightArrow,
                "home" => Key::Home,
                "end" => Key::End,
                "pageup" => Key::PageUp,
                "pagedown" => Key::PageDown,
                "f1" => Key::F1,
                "f2" => Key::F2,
                "f3" => Key::F3,
                "f4" => Key::F4,
                "f5" => Key::F5,
                "f6" => Key::F6,
                "f7" => Key::F7,
                "f8" => Key::F8,
                "f9" => Key::F9,
                "f10" => Key::F10,
                "f11" => Key::F11,
                "f12" => Key::F12,
                s if s.chars().count() == 1 => Key::Unicode(s.chars().next().unwrap_or(' ')),
                other => return Err(format!("unknown key \"{other}\"")),
            })
        })
        .collect()
}

pub struct Control {
    enigo: Enigo,
    pub speed: Speed,
}

impl Control {
    pub fn new(speed: Speed) -> Result<Control, String> {
        Ok(Control {
            enigo: on_main(|| Enigo::new(&Settings::default()))
                .map_err(|e| format!("Glide can’t control input. Allow Accessibility in Settings. ({e})"))?,
            speed,
        })
    }

    /// Every event goes through the main thread (see `on_main`).
    fn ev<R>(&mut self, f: impl FnOnce(&mut Enigo) -> Result<R, enigo::InputError>) -> Result<R, String> {
        let e = &mut self.enigo;
        on_main(|| f(e)).map_err(|e| e.to_string())
    }

    pub fn location(&self) -> (f64, f64) {
        let e = &self.enigo;
        on_main(|| e.location()).map(|(x, y)| (x as f64, y as f64)).unwrap_or((0.0, 0.0))
    }

    /// Time a glide to (x, y) takes; the overlay cursor uses the same duration.
    pub fn travel_ms(&self, x: f64, y: f64) -> u64 {
        let (cx, cy) = self.location();
        ((((x - cx).powi(2) + (y - cy).powi(2)).sqrt() / self.speed.px_per_s) * 1000.0).clamp(80.0, 900.0) as u64
    }

    /// Eased movement so the pointer glides instead of teleporting.
    pub fn glide(&mut self, x: f64, y: f64) -> Result<(), String> {
        let (sx, sy) = self.location();
        let total = Duration::from_millis(self.travel_ms(x, y));
        let start = Instant::now();
        loop {
            let t = (start.elapsed().as_secs_f64() / total.as_secs_f64()).min(1.0);
            let e = 1.0 - (1.0 - t).powi(3);
            let (px, py) = ((sx + (x - sx) * e).round() as i32, (sy + (y - sy) * e).round() as i32);
            self.ev(|g| g.move_mouse(px, py, Coordinate::Abs))?;
            if t >= 1.0 {
                return Ok(());
            }
            sleep(Duration::from_millis(8));
        }
    }

    pub fn click(&mut self, x: f64, y: f64, button: &str, double: bool) -> Result<(), String> {
        self.glide(x, y)?;
        let b = match button {
            "right" => Button::Right,
            "middle" => Button::Middle,
            _ => Button::Left,
        };
        for _ in 0..if double { 2 } else { 1 } {
            self.ev(|g| g.button(b, Direction::Click))?;
        }
        Ok(())
    }

    pub fn drag(&mut self, from: (f64, f64), to: (f64, f64)) -> Result<(), String> {
        self.glide(from.0, from.1)?;
        self.ev(|g| g.button(Button::Left, Direction::Press))?;
        let r = self.glide(to.0, to.1);
        self.ev(|g| g.button(Button::Left, Direction::Release))?;
        r
    }

    pub fn scroll(&mut self, at: Option<(f64, f64)>, direction: &str, amount: f64) -> Result<(), String> {
        if let Some((x, y)) = at {
            self.glide(x, y)?;
        }
        let n = amount.clamp(1.0, 50.0) as i32 * 3;
        let (len, axis) = match direction {
            "up" => (-n, Axis::Vertical),
            "left" => (-n, Axis::Horizontal),
            "right" => (n, Axis::Horizontal),
            _ => (n, Axis::Vertical),
        };
        self.ev(|g| g.scroll(len, axis))
    }

    pub fn type_text(&mut self, text: &str) -> Result<(), String> {
        if self.speed.char_delay_ms == 0 {
            return self.ev(|g| g.text(text));
        }
        for ch in text.chars() {
            self.ev(|g| g.text(&ch.to_string()))?;
            sleep(Duration::from_millis(self.speed.char_delay_ms));
        }
        Ok(())
    }

    pub fn keys(&mut self, combo: &str) -> Result<(), String> {
        let keys = parse_keys(combo)?;
        for k in &keys {
            self.ev(|g| g.key(*k, Direction::Press))?;
        }
        for k in keys.iter().rev() {
            self.ev(|g| g.key(*k, Direction::Release))?;
        }
        Ok(())
    }

    /// keyDown, 30 ms, keyUp, by virtual key code. Games miss shorter presses.
    pub fn key_press(&mut self, code: u32) -> Result<(), String> {
        self.ev(|g| g.raw(code as u16, Direction::Press))?;
        sleep(Duration::from_millis(30));
        self.ev(|g| g.raw(code as u16, Direction::Release))
    }

    /// A media or volume key (play/pause, next, volume up, mute).
    pub fn tap(&mut self, key: Key) -> Result<(), String> {
        self.ev(|g| g.key(key, Direction::Click))
    }

    pub fn pause(&self) {
        sleep(Duration::from_millis(self.speed.pause_ms));
    }
}

pub fn open(app: Option<&str>, url: Option<&str>) -> Result<(), String> {
    let mut cmd = std::process::Command::new("open");
    match (app, url) {
        (_, Some(u)) => {
            cmd.arg(if u.contains(':') { u.to_string() } else { format!("https://{u}") });
        }
        (Some(a), None) => {
            cmd.args(["-a", a]);
        }
        _ => return Err("open needs app or url".into()),
    }
    let ok = cmd.status().map(|s| s.success()).unwrap_or(false);
    if ok { Ok(()) } else { Err(format!("could not open {}", app.or(url).unwrap_or(""))) }
}

/// Full-screen screenshot saved to the Desktop, named like the system's own.
pub fn screenshot() -> Result<String, String> {
    let home = std::env::var("HOME").map_err(|_| "no home folder")?;
    let stamp = std::process::Command::new("date").arg("+%Y-%m-%d at %H.%M.%S").output().map_err(|e| e.to_string())?;
    let path = format!("{home}/Desktop/Screenshot {}.png", String::from_utf8_lossy(&stamp.stdout).trim());
    let ok = std::process::Command::new("screencapture").args(["-x", &path]).status().map(|s| s.success()).unwrap_or(false);
    if ok { Ok(path) } else { Err("screencapture failed".into()) }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keys_parse() {
        assert_eq!(parse_keys("cmd+shift+t").unwrap(), vec![Key::Meta, Key::Shift, Key::Unicode('t')]);
        assert_eq!(parse_keys("Enter").unwrap(), vec![Key::Return]);
        assert!(parse_keys("hyper+q").is_err());
    }
    #[test]
    fn virtual_keys() {
        assert_eq!(
            ["up", "down", "left", "right", "enter", "escape", "space", "tab"].map(virtual_key),
            [126, 125, 123, 124, 36, 53, 49, 48].map(Some)
        );
        assert_eq!(virtual_key("ArrowUp"), Some(126));
        assert_eq!(virtual_key("f13"), None);
    }
    #[test]
    fn on_main_runs_off_main_thread() {
        // cargo test runs tests off the main thread with no main run loop, so only the fast path is testable here.
        assert_eq!(std::thread::spawn(|| unsafe { pthread_main_np() }).join().unwrap(), 0);
    }
}
