//! Settings in <data dir>/settings.json. API keys in the macOS Keychain.

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Mutex;

const SERVICE: &str = "app.glide.keys";

#[derive(Serialize, Deserialize, Clone, Default, Debug)]
#[serde(default)]
pub struct Override {
    pub model: Option<String>,
    pub base_url: Option<String>,
    pub format: Option<String>,
    pub thinking: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Default, Debug)]
#[serde(default)]
pub struct Usage {
    pub input: u64,
    pub output: u64,
    pub sessions: u64,
    pub seconds: u64,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(default)]
pub struct Shortcut {
    pub key_code: u32,
    pub modifiers: u32,
    pub display: String,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(default)]
pub struct Settings {
    pub onboarded: bool,
    pub shortcut: Shortcut,
    pub provider: String,
    pub providers: HashMap<String, Override>,
    pub custom_instructions: String,
    pub action_speed: String, // deliberate | balanced | fast
    pub mouse_speed: f64,
    pub confirm_sensitive: bool,
    pub max_steps: u32,
    pub session_token_limit: u64,
    pub panel_position: String, // left | center | right
    pub voice_locale: String,
    /// Speak Glide's `say` messages aloud.
    pub speak: bool,
    /// AVSpeechSynthesisVoice identifier; empty = best voice for the language.
    pub voice: String,
    pub usage: HashMap<String, Usage>,
    /// Sign in with ChatGPT: this Mac's random host ID and the client ID OpenAI issued. Neither is a secret.
    pub agent_host_id: String,
    pub chatgpt_client_id: String,
}

impl Default for Shortcut {
    // Control + Space (Carbon kVK_Space = 49, controlKey = 0x1000)
    fn default() -> Self {
        Shortcut { key_code: 49, modifiers: 0x1000, display: "⌃Space".into() }
    }
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            onboarded: false,
            shortcut: Shortcut::default(),
            provider: "openrouter".into(),
            providers: HashMap::new(),
            custom_instructions: String::new(),
            action_speed: "balanced".into(),
            mouse_speed: 1.0,
            confirm_sensitive: true,
            max_steps: 25,
            session_token_limit: 0,
            panel_position: "center".into(),
            voice_locale: String::new(),
            speak: true,
            voice: String::new(),
            usage: HashMap::new(),
            agent_host_id: String::new(),
            chatgpt_client_id: String::new(),
        }
    }
}

pub struct Store {
    path: PathBuf,
    settings: Mutex<Settings>,
    keys: Mutex<HashMap<String, String>>,
    memory_path: PathBuf,
    memory: Mutex<Vec<String>>,
}

/// Facts Glide keeps between sessions, in <data dir>/memory.json.
#[derive(Serialize, Deserialize, Default)]
struct MemoryFile {
    facts: Vec<String>,
}

const MAX_FACTS: usize = 60;
/// About 300 tokens of facts go into each prompt.
const MEMORY_PROMPT_CHARS: usize = 1200;

impl Store {
    pub fn open(dir: &str) -> Store {
        let dir = PathBuf::from(dir);
        let _ = std::fs::create_dir_all(&dir);
        let path = dir.join("settings.json");
        let settings = std::fs::read_to_string(&path).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
        let memory_path = dir.join("memory.json");
        let memory = std::fs::read_to_string(&memory_path)
            .ok()
            .and_then(|s| serde_json::from_str::<MemoryFile>(&s).ok())
            .map(|m| m.facts)
            .unwrap_or_default();
        Store { path, settings: Mutex::new(settings), keys: Mutex::new(HashMap::new()), memory_path, memory: Mutex::new(memory) }
    }

    pub fn get(&self) -> Settings {
        self.settings.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clone()
    }

    /// Shallow-merge a JSON patch into the settings and save.
    pub fn patch(&self, patch: &serde_json::Value) -> Result<Settings, String> {
        let mut s = self.settings.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        let mut v = serde_json::to_value(&*s).unwrap();
        if let (Some(dst), Some(src)) = (v.as_object_mut(), patch.as_object()) {
            for (k, val) in src {
                dst.insert(k.clone(), val.clone());
            }
        }
        *s = serde_json::from_value(v).map_err(|e| format!("bad settings: {e}"))?;
        self.save(&s);
        Ok(s.clone())
    }

    pub fn add_usage(&self, provider: &str, input: u64, output: u64, seconds: u64, session: u64) {
        let mut s = self.settings.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        let u = s.usage.entry(provider.to_string()).or_default();
        u.input += input;
        u.output += output;
        u.seconds += seconds;
        u.sessions += session;
        self.save(&s);
    }

    pub fn memory(&self) -> Vec<String> {
        self.memory.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clone()
    }

    pub fn set_memory(&self, facts: Vec<String>) {
        let mut m = self.memory.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
        *m = facts.into_iter().map(|f| f.trim().to_string()).filter(|f| !f.is_empty()).collect();
        let n = m.len();
        if n > MAX_FACTS {
            m.drain(..n - MAX_FACTS);
        }
        let tmp = self.memory_path.with_extension("json.tmp");
        if std::fs::write(&tmp, serde_json::to_vec_pretty(&MemoryFile { facts: m.clone() }).unwrap()).is_ok() {
            let _ = std::fs::rename(&tmp, &self.memory_path);
        }
    }

    /// Save a fact, newest last. Refuses things that look like secrets.
    pub fn remember(&self, fact: &str) -> Result<(), String> {
        let f = fact.trim();
        if f.is_empty() {
            return Err("nothing to remember".into());
        }
        let lower = f.to_lowercase();
        let digits = f.chars().filter(char::is_ascii_digit).count();
        if ["password", "passcode", "api key", "secret", "one-time code", "cvv", "pin "].iter().any(|w| lower.contains(w)) || digits >= 12 {
            return Err("not saved: Glide never stores passwords, codes, keys or card numbers".into());
        }
        let mut facts = self.memory();
        facts.retain(|x| !x.eq_ignore_ascii_case(f));
        facts.push(f.to_string());
        self.set_memory(facts);
        Ok(())
    }

    /// Newest facts that fit the prompt budget, oldest first.
    pub fn memory_prompt(&self) -> String {
        let mut used = 0;
        let mut keep: Vec<String> = self
            .memory()
            .into_iter()
            .rev()
            .take_while(|f| {
                used += f.len() + 3;
                used <= MEMORY_PROMPT_CHARS
            })
            .collect();
        keep.reverse();
        keep.iter().map(|f| format!("- {f}")).collect::<Vec<_>>().join("\n")
    }

    fn save(&self, s: &Settings) {
        let tmp = self.path.with_extension("json.tmp");
        if std::fs::write(&tmp, serde_json::to_vec_pretty(s).unwrap()).is_ok() {
            let _ = std::fs::rename(&tmp, &self.path);
        }
    }

    pub fn key(&self, provider: &str) -> String {
        if let Some(k) = self.keys.lock().unwrap_or_else(std::sync::PoisonError::into_inner).get(provider) {
            return k.clone();
        }
        let k = security_framework::passwords::get_generic_password(SERVICE, provider)
            .ok()
            .and_then(|b| String::from_utf8(b).ok())
            .unwrap_or_default();
        self.keys.lock().unwrap_or_else(std::sync::PoisonError::into_inner).insert(provider.to_string(), k.clone());
        k
    }

    /// What goes in the request: the saved key, or a fresh ChatGPT access token. May use the network.
    pub fn credential(&self, provider: &str) -> Result<String, String> {
        if provider == crate::chatgpt::ID { crate::chatgpt::token(self) } else { Ok(self.key(provider)) }
    }

    pub fn set_key(&self, provider: &str, key: &str) -> Result<(), String> {
        let key = key.trim();
        let r = if key.is_empty() {
            match security_framework::passwords::delete_generic_password(SERVICE, provider) {
                Ok(()) => Ok(()),
                Err(e) if e.code() == -25300 => Ok(()),
                Err(e) => Err(e),
            }
        } else {
            security_framework::passwords::set_generic_password(SERVICE, provider, key.as_bytes())
        };
        r.map_err(|e| e.to_string())?;
        self.keys.lock().unwrap_or_else(std::sync::PoisonError::into_inner).insert(provider.to_string(), key.to_string());
        Ok(())
    }

    /// Masked hints for the UI. The UI never sees a full key.
    pub fn key_hints(&self) -> HashMap<String, String> {
        crate::providers::CATALOG
            .iter()
            .filter_map(|p| {
                let k = self.key(p.id);
                let hint = if p.id == crate::chatgpt::ID {
                    crate::chatgpt::account(&k)
                } else {
                    format!("••••{}", k.get(k.len().saturating_sub(4)..).unwrap_or(""))
                };
                (!k.is_empty()).then(|| (p.id.to_string(), hint))
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn memory_saves_dedupes_and_refuses_secrets() {
        let dir = std::env::temp_dir().join(format!("glide-mem-{}", std::process::id()));
        let st = Store::open(dir.to_str().unwrap());
        st.set_memory(vec![]);
        st.remember("Prefers Brave").unwrap();
        st.remember("prefers brave").unwrap();
        st.remember("Editor is Cursor").unwrap();
        assert!(st.remember("My password is hunter2").is_err());
        assert!(st.remember("Card 4111 1111 1111 1111").is_err());
        assert_eq!(st.memory(), vec!["prefers brave", "Editor is Cursor"]);
        assert_eq!(Store::open(dir.to_str().unwrap()).memory().len(), 2); // persisted
        st.set_memory((0..200).map(|i| format!("fact number {i} with some padding text")).collect());
        let p = st.memory_prompt();
        assert!(p.len() <= MEMORY_PROMPT_CHARS && p.ends_with("fact number 199 with some padding text"));
        let _ = std::fs::remove_dir_all(dir);
    }
}
