//! Glide core: agent loop, AI providers, input control, settings and keys.
//! C ABI for the Swift shell: JSON in, JSON out.

mod agent;
mod ax;
mod chatgpt;
mod control;
mod fastpath;
mod providers;
mod risk;
mod store;
mod vision;

use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::sync::{Arc, OnceLock};

/// Shell callbacks. `capture` returns a malloc'd JSON string that Rust frees.
pub type EventFn = extern "C" fn(json: *const c_char, ctx: *mut c_void);
pub type CaptureFn = extern "C" fn(ctx: *mut c_void, full: c_int) -> *mut c_char;

unsafe extern "C" {
    fn free(p: *mut c_void);
}

struct FfiHost {
    event: EventFn,
    capture: CaptureFn,
    ctx: usize,
}

impl agent::Host for FfiHost {
    fn emit(&self, event: Value) {
        if let Ok(s) = CString::new(event.to_string()) {
            (self.event)(s.as_ptr(), self.ctx as *mut c_void);
        }
    }
    fn capture(&self, full: bool) -> Result<agent::Shot, String> {
        let p = (self.capture)(self.ctx as *mut c_void, c_int::from(full));
        if p.is_null() {
            return Err("Glide can’t see your screen. Allow Screen Recording in Settings → Permissions.".into());
        }
        let s = unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned();
        unsafe { free(p as *mut c_void) };
        let v: Value = serde_json::from_str(&s).map_err(|e| e.to_string())?;
        if let Some(e) = v["error"].as_str() {
            return Err(e.to_string());
        }
        serde_json::from_value(v).map_err(|e| e.to_string())
    }
}

struct Core {
    store: Arc<store::Store>,
    agent: agent::Agent,
}
static CORE: OnceLock<Core> = OnceLock::new();

/// # Safety
/// `data_dir` must be a valid NUL-terminated string; `ctx` must stay valid for the process lifetime.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn glide_init(data_dir: *const c_char, event: EventFn, capture: CaptureFn, ctx: *mut c_void) {
    let dir = unsafe { CStr::from_ptr(data_dir) }.to_string_lossy().into_owned();
    let store = Arc::new(store::Store::open(&dir));
    let host = Arc::new(FfiHost { event, capture, ctx: ctx as usize });
    let _ = CORE.set(Core { agent: agent::Agent::new(store.clone(), host), store });
}

/// Run a command. Some commands block on the network: call off the main thread.
/// # Safety
/// `request` must be a valid NUL-terminated string. Free the result with `glide_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn glide_call(request: *const c_char) -> *mut c_char {
    let req = unsafe { CStr::from_ptr(request) }.to_string_lossy();
    let out = match (CORE.get(), serde_json::from_str::<Value>(&req)) {
        // A panic must not unwind into Swift (that aborts the app): report it as an error instead.
        (Some(core), Ok(v)) => std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| dispatch(core, &v)))
            .unwrap_or_else(|p| Err(format!("Internal error: {}", agent::panic_text(&p))))
            .unwrap_or_else(|e| json!({"error": e})),
        (None, _) => json!({"error": "core not initialized"}),
        (_, Err(e)) => json!({"error": e.to_string()}),
    };
    CString::new(out.to_string()).unwrap_or_default().into_raw()
}

/// # Safety
/// `s` must be null or a pointer returned by `glide_call`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn glide_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

fn provider_for(core: &Core, id: &str) -> Result<providers::Provider, String> {
    let info = providers::info(id).ok_or("unknown provider")?;
    let o = core.store.get().providers.get(id).cloned().unwrap_or_default();
    Ok(providers::Provider::build(info, &o, core.store.credential(id)?))
}

fn dispatch(core: &Core, v: &Value) -> Result<Value, String> {
    let s = |k: &str| v[k].as_str().unwrap_or("").to_string();
    Ok(match v["cmd"].as_str().unwrap_or("") {
        "settings" => {
            json!({"settings": core.store.get(), "keys": core.store.key_hints(), "catalog": providers::CATALOG, "thinking": providers::THINKING})
        }
        "set_settings" => json!(core.store.patch(&v["patch"])?),
        "set_key" => {
            core.store.set_key(&s("provider"), &s("key"))?;
            json!(core.store.key_hints())
        }
        "chatgpt_sign_out" => json!({"revoked": chatgpt::sign_out(&core.store)?, "keys": core.store.key_hints()}),
        "test" => {
            let mut p = provider_for(core, &s("provider"))?;
            // A key being tried isn't saved yet, so a typo can't replace one that works.
            if let Some(k) = v["key"].as_str() {
                p.key = k.trim().into();
            }
            json!(providers::test(&p)?)
        }
        "models" => json!(providers::list_models(&provider_for(core, &s("provider"))?)?),
        "run" => {
            core.agent.run(s("text"));
            json!(true)
        }
        "stop" => {
            core.agent.stop();
            json!(true)
        }
        "confirm" => {
            core.agent.respond(v["ok"].as_bool() == Some(true));
            json!(true)
        }
        "continue" => {
            core.agent.continue_usage();
            json!(true)
        }
        "user_input" => {
            core.agent.user_input();
            json!(true)
        }
        "memory" => json!(core.store.memory()),
        "set_memory" => {
            core.store.set_memory(serde_json::from_value(v["facts"].clone()).unwrap_or_default());
            json!(core.store.memory())
        }
        "clear_session" => {
            core.agent.shared.session.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clear();
            json!(true)
        }
        "running" => json!(core.agent.shared.running.load(std::sync::atomic::Ordering::SeqCst)),
        other => return Err(format!("unknown command {other}")),
    })
}
