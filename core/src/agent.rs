//! The agent loop: look at the screen, ask the model, act, repeat.

use crate::ax::Ui;
use crate::control::{self, Control};
use crate::providers::{self, Msg, Provider, Reply, Tool, ToolCall};
use crate::store::{Settings, Store};
use crate::{fastpath, risk, vision};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::HashSet;
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{Arc, Mutex, mpsc};
use std::thread::sleep;
use std::time::{Duration, Instant};

/// What the shell provides: screen capture and an event sink.
pub trait Host: Send + Sync {
    /// The active window (or the whole display when `full`), its hash and its elements.
    fn capture(&self, full: bool) -> Result<Shot, String>;
    fn emit(&self, event: Value);
}

/// A screenshot plus the frame it covers (global points, top-left origin): the active
/// window or the whole display. `sx`,`sy` is the top-left of the screen it is on.
#[derive(Deserialize, Clone, Debug, Default)]
pub struct Shot {
    pub data: String,
    pub w: f64,
    pub h: f64,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    #[serde(default)]
    pub sx: Option<f64>,
    #[serde(default)]
    pub sy: Option<f64>,
    /// 64-bit hash of the frame's thumbnail, hex.
    #[serde(default)]
    pub hash: Option<String>,
    #[serde(default)]
    pub ui: Option<Ui>,
}

impl Shot {
    /// Screenshot pixel -> (global point, overlay-local point).
    pub fn map(&self, x: f64, y: f64) -> ((f64, f64), (f64, f64)) {
        let lx = (x * self.width / self.w).clamp(0.0, self.width - 1.0);
        let ly = (y * self.height / self.h).clamp(0.0, self.height - 1.0);
        let (ox, oy) = self.offset();
        ((self.x + lx, self.y + ly), (ox + lx, oy + ly))
    }
    /// Where the shot starts inside its screen, which is the overlay's local space.
    fn offset(&self) -> (f64, f64) {
        (self.x - self.sx.unwrap_or(self.x), self.y - self.sy.unwrap_or(self.y))
    }
    /// Global point -> overlay-local point.
    fn local(&self, g: (f64, f64)) -> (f64, f64) {
        (g.0 - self.sx.unwrap_or(self.x), g.1 - self.sy.unwrap_or(self.y))
    }
    fn scale(&self) -> (f64, f64) {
        (self.width / self.w, self.height / self.h)
    }
}

/// Normalized `annotate.shapes` -> overlay events in local points.
fn shape_events(a: &Value, shot: &Shot) -> Vec<Value> {
    let seconds = a["seconds"].as_f64().unwrap_or(8.0);
    let (ox, oy) = shot.offset();
    let pt = |x: f64, y: f64| (ox + x.clamp(0.0, 1.0) * shot.width, oy + y.clamp(0.0, 1.0) * shot.height);
    a["shapes"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| {
            let n = |k: &str| s[k].as_f64().unwrap_or(0.0);
            let mut ev = match s["kind"].as_str()? {
                "ring" => {
                    let (x, y) = pt(n("x"), n("y"));
                    let d = s["radius"].as_f64().unwrap_or(0.04) * shot.width * 2.0;
                    json!({"shape": "circle", "x": x, "y": y, "w": d, "h": d})
                }
                "box" => {
                    let (x0, y0) = pt(n("x"), n("y"));
                    let (x1, y1) = pt(n("x") + n("w"), n("y") + n("h"));
                    json!({"shape": "box", "x": (x0 + x1) / 2.0, "y": (y0 + y1) / 2.0, "w": x1 - x0, "h": y1 - y0})
                }
                "arrow" => {
                    let (x, y) = pt(n("from_x"), n("from_y"));
                    let (tx, ty) = pt(n("to_x"), n("to_y"));
                    json!({"shape": "arrow", "x": x, "y": y, "to_x": tx, "to_y": ty})
                }
                "freehand" => {
                    let points: Vec<Value> = s["points"]
                        .as_array()?
                        .iter()
                        .filter_map(|p| {
                            let (x, y) = pt(p[0].as_f64()?, p[1].as_f64()?);
                            Some(json!([x, y]))
                        })
                        .collect();
                    if points.len() < 2 {
                        return None;
                    }
                    json!({"shape": "freehand", "x": points[0][0], "y": points[0][1], "points": points})
                }
                _ => return None,
            };
            ev["type"] = json!("annotate");
            ev["seconds"] = json!(seconds);
            if let Some(l) = s["label"].as_str() {
                ev["text"] = json!(l);
            }
            Some(ev)
        })
        .collect()
}

fn obj(props: Value, required: &[&str]) -> Value {
    json!({"type": "object", "properties": props, "required": required})
}

pub fn tools() -> Vec<Tool> {
    let xy = json!({"x": {"type": "number", "description": "X in screenshot pixels"}, "y": {"type": "number", "description": "Y in screenshot pixels"}});
    let target = json!({"id": {"type": "integer", "description": "Element id from the list; use instead of x,y"}, "x": {"type": "number", "description": "X in screenshot pixels"}, "y": {"type": "number", "description": "Y in screenshot pixels"}});
    let sensitive = json!({"type": "boolean", "description": "true if this sends a message, posts, submits a form, purchases, deletes, or is otherwise hard to undo"});
    let with = |mut base: Value, extra: Value| {
        base.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
        base
    };
    vec![
        Tool {
            name: "click",
            description: "Click at a point.",
            parameters: obj(
                with(
                    target.clone(),
                    json!({"button": {"type": "string", "enum": ["left", "right", "middle"]}, "double": {"type": "boolean"}, "sensitive": sensitive}),
                ),
                &[],
            ),
        },
        Tool { name: "move", description: "Move the pointer (hover) without clicking.", parameters: obj(target.clone(), &[]) },
        Tool {
            name: "drag",
            description: "Drag from (x,y) to (to_x,to_y).",
            parameters: obj(with(xy.clone(), json!({"to_x": {"type": "number"}, "to_y": {"type": "number"}})), &["x", "y", "to_x", "to_y"]),
        },
        Tool {
            name: "type",
            description: "Type text into the focused field.",
            parameters: obj(json!({"text": {"type": "string"}, "sensitive": sensitive}), &["text"]),
        },
        Tool {
            name: "key",
            description: "Press a key or shortcut, e.g. \"return\", \"cmd+c\", \"cmd+shift+t\".",
            parameters: obj(json!({"keys": {"type": "string"}, "sensitive": sensitive}), &["keys"]),
        },
        Tool {
            name: "key_press",
            description: "Press one key, optionally several times. Use for games and lists (arrow keys in 2048, Tetris, menus). Prefer repeat over several calls.",
            parameters: obj(
                json!({"key": {"type": "string", "enum": ["up", "down", "left", "right", "enter", "escape", "space", "tab"]},
                       "repeat": {"type": "integer", "minimum": 1, "maximum": 10}}),
                &["key"],
            ),
        },
        Tool {
            name: "scroll",
            description: "Scroll, optionally at a point.",
            parameters: obj(
                with(
                    target.clone(),
                    json!({"direction": {"type": "string", "enum": ["up", "down", "left", "right"]}, "amount": {"type": "number", "description": "1-20 notches"}}),
                ),
                &["direction"],
            ),
        },
        Tool {
            name: "open_url",
            description: "Open a URL in the default browser. Use a site's search URL to search in one step.",
            parameters: obj(json!({"url": {"type": "string"}}), &["url"]),
        },
        Tool {
            name: "open_app",
            description: "Launch or switch to an app by name.",
            parameters: obj(json!({"name": {"type": "string"}}), &["name"]),
        },
        Tool {
            name: "click_and_type",
            description: "Click a field, type text, and optionally press Return, in one step.",
            parameters: obj(
                with(target, json!({"text": {"type": "string"}, "press_enter": {"type": "boolean"}, "sensitive": sensitive})),
                &["text"],
            ),
        },
        Tool {
            name: "look",
            description: "Get a screenshot next turn, when the element list is not enough: images, canvas, games, layout, or text you must read.",
            parameters: obj(json!({"full": {"type": "boolean", "description": "the whole display instead of the active window"}}), &[]),
        },
        Tool {
            name: "wait",
            description: "Wait for the screen to update.",
            parameters: obj(json!({"seconds": {"type": "number"}}), &["seconds"]),
        },
        Tool {
            name: "annotate",
            description: "Draw on the screen to guide the user without touching their mouse. The user can still click through. Prefer `shapes` with normalized 0-1 coordinates (0,0 is the screenshot's top-left). The single-shape fields use screenshot pixels: x,y is the center for circle, box and pointer, the tail for arrow, the top-left for note.",
            parameters: obj(
                with(
                    xy,
                    json!({
                        "shapes": {"type": "array", "description": "Drawing primitives, all coordinates normalized 0-1.", "items": {"type": "object", "properties": {
                            "kind": {"type": "string", "enum": ["ring", "arrow", "box", "freehand"]},
                            "x": {"type": "number", "description": "ring center x, or box left"}, "y": {"type": "number", "description": "ring center y, or box top"},
                            "radius": {"type": "number", "description": "ring radius, fraction of screen width"},
                            "w": {"type": "number"}, "h": {"type": "number"},
                            "from_x": {"type": "number"}, "from_y": {"type": "number"}, "to_x": {"type": "number"}, "to_y": {"type": "number"},
                            "points": {"type": "array", "items": {"type": "array", "items": {"type": "number"}}, "description": "freehand [[x,y], ...]"},
                            "label": {"type": "string"},
                        }, "required": ["kind"]}},
                        "seconds": {"type": "number", "description": "fade after this many seconds; 0 keeps drawings until cleared. Default 8"},
                        "shape": {"type": "string", "enum": ["circle", "box", "arrow", "note", "pointer"]},
                        "w": {"type": "number"}, "h": {"type": "number"}, "to_x": {"type": "number", "description": "arrow head x"}, "to_y": {"type": "number", "description": "arrow head y"},
                        "text": {"type": "string"}, "color": {"type": "string", "description": "hex text/stroke color"}, "background": {"type": "string", "description": "hex note background"},
                    }),
                ),
                &[],
            ),
        },
        Tool {
            name: "explain_3d",
            description: "Show an interactive 3D model in a floating card the user can rotate and zoom, to explain a spatial or conceptual topic. Units: the scene is about 4 units across, y is up.",
            parameters: obj(
                json!({
                    "title": {"type": "string"}, "caption": {"type": "string", "description": "one or two sentences"},
                    "objects": {"type": "array", "items": {"type": "object", "properties": {
                        "shape": {"type": "string", "enum": ["box", "sphere", "cylinder", "cone", "torus", "pyramid", "capsule"]},
                        "position": {"type": "array", "items": {"type": "number"}, "description": "[x, y, z]"},
                        "scale": {"type": "array", "items": {"type": "number"}, "description": "[x, y, z], default [1, 1, 1]; base size is about 1 unit"},
                        "color": {"type": "string", "description": "hex"}, "label": {"type": "string"},
                        "spin": {"type": "number", "description": "degrees per second, 0 for none"}, "spin_axis": {"type": "string", "enum": ["x", "y", "z"]},
                    }, "required": ["shape"]}},
                }),
                &["title", "objects"],
            ),
        },
        Tool { name: "clear_annotations", description: "Remove every drawing, note and pointer.", parameters: obj(json!({}), &[]) },
        Tool {
            name: "say",
            description: "Speak and show a short, natural line (1-2 sentences) to the user.",
            parameters: obj(json!({"text": {"type": "string"}}), &["text"]),
        },
        Tool {
            name: "remember",
            description: "Save a short fact about the user for future sessions, e.g. \"Prefers Brave\". Never passwords, codes, keys or card numbers.",
            parameters: obj(json!({"fact": {"type": "string"}}), &["fact"]),
        },
        Tool {
            name: "done",
            description: "Finish the task. summary is shown to the user: if they asked a question, put the full answer here; otherwise one sentence on what you did.",
            parameters: obj(json!({"summary": {"type": "string"}}), &["summary"]),
        },
    ]
}

pub fn system_prompt(custom: &str, memory: &str) -> String {
    // Static (no screen size or time) so provider prompt caching hits on every turn, and
    // short: free tiers count it against tokens per minute on every turn.
    let mut s = String::from("You are Glide. You operate the user's Mac with mouse and keyboard tools.
Each turn lists the active window's elements as [id] role \"label\" @(x,y,w,h) in screenshot pixels. Target elements by id. A screenshot comes only when the list is sparse or after you call look; call look when you need to see.
- Do tasks directly. If asked how to do something, guide with annotate and say instead. For spatial explanations, use explain_3d.
- Use the fewest turns: batch confident calls; prefer open_url, open_app, click_and_type and shortcuts.
- For games and menus, use key_press with repeat.
- Set sensitive=true before sending, posting, buying or deleting.
- say is spoken: 1-2 sentences, only to answer, to guide, or before a sensitive action.
- Use remember when asked to remember. Follow the newest instruction.
- Never enter passwords, payment details or codes.
- Call done when finished. Output only tool calls, or raw JSON like {\"name\": \"click\", \"arguments\": {\"id\": 3}}.");
    if !custom.trim().is_empty() {
        s.push_str(&format!("\n\nThe user's custom instructions:\n{custom}"));
    }
    if !memory.is_empty() {
        s.push_str(&format!("\n\nWhat you remember about the user (use it; don't repeat it back):\n{memory}"));
    }
    s
}

/// The per-turn description of the screen: app, window, image size and element map.
fn turn_context(ui: &Ui, shot: &Shot, plan: &vision::Plan) -> String {
    let mut s = String::new();
    if !ui.app.is_empty() {
        s.push_str(&format!("\nApp: {} — “{}”.", ui.app, ui.title));
    }
    s.push_str(&format!(" Screenshot {}x{} px, {}.", shot.w, shot.h, if plan.image { "attached" } else { "not attached" }));
    match &plan.map {
        Some(m) if m.is_empty() => s.push_str("\n[no accessible elements]"),
        Some(m) => {
            s.push('\n');
            s.push_str(m.trim_end());
        }
        None => {}
    }
    for n in &plan.notes {
        s.push('\n');
        s.push_str(n);
    }
    s
}

/// Keep only the newest screenshots in context to bound tokens.
pub fn trim_images(msgs: &mut [Msg], keep: usize) {
    let mut seen = 0;
    for m in msgs.iter_mut().rev() {
        if let Msg::User { image, text } = m
            && image.is_some()
        {
            seen += 1;
            if seen > keep {
                *image = None;
                text.push_str("\n[earlier screenshot omitted]");
            }
        }
    }
}

fn label(c: &ToolCall) -> String {
    let a = &c.args;
    let s = |k: &str| a[k].as_str().unwrap_or("").to_string();
    match c.name.as_str() {
        "click" => {
            if a["double"].as_bool() == Some(true) {
                "Double-clicking".into()
            } else {
                "Clicking".into()
            }
        }
        "move" => "Pointing".into(),
        "drag" => "Dragging".into(),
        "type" => {
            let t = s("text");
            let short: String = t.chars().take(28).collect();
            format!("Typing “{short}{}”", if t.chars().count() > 28 { "…" } else { "" })
        }
        "key" => format!("Pressing {}", s("keys")),
        "key_press" => format!("Pressing {}", s("key")),
        "scroll" => format!("Scrolling {}", a["direction"].as_str().unwrap_or("down")),
        "open" => format!("Opening {}", if a["app"].is_string() { s("app") } else { s("url") }),
        "open_url" => format!("Opening {}", s("url")),
        "open_app" => format!("Opening {}", s("name")),
        "click_and_type" => {
            let t = s("text");
            let short: String = t.chars().take(28).collect();
            format!("Typing “{short}{}”", if t.chars().count() > 28 { "…" } else { "" })
        }
        "wait" => "Waiting".into(),
        "look" => "Looking closer".into(),
        _ => "Working".into(),
    }
}

struct Stopped;

/// Text-only record of recent tasks, so "now search for his latest video" has context.
#[derive(Default)]
pub struct Session {
    turns: std::collections::VecDeque<(String, String)>,
    last: Option<Instant>,
}

impl Session {
    /// Last 4 tasks, text only: each earlier turn costs tokens again on every request.
    const KEEP: usize = 4;
    const IDLE: Duration = Duration::from_secs(15 * 60);

    fn messages(&mut self) -> Vec<Msg> {
        if self.last.is_some_and(|t| t.elapsed() > Self::IDLE) {
            self.clear();
        }
        self.turns
            .iter()
            .flat_map(|(task, reply)| {
                [
                    Msg::User { text: format!("Earlier task: {task}"), image: None },
                    Msg::Assistant { text: reply.clone(), calls: vec![], raw: None },
                ]
            })
            .collect()
    }

    fn push(&mut self, task: &str, summary: &str, said: &[String]) {
        let mut reply = summary.to_string();
        if !said.is_empty() {
            reply.push_str(&format!(" (You said: {})", said.join(" ")));
        }
        self.turns.push_back((task.to_string(), reply));
        while self.turns.len() > Self::KEEP {
            self.turns.pop_front();
        }
        self.last = Some(Instant::now());
    }

    pub fn clear(&mut self) {
        self.turns.clear();
        self.last = None;
    }
}

#[derive(Default)]
pub struct Shared {
    pub session: Mutex<Session>,
    pub running: AtomicBool,
    aborted: AtomicBool,
    pending: Mutex<Vec<String>>,
    holds: Mutex<HashSet<&'static str>>,
    last_user: Mutex<Option<Instant>>,
    taken_over: AtomicBool,
    resume: Mutex<Value>,
    confirm: Mutex<Option<mpsc::Sender<bool>>>,
}

pub struct Agent {
    pub shared: Arc<Shared>,
    store: Arc<Store>,
    host: Arc<dyn Host>,
}

impl Agent {
    pub fn new(store: Arc<Store>, host: Arc<dyn Host>) -> Agent {
        Agent { shared: Arc::default(), store, host }
    }

    pub fn run(&self, task: String) {
        let sh = self.shared.clone();
        if sh.running.load(SeqCst) {
            self.host.emit(json!({"type": "say", "from": "user", "text": task}));
            sh.pending.lock().unwrap_or_else(std::sync::PoisonError::into_inner).push(task);
            return;
        }
        sh.running.store(true, SeqCst);
        sh.aborted.store(false, SeqCst);
        sh.taken_over.store(false, SeqCst);
        sh.pending.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clear();
        sh.holds.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clear();
        *sh.last_user.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = None;
        let (store, host) = (self.store.clone(), self.host.clone());
        std::thread::spawn(move || {
            let mut job = Job {
                sh: sh.clone(),
                store,
                host: host.clone(),
                tokens: (0, 0),
                warned: (false, false),
                said: Default::default(),
                look: Default::default(),
            };
            host.emit(json!({"type": "say", "from": "user", "text": task}));
            let started = Instant::now();
            // A panic here must never take the app down or leave Glide stuck in "running".
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| job.run(&task)))
                .unwrap_or_else(|p| Err(Err(format!("Internal error: {}", panic_text(&p)))));
            let (summary, error) = match result {
                Ok(s) => (s, None),
                Err(Ok(Stopped)) => ("Stopped.".to_string(), None),
                Err(Err(e)) => (String::new(), Some(e)),
            };
            if let Some(e) = &error {
                providers::log(&format!("Task failed: {e}"));
            }
            let outcome = error.as_ref().map(|e| format!("Failed: {e}")).unwrap_or(summary.clone());
            sh.session.lock().unwrap_or_else(std::sync::PoisonError::into_inner).push(&task, &outcome, &job.said.borrow());
            let secs = started.elapsed().as_secs();
            job.store.add_usage(&job.store.get().provider, 0, 0, secs, 1);
            sh.running.store(false, SeqCst);
            host.emit(json!({"type": "state", "status": if error.is_some() { "error" } else { "idle" }, "label": error.clone().unwrap_or(summary.clone())}));
            host.emit(json!({"type": "end", "summary": summary, "error": error, "seconds": secs, "tokens": job.tokens.0 + job.tokens.1}));
            host.emit(json!({"type": "cursor_hide"}));
        });
    }

    pub fn stop(&self) {
        self.shared.aborted.store(true, SeqCst);
        if let Some(tx) = self.shared.confirm.lock().unwrap_or_else(std::sync::PoisonError::into_inner).take() {
            let _ = tx.send(false);
        }
    }
    pub fn respond(&self, ok: bool) {
        if let Some(tx) = self.shared.confirm.lock().unwrap_or_else(std::sync::PoisonError::into_inner).take() {
            let _ = tx.send(ok);
        }
    }
    pub fn continue_usage(&self) {
        self.shared.holds.lock().unwrap_or_else(std::sync::PoisonError::into_inner).remove("usage");
    }

    /// The user moved the mouse or typed: pause until they stop.
    pub fn user_input(&self) {
        let sh = &self.shared;
        if !sh.running.load(SeqCst) {
            return;
        }
        *sh.last_user.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = Some(Instant::now());
        if !sh.taken_over.swap(true, SeqCst) {
            self.host.emit(json!({"type": "state", "status": "paused", "label": "You’re in control. Glide resumes when you stop."}));
        }
    }
}

pub fn panic_text(p: &(dyn std::any::Any + Send)) -> String {
    p.downcast_ref::<&str>()
        .map(|s| s.to_string())
        .or_else(|| p.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "unknown panic".into())
}

type Flow<T> = Result<T, Result<Stopped, String>>;

struct Job {
    sh: Arc<Shared>,
    store: Arc<Store>,
    host: Arc<dyn Host>,
    tokens: (u64, u64),
    warned: (bool, bool),
    said: std::cell::RefCell<Vec<String>>,
    /// Set by the look tool: Some(full) means attach a screenshot next turn.
    look: std::cell::Cell<Option<bool>>,
}

impl Job {
    fn state(&self, status: &str, label: &str) {
        let v = json!({"type": "state", "status": status, "label": label});
        if !["paused"].contains(&status) {
            *self.sh.resume.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = v.clone();
        }
        self.host.emit(v);
    }

    fn say(&self, text: &str) {
        if text.trim().is_empty() {
            return;
        }
        self.said.borrow_mut().push(text.to_string());
        self.host.emit(json!({"type": "say", "from": "glide", "text": text}));
    }

    fn gate(&self) -> Flow<()> {
        loop {
            if self.sh.aborted.load(SeqCst) {
                return Err(Ok(Stopped));
            }
            let idle = self
                .sh
                .last_user
                .lock()
                .unwrap_or_else(std::sync::PoisonError::into_inner)
                .is_none_or(|t| t.elapsed() >= Duration::from_millis(1500));
            if idle && self.sh.taken_over.swap(false, SeqCst) {
                self.host.emit(self.sh.resume.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clone());
            }
            if idle && self.sh.holds.lock().unwrap_or_else(std::sync::PoisonError::into_inner).is_empty() {
                return Ok(());
            }
            sleep(Duration::from_millis(60));
        }
    }

    fn confirm(&self, label: &str) -> Flow<bool> {
        let (tx, rx) = mpsc::channel();
        *self.sh.confirm.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = Some(tx);
        self.state("confirm", label);
        let ok = rx.recv().unwrap_or(false);
        if self.sh.aborted.load(SeqCst) {
            return Err(Ok(Stopped));
        }
        Ok(ok)
    }

    fn track(&mut self, input: u64, output: u64, provider: &str) {
        self.tokens.0 += input;
        self.tokens.1 += output;
        self.store.add_usage(provider, input, output, 0, 0);
        let limit = self.store.get().session_token_limit;
        let total = self.tokens.0 + self.tokens.1;
        self.host.emit(json!({"type": "usage", "tokens": total, "limit": limit}));
        if limit == 0 {
            return;
        }
        if total * 2 >= limit && !self.warned.0 {
            self.warned.0 = true;
            self.sh.holds.lock().unwrap_or_else(std::sync::PoisonError::into_inner).insert("usage");
            self.state("usage", &format!("Half of this task’s {limit}-token limit is used. Continue?"));
        } else if total >= limit && !self.warned.1 {
            self.warned.1 = true;
            self.host.emit(json!({"type": "say", "from": "glide", "text": "Token limit reached. Still running. Select Stop to end."}));
        }
    }

    fn provider(&self) -> Result<Provider, String> {
        let s = self.store.get();
        let info = providers::info(&s.provider).ok_or("Choose an AI provider in Settings.")?;
        let o = s.providers.get(&s.provider).cloned().unwrap_or_default();
        let key = self.store.credential(info.id)?;
        if info.needs_key && key.is_empty() {
            return Err(format!("Connect {} in Settings → AI.", info.name));
        }
        Ok(Provider::build(info, &o, key))
    }

    /// NVIDIA NIM stands in when Gemini fails or is slow, if an NVIDIA key is saved or NVIDIA_API_KEY is set.
    fn fallback(&self, p: &Provider) -> Option<Provider> {
        if p.id != "gemini" {
            return None;
        }
        let key = Some(self.store.key("nvidia"))
            .filter(|k| !k.is_empty())
            .or_else(|| std::env::var("NVIDIA_API_KEY").ok().filter(|k| !k.is_empty()))?;
        let info = providers::info("nvidia")?;
        let o = self.store.get().providers.get("nvidia").cloned().unwrap_or_default();
        Some(Provider::build(info, &o, key))
    }

    fn run(&mut self, task: &str) -> Flow<String> {
        let s = self.store.get();
        if let Some(cmd) = fastpath::parse(task)
            && let Some(done) = self.fast(cmd, &s)?
        {
            return Ok(done);
        }
        let mut provider = self.provider().map_err(Err)?;
        let mut fallback = self.fallback(&provider);
        if fallback.is_some() {
            provider.fail_fast = true;
        }
        let mut control = Control::new(control::speed(&s.action_speed, s.mouse_speed)).map_err(Err)?;
        let tools = tools();
        // Earlier tasks this session, as text only (no screenshots), so follow-ups have context.
        let mut msgs: Vec<Msg> = self.sh.session.lock().unwrap_or_else(std::sync::PoisonError::into_inner).messages();
        let mut system = String::new();
        let mut nudged = false;
        let mut frames = vision::Gate::default();
        let turns = s.max_steps.clamp(1, 300);
        for step in 0..turns {
            if step > 0 {
                // Let animations (game tiles, page loads) settle before the next screenshot.
                std::thread::sleep(Duration::from_millis(250));
            }
            self.gate()?;
            self.state("looking", "Looking at your screen");
            let t0 = Instant::now();
            let look = self.look.take();
            let shot = self.host.capture(look == Some(true)).map_err(Err)?;
            let capture_ms = t0.elapsed().as_millis();
            if system.is_empty() {
                system = system_prompt(&s.custom_instructions, &self.store.memory_prompt());
            }
            let ui = shot.ui.clone().unwrap_or_default();
            let map = ui.render((shot.x, shot.y), (shot.w / shot.width, shot.h / shot.height));
            let plan = frames.plan(map, shot.hash.as_deref().and_then(vision::parse_hash), look.is_some() || ui.sparse());
            let mut text = if step == 0 { format!("Task: {task}") } else { "The screen now:".into() };
            for p in self.sh.pending.lock().unwrap_or_else(std::sync::PoisonError::into_inner).drain(..) {
                text.push_str(&format!("\nNew instruction from the user (takes priority): {p}"));
            }
            text.push_str(&turn_context(&ui, &shot, &plan));
            let image = plan.image.then(|| shot.data.clone());
            let payload = text.len() + image.as_ref().map_or(0, String::len);
            msgs.push(Msg::User { text, image });
            trim_images(&mut msgs, 1);

            self.gate()?;
            self.state("thinking", "Thinking");
            if provider.id == crate::chatgpt::ID {
                provider.key = self.store.credential(&provider.id).map_err(Err)?; // tokens last an hour; tasks can run longer
            }
            let t1 = Instant::now();
            let chat = |p: &Provider| providers::chat(p, &system, &msgs, &tools, 2048);
            let mut reply = chat(&provider);
            // Never on 429: the user sees the rate limit instead of a silent retry elsewhere.
            if reply.is_err()
                && providers::last_status() != 429
                && let Some(fb) = fallback.take()
            {
                providers::log(&format!(
                    "[Turn {}] {} failed (HTTP {}, {}ms); failing over to {} ({})",
                    step + 1,
                    provider.id,
                    providers::last_status(),
                    t1.elapsed().as_millis(),
                    fb.id,
                    fb.model
                ));
                reply = fail_over(&mut provider, fb, chat);
            }
            let api_ms = t1.elapsed().as_millis();
            let status = providers::last_status();
            let reply = reply.map_err(|e| {
                providers::log(&format!(
                    "[Turn {}] Capture: {capture_ms}ms | Payload: {}KB ({}) | API: {api_ms}ms (HTTP {status}) | Action: error",
                    step + 1,
                    payload / 1024,
                    if plan.image { "image+ax" } else { "ax" }
                ));
                Err(e)
            })?;
            providers::log(&format!(
                "[Turn {}] Capture: {capture_ms}ms | Payload: {}KB ({}) | API: {api_ms}ms (HTTP {status}, finish {}) | Action: {}",
                step + 1,
                payload / 1024,
                if plan.image { "image+ax" } else { "ax" },
                reply.finish,
                if reply.calls.is_empty() {
                    "none".to_string()
                } else {
                    reply.calls.iter().map(|c| c.name.as_str()).collect::<Vec<_>>().join(", ")
                }
            ));
            if self.sh.aborted.load(SeqCst) {
                return Err(Ok(Stopped));
            }
            self.track(reply.input, reply.output, &provider.id);
            msgs.push(Msg::Assistant { text: reply.text.clone(), calls: reply.calls.clone(), raw: reply.raw.clone() });
            if reply.calls.is_empty() && reply.text.is_empty() {
                // An empty reply is not "done": say why instead of pretending the task finished.
                if reply.finish == "length" {
                    return Err(Err("The model’s reply was cut off before it finished. Try again, or pick a larger model.".into()));
                }
                if !nudged {
                    nudged = true;
                    msgs.pop();
                    msgs.push(Msg::User {
                        text: "Your last reply was empty. Reply with tool calls: act, or use say to answer, then done.".into(),
                        image: None,
                    });
                    continue;
                }
                return Err(Err("The model returned an empty reply twice. Try again, or pick another model in Settings → AI.".into()));
            }
            if reply.calls.is_empty() {
                return Ok(reply.text);
            }
            if !reply.text.is_empty() {
                self.host.emit(json!({"type": "say", "from": "glide", "text": reply.text}));
            }

            let mut results = vec![];
            let mut summary = None;
            for call in &reply.calls {
                if summary.is_some() {
                    results.push((call.id.clone(), "skipped: task already done".into()));
                    continue;
                }
                self.gate()?;
                // Any action may carry a spoken line or a fact to keep.
                if call.name != "say"
                    && let Some(t) = call.args["say"].as_str()
                {
                    self.say(t);
                }
                if call.name != "remember"
                    && let Some(f) = call.args["remember"].as_str()
                {
                    let _ = self.store.remember(f);
                }
                let out = match self.execute(call, &shot, &mut control) {
                    Ok(Some(done)) => {
                        summary = Some(done);
                        "ok".into()
                    }
                    Ok(None) => "ok".into(),
                    Err(Ok(Stopped)) => return Err(Ok(Stopped)),
                    Err(Err(e)) if e.starts_with("declined") => e,
                    Err(Err(e)) => format!("error: {e}"),
                };
                results.push((call.id.clone(), out));
            }
            msgs.push(Msg::Tool { results });
            if let Some(s) = summary {
                return Ok(s);
            }
        }
        Ok(format!("Stopped after {turns} turns, the limit set in Settings → General."))
    }

    /// Runs a one-step command without the model. `Ok(None)` hands the task to the model.
    fn fast(&self, cmd: fastpath::Command, s: &Settings) -> Flow<Option<String>> {
        use fastpath::Command::*;
        self.gate()?;
        let control = || Control::new(control::speed(&s.action_speed, s.mouse_speed));
        let result = match &cmd {
            OpenApp(app) => {
                self.state("acting", &format!("Opening {app}"));
                control::open(Some(app), None).map(|_| format!("Opened {app}."))
            }
            OpenUrl(url) => {
                self.state("acting", &format!("Opening {url}"));
                control::open(None, Some(url)).map(|_| format!("Opened {url}."))
            }
            Screenshot => {
                self.state("acting", "Taking a screenshot");
                control::screenshot().map(|p| format!("Saved “{}” to your Desktop.", p.rsplit('/').next().unwrap_or("Screenshot")))
            }
            Media(key, done) => control().and_then(|mut c| c.tap(*key)).map(|_| done.to_string()),
            Keys(combo) => {
                if let Some(why) = risk::check("key", "", combo, None)
                    && !self.confirm(&format!("Pressing {combo}. {why}. Allow this?"))?
                {
                    return Ok(Some("Cancelled.".into()));
                }
                self.state("acting", &format!("Pressing {combo}"));
                control().and_then(|mut c| c.keys(combo)).map(|_| format!("Pressed {combo}."))
            }
        };
        match result {
            Ok(done) => {
                providers::log(&format!("[Fast path] {cmd:?}: no model call"));
                Ok(Some(done))
            }
            Err(e) => {
                providers::log(&format!("[Fast path] {cmd:?} failed ({e}); asking the model"));
                Ok(None)
            }
        }
    }

    /// Returns Some(summary) when the model calls done.
    fn execute(&self, c: &ToolCall, shot: &Shot, ctl: &mut Control) -> Flow<Option<String>> {
        let a = &c.args;
        let num = |k: &str| a[k].as_f64();
        let element = a["id"].as_u64().map(|id| shot.ui.as_ref().and_then(|u| u.get(id)).ok_or(format!("no element [{id}]; use x,y")));
        let xy = |kx: &str, ky: &str| -> Flow<((f64, f64), (f64, f64))> {
            if kx == "x"
                && let Some(el) = &element
            {
                let g = el.as_ref().map_err(|e| Err(e.clone()))?.center();
                return Ok((g, shot.local(g)));
            }
            let (x, y) = (num(kx).ok_or(Err(format!("{} needs {kx}", c.name)))?, num(ky).ok_or(Err(format!("{} needs {ky}", c.name)))?);
            // Both in 0..=1 means normalized coordinates; real pixel targets are never that close to the corner.
            Ok(if x <= 1.0 && y <= 1.0 { shot.map(x * shot.w, y * shot.h) } else { shot.map(x, y) })
        };
        let e = |r: Result<(), String>| r.map_err(Err);
        if !matches!(c.name.as_str(), "say" | "done" | "annotate" | "clear_annotations" | "explain_3d" | "remember") {
            self.state("acting", &label(c));
        }

        // The fixed risk gate asks even when the model did not mark the action sensitive.
        let pointed = element.is_some() || num("x").is_some();
        let target = match c.name.as_str() {
            "click" | "click_and_type" if pointed => match &element {
                Some(el) => el.as_ref().ok().map(|e| e.label.clone()),
                None => xy("x", "y").ok().and_then(|(g, _)| shot.ui.as_ref()?.at(g.0, g.1).map(|e| e.label.clone())),
            },
            _ => None,
        };
        let text = if matches!(c.name.as_str(), "type" | "click_and_type") { a["text"].as_str().unwrap_or("") } else { "" };
        let hard = risk::check(&c.name, text, a["keys"].as_str().unwrap_or(""), target.as_deref());
        if hard.is_some() || (a["sensitive"].as_bool() == Some(true) && self.store.get().confirm_sensitive) {
            let at = pointed;
            if at {
                let (_, l) = xy("x", "y")?;
                self.host.emit(json!({"type": "annotate", "shape": "circle", "x": l.0, "y": l.1, "w": 0, "h": 0, "color": "#FF9F0A", "text": "Review"}));
            }
            let why = hard.map(|w| format!(" {w}.")).unwrap_or_default();
            let ok = self.confirm(&format!("{}.{why} Allow this?", label(c)))?;
            if at {
                self.host.emit(json!({"type": "clear"}));
            }
            if !ok {
                return Err(Err("declined: the user declined this action. Do not retry it; ask or choose another way.".into()));
            }
            self.state("acting", &label(c));
        }

        let glide_to = |g: (f64, f64), l: (f64, f64), ctl: &Control| {
            self.host.emit(json!({"type": "cursor", "x": l.0, "y": l.1, "ms": ctl.travel_ms(g.0, g.1)}))
        };
        match c.name.as_str() {
            "click" => {
                let (g, l) = xy("x", "y")?;
                glide_to(g, l, ctl);
                e(ctl.click(g.0, g.1, a["button"].as_str().unwrap_or("left"), a["double"].as_bool() == Some(true)))?;
                self.host.emit(json!({"type": "ripple", "x": l.0, "y": l.1}));
            }
            "move" => {
                let (g, l) = xy("x", "y")?;
                glide_to(g, l, ctl);
                e(ctl.glide(g.0, g.1))?;
            }
            "drag" => {
                let (g1, l1) = xy("x", "y")?;
                let (g2, l2) = xy("to_x", "to_y")?;
                glide_to(g1, l1, ctl);
                e(ctl.glide(g1.0, g1.1))?;
                glide_to(g2, l2, ctl);
                e(ctl.drag(g1, g2))?;
            }
            "type" => e(ctl.type_text(a["text"].as_str().unwrap_or("")))?,
            "key" => e(ctl.keys(a["keys"].as_str().unwrap_or("")))?,
            "key_press" => {
                let name = a["key"].as_str().unwrap_or("");
                let code = control::virtual_key(name).ok_or_else(|| Err(format!("unknown key \"{name}\" for key_press")))?;
                let n = a["repeat"].as_u64().unwrap_or(1).clamp(1, 10);
                for i in 0..n {
                    if i > 0 {
                        self.gate()?; // Esc twice or a takeover stops a run of presses at once.
                        std::thread::sleep(Duration::from_millis(60));
                    }
                    e(ctl.key_press(code))?;
                }
            }
            "scroll" => {
                let at = if num("x").is_some() {
                    let (g, l) = xy("x", "y")?;
                    glide_to(g, l, ctl);
                    Some(g)
                } else {
                    None
                };
                e(ctl.scroll(at, a["direction"].as_str().unwrap_or("down"), num("amount").unwrap_or(5.0)))?;
            }
            "open" => {
                e(control::open(a["app"].as_str(), a["url"].as_str()))?;
                sleep(Duration::from_millis(600));
            }
            "open_url" => {
                e(control::open(None, a["url"].as_str()))?;
                sleep(Duration::from_millis(600));
            }
            "open_app" => {
                e(control::open(a["name"].as_str(), None))?;
                sleep(Duration::from_millis(600));
            }
            "click_and_type" => {
                let (g, l) = xy("x", "y")?;
                glide_to(g, l, ctl);
                e(ctl.click(g.0, g.1, "left", false))?;
                self.host.emit(json!({"type": "ripple", "x": l.0, "y": l.1}));
                sleep(Duration::from_millis(120)); // let the field take focus
                e(ctl.type_text(a["text"].as_str().unwrap_or("")))?;
                if a["press_enter"].as_bool() == Some(true) {
                    e(ctl.keys("return"))?;
                }
            }
            "look" => {
                self.look.set(Some(a["full"].as_bool() == Some(true)));
                return Ok(None);
            }
            "wait" => {
                sleep(Duration::from_secs_f64(num("seconds").unwrap_or(1.0).clamp(0.2, 10.0)));
                return Ok(None);
            }
            "annotate" if a["shapes"].is_array() => {
                for ev in shape_events(a, shot) {
                    self.host.emit(ev);
                }
                return Ok(None);
            }
            "explain_3d" => {
                let mut ev = a.clone();
                ev["type"] = json!("explain_3d");
                self.host.emit(ev);
                return Ok(None);
            }
            "annotate" => {
                let (_, l) = xy("x", "y")?;
                let (sx, sy) = shot.scale();
                let mut ev = a.clone();
                ev["type"] = json!("annotate");
                ev["x"] = json!(l.0);
                ev["y"] = json!(l.1);
                ev["w"] = json!(num("w").unwrap_or(0.0) * sx);
                ev["h"] = json!(num("h").unwrap_or(0.0) * sy);
                if num("to_x").is_some() {
                    let (_, t) = xy("to_x", "to_y")?;
                    ev["to_x"] = json!(t.0);
                    ev["to_y"] = json!(t.1);
                }
                self.host.emit(ev);
                return Ok(None);
            }
            "clear_annotations" => {
                self.host.emit(json!({"type": "clear"}));
                return Ok(None);
            }
            "say" => {
                self.say(a["text"].as_str().unwrap_or(""));
                return Ok(None);
            }
            "remember" => {
                self.store.remember(a["fact"].as_str().unwrap_or("")).map_err(Err)?;
                return Ok(None);
            }
            "done" => return Ok(Some(a["summary"].as_str().filter(|s| !s.trim().is_empty()).unwrap_or("Done.").to_string())),
            other => return Err(Err(format!("unknown tool {other}"))),
        }
        ctl.pause();
        Ok(None)
    }
}

/// Switch to the stand-in. If it fails too, go back to the first provider, without its 4 s limit.
fn fail_over(provider: &mut Provider, fb: Provider, chat: impl Fn(&Provider) -> Result<Reply, String>) -> Result<Reply, String> {
    let first = std::mem::replace(provider, fb);
    chat(provider).or_else(|e| {
        providers::log(&format!("{} failed too ({e}); back to {}", provider.id, first.id));
        *provider = Provider { fail_fast: false, ..first };
        chat(provider)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn failed_stand_in_returns_to_first_provider() {
        let build = |id| Provider::build(providers::info(id).unwrap(), &Default::default(), String::new());
        for stand_in_works in [true, false] {
            let mut p = Provider { fail_fast: true, ..build("gemini") };
            let reply = fail_over(&mut p, build("nvidia"), |p| {
                if p.id == "nvidia" && !stand_in_works { Err("410".into()) } else { Ok(Reply::default()) }
            });
            assert!(reply.is_ok() && !p.fail_fast);
            assert_eq!(p.id, if stand_in_works { "nvidia" } else { "gemini" });
        }
    }
    #[test]
    fn shapes_become_overlay_points() {
        let s = Shot { w: 1280.0, h: 800.0, width: 1000.0, height: 500.0, ..Default::default() };
        let a = json!({"shapes": [
            {"kind": "box", "x": 0.1, "y": 0.2, "w": 0.2, "h": 0.2, "label": "Menu"},
            {"kind": "ring", "x": 0.5, "y": 0.5, "radius": 0.05},
            {"kind": "freehand", "points": [[0, 0], [1, 1]]},
            {"kind": "nope"},
        ], "seconds": 3});
        let ev = shape_events(&a, &s);
        assert_eq!(ev.len(), 3);
        let f = |v: &Value| v.as_f64().unwrap().round();
        assert_eq!((f(&ev[0]["x"]), f(&ev[0]["y"]), f(&ev[0]["w"]), ev[0]["text"].as_str()), (200.0, 150.0, 200.0, Some("Menu")));
        assert_eq!((ev[1]["shape"].as_str(), ev[1]["w"].as_f64()), (Some("circle"), Some(100.0)));
        assert_eq!(ev[2]["points"], json!([[0.0, 0.0], [1000.0, 500.0]]));
        assert_eq!(ev[0]["seconds"], 3.0);
    }
    #[test]
    fn map_scales_and_clamps() {
        let s = Shot { w: 1366.0, h: 854.0, x: 100.0, width: 1512.0, height: 945.0, ..Default::default() };
        let (g, l) = s.map(683.0, 427.0);
        assert!((g.0 - 856.0).abs() < 0.01 && (l.1 - 472.5).abs() < 0.01);
        assert_eq!(s.map(99999.0, -5.0).1, (1511.0, 0.0));
    }
    #[test]
    fn session_keeps_last_four_as_text() {
        let mut s = Session::default();
        for i in 0..10 {
            s.push(&format!("task {i}"), "ok", &["hi".into()]);
        }
        let m = s.messages();
        assert_eq!(m.len(), 8);
        assert!(matches!(&m[0], Msg::User { text, image: None } if text == "Earlier task: task 6"));
        assert!(matches!(&m[1], Msg::Assistant { text, .. } if text == "ok (You said: hi)"));
        s.last = Some(Instant::now() - Session::IDLE - Duration::from_secs(1));
        assert!(s.messages().is_empty());
    }
    #[test]
    fn system_prompt_is_short() {
        // ~4 characters per token: 1000 characters stays under 250 tokens.
        let n = system_prompt("", "").len();
        assert!(n < 1100, "system prompt is {n} characters");
    }
    #[test]
    fn trims_old_screenshots() {
        let mut m: Vec<Msg> = (0..3).map(|_| Msg::User { text: "t".into(), image: Some("A".into()) }).collect();
        trim_images(&mut m, 2);
        assert!(matches!(&m[0], Msg::User { image: None, .. }));
        assert!(matches!(&m[2], Msg::User { image: Some(_), .. }));
    }
}
