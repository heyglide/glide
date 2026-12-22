//! Bring-your-own-AI providers. Two wire formats cover the API keys:
//! OpenAI-compatible chat completions and Anthropic Messages. A third, OpenAI Responses,
//! is only for ChatGPT plan usage.

use serde::Serialize;
use serde_json::{Value, json};
use std::sync::OnceLock;
use std::time::Duration;

#[derive(Serialize, Clone, Copy)]
pub struct Info {
    pub id: &'static str,
    pub name: &'static str,
    pub base_url: &'static str,
    pub format: &'static str,
    pub model: &'static str,
    pub key_url: &'static str,
    pub hint: &'static str,
    pub needs_key: bool,
}

pub const CATALOG: &[Info] = &[
    Info {
        id: "chatgpt",
        name: "ChatGPT",
        base_url: "https://api.openai.com/v1",
        format: "responses",
        model: "gpt-6.2-sol",
        key_url: "https://chatgpt.com/settings/usage",
        hint: "Uses your ChatGPT plan. No API key.",
        needs_key: true,
    },
    Info {
        id: "openrouter",
        name: "OpenRouter",
        base_url: "https://openrouter.ai/api/v1",
        format: "openai",
        model: "anthropic/claude-sonnet-4.5",
        key_url: "https://openrouter.ai/keys",
        hint: "One key for hundreds of models.",
        needs_key: true,
    },
    Info {
        id: "openai",
        name: "OpenAI",
        base_url: "https://api.openai.com/v1",
        format: "openai",
        model: "gpt-4.1",
        key_url: "https://platform.openai.com/api-keys",
        hint: "GPT models.",
        needs_key: true,
    },
    Info {
        id: "anthropic",
        name: "Claude",
        base_url: "https://api.anthropic.com/v1",
        format: "anthropic",
        model: "claude-sonnet-5-5",
        key_url: "https://platform.claude.com/settings/keys",
        hint: "Claude models.",
        needs_key: true,
    },
    Info {
        id: "gemini",
        name: "Google Gemini",
        base_url: "https://generativelanguage.googleapis.com/v1beta/openai",
        format: "openai",
        model: "gemini-3.5-flash-lite",
        key_url: "https://aistudio.google.com/apikey",
        hint: "Includes a free tier.",
        needs_key: true,
    },
    Info {
        id: "nvidia",
        name: "NVIDIA NIM",
        base_url: "https://integrate.api.nvidia.com/v1",
        format: "openai",
        model: "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning",
        key_url: "https://build.nvidia.com",
        hint: "Hosted open models.",
        needs_key: true,
    },
    Info {
        id: "groq",
        name: "Groq",
        base_url: "https://api.groq.com/openai/v1",
        format: "openai",
        model: "meta-llama/llama-4-scout-17b-16e-instruct",
        key_url: "https://console.groq.com/keys",
        hint: "Very low latency.",
        needs_key: true,
    },
    Info {
        id: "xai",
        name: "xAI",
        base_url: "https://api.x.ai/v1",
        format: "openai",
        model: "grok-4",
        key_url: "https://console.x.ai",
        hint: "Grok models.",
        needs_key: true,
    },
    Info {
        id: "mistral",
        name: "Mistral",
        base_url: "https://api.mistral.ai/v1",
        format: "openai",
        model: "pixtral-large-latest",
        key_url: "https://console.mistral.ai/api-keys",
        hint: "Pixtral vision models.",
        needs_key: true,
    },
    Info {
        id: "together",
        name: "Together AI",
        base_url: "https://api.together.xyz/v1",
        format: "openai",
        model: "meta-llama/Llama-4-Maverick-17B-128E-Instruct-FP8",
        key_url: "https://api.together.ai/settings/api-keys",
        hint: "Open models.",
        needs_key: true,
    },
    Info {
        id: "ollama",
        name: "Ollama Local",
        base_url: "http://localhost:11434/v1",
        format: "openai",
        model: "qwen2.5vl",
        key_url: "https://ollama.com/download",
        hint: "Free models on this Mac, no key and no rate limits. Run `ollama pull qwen2.5vl` first.",
        needs_key: false,
    },
    Info {
        id: "custom",
        name: "Custom",
        base_url: "http://localhost:11434/v1",
        format: "openai",
        model: "qwen2.5vl",
        key_url: "https://ollama.com/download",
        hint: "Ollama, LM Studio, or any OpenAI-compatible server. Local models need no key.",
        needs_key: false,
    },
];

pub fn info(id: &str) -> Option<&'static Info> {
    CATALOG.iter().find(|p| p.id == id)
}

#[derive(Clone, Debug)]
pub struct Provider {
    pub id: String,
    pub format: String,
    pub base_url: String,
    pub model: String,
    pub key: String,
    pub thinking: String,
    /// Give up after 4 s so the caller can fail over to another provider.
    pub fail_fast: bool,
}

impl Provider {
    /// Catalog defaults plus the user's overrides.
    pub fn build(info: &Info, o: &crate::store::Override, key: String) -> Provider {
        let pick = |v: &Option<String>, d: &str| v.clone().filter(|s| !s.is_empty()).unwrap_or(d.into());
        Provider {
            id: info.id.into(),
            key,
            format: pick(&o.format, info.format),
            base_url: pick(&o.base_url, info.base_url).trim_end_matches('/').into(),
            model: pick(&o.model, info.model),
            thinking: pick(&o.thinking, "auto"),
            fail_fast: false,
        }
    }
}

/// Thinking levels the settings offer. "auto" sends nothing and keeps the model's default.
pub const THINKING: [&str; 6] = ["auto", "off", "low", "medium", "high", "max"];

/// Claude models from before adaptive thinking take a fixed budget instead of an effort level.
fn legacy_claude(model: &str) -> bool {
    ["claude-3", "-4-0", "-4-1", "-4-5", "opus-4-2025", "sonnet-4-2025"].iter().any(|m| model.contains(m))
}

/// Add the provider's own reasoning parameters to a request body.
pub fn apply_thinking(p: &Provider, body: &mut Value) {
    let level = p.thinking.as_str();
    if level == "auto" || !THINKING.contains(&level) {
        return;
    }
    let b = body.as_object_mut().unwrap();
    let three = match level {
        "off" | "low" => "low",
        "medium" => "medium",
        _ => "high",
    };
    if p.format == "responses" {
        b.insert("reasoning".into(), json!({"effort": three}));
        return;
    }
    if p.format == "anthropic" {
        if legacy_claude(&p.model) {
            let budget = match level {
                "off" => return,
                "low" => 2048,
                "medium" => 6000,
                "high" => 12000,
                _ => 24000,
            };
            b.insert("thinking".into(), json!({"type": "enabled", "budget_tokens": budget}));
            b.insert("max_tokens".into(), json!(budget + 4096));
        } else {
            // Current Claude models think adaptively; effort sets how much. Some can't turn thinking off, so "off" is the lowest effort.
            b.insert("thinking".into(), json!({"type": "adaptive"}));
            b.insert("output_config".into(), json!({"effort": if level == "off" { "low" } else { level }}));
        }
        return;
    }
    match p.id.as_str() {
        "openrouter" => {
            b.insert("reasoning".into(), if level == "off" { json!({"enabled": false}) } else { json!({"effort": three}) });
        }
        "openai" => {
            b.insert("reasoning_effort".into(), json!(if level == "off" { "minimal" } else { three }));
        }
        "nvidia" => {
            b.insert("chat_template_kwargs".into(), json!({"enable_thinking": level != "off"}));
        }
        _ => {
            b.insert("reasoning_effort".into(), json!(if level == "off" { "none" } else { three }));
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ToolCall {
    pub id: String,
    pub name: String,
    pub args: Value,
}

#[derive(Debug, Default)]
pub struct Reply {
    pub text: String,
    pub calls: Vec<ToolCall>,
    pub input: u64,
    pub output: u64,
    pub raw: Option<Value>,
    /// Why the model stopped, normalized: "length" means it hit max_tokens.
    pub finish: String,
}

/// Provider-neutral conversation.
#[derive(Clone, Debug)]
pub enum Msg {
    User {
        text: String,
        image: Option<String>,
    }, // base64 JPEG
    /// `raw`: the provider's own content blocks, replayed unchanged (Anthropic thinking blocks must be).
    Assistant {
        text: String,
        calls: Vec<ToolCall>,
        raw: Option<Value>,
    },
    Tool {
        results: Vec<(String, String)>,
    }, // (call id, result text)
}

pub struct Tool {
    pub name: &'static str,
    pub description: &'static str,
    pub parameters: Value,
}

fn http() -> &'static ureq::Agent {
    static A: OnceLock<ureq::Agent> = OnceLock::new();
    A.get_or_init(|| {
        ureq::Agent::config_builder().http_status_as_error(false).timeout_global(Some(Duration::from_secs(120))).build().into()
    })
}

fn req(p: &Provider, path: &str) -> ureq::RequestBuilder<ureq::typestate::WithBody> {
    let url = format!("{}{}", p.base_url, path);
    let mut r = http().post(&url);
    r = r.header("content-type", "application/json");
    if p.format == "anthropic" {
        r = r.header("x-api-key", &p.key).header("anthropic-version", "2023-06-01");
    } else if !p.key.is_empty() {
        r = r.header("authorization", &format!("Bearer {}", p.key));
    }
    if p.id == "openrouter" {
        r = r.header("X-Title", "Glide");
    }
    r
}

/// HTTP error with its status, so callers can retry the transient ones.
struct HttpError {
    status: u16,
    msg: String,
    /// Seconds from the Retry-After header, when the provider sent one.
    retry_after: Option<u64>,
}

fn finish(mut res: ureq::http::Response<ureq::Body>) -> Result<Value, HttpError> {
    let status = res.status().as_u16();
    let retry_after = res.headers().get("retry-after").and_then(|v| v.to_str().ok()).and_then(|v| v.trim().parse().ok());
    let body = res.body_mut().read_to_string().map_err(|e| HttpError { status: 0, msg: e.to_string(), retry_after: None })?;
    if status == 200 && (body.starts_with("event:") || body.starts_with("data:")) {
        return read_stream(&body);
    }
    let v: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
    if status >= 400 {
        log(&format!("HTTP {status}: {}", body.chars().take(2000).collect::<String>()));
        let msg = v
            .pointer("/error/message")
            .or(v.get("message"))
            .or(v.get("detail"))
            .or(v.get("title"))
            .and_then(Value::as_str)
            .map(str::to_string)
            .unwrap_or_else(|| body.chars().take(300).collect());
        return Err(HttpError { status, msg, retry_after });
    }
    Ok(v)
}

/// Collect a finished Responses API stream into one response object.
fn read_stream(body: &str) -> Result<Value, HttpError> {
    let mut items = vec![];
    let fail = |e: &Value| {
        let code = e["code"].as_str().unwrap_or("");
        let msg = e["message"].as_str().filter(|m| !m.is_empty()).unwrap_or(code).to_string();
        log(&format!("Stream failed: {code}: {msg}"));
        let status = match code {
            "subscription_sharing_usage_limit_exceeded" | "rate_limit_exceeded" => 429,
            "subscription_sharing_usage_unavailable" | "subscription_sharing_user_unavailable" | "server_error" => 503,
            _ => 400,
        };
        HttpError { status, msg, retry_after: None }
    };
    for v in body.lines().filter_map(|l| serde_json::from_str::<Value>(l.strip_prefix("data:")?.trim()).ok()) {
        match v["type"].as_str().unwrap_or("") {
            "response.output_item.done" => items.push(v["item"].clone()),
            "response.completed" | "response.incomplete" => {
                let mut r = v["response"].clone();
                if !items.is_empty() {
                    r["output"] = json!(items);
                }
                return Ok(r);
            }
            "response.failed" => return Err(fail(&v["response"]["error"])),
            "error" => return Err(fail(if v["error"].is_object() { &v["error"] } else { &v })),
            _ => {}
        }
    }
    Err(HttpError { status: 0, msg: "the reply was cut off".into(), retry_after: None })
}

/// Append to ~/Library/Logs/Glide/core.log (never request bodies, which hold screenshots and keys).
pub fn log(line: &str) {
    use std::io::Write;
    if cfg!(test) {
        return; // tests must not write to the real log
    }
    let Some(home) = std::env::var_os("HOME") else { return };
    let dir = std::path::Path::new(&home).join("Library/Logs/Glide");
    let _ = std::fs::create_dir_all(&dir);
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(dir.join("core.log")) {
        let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        let _ = writeln!(f, "[{t}] {line}");
    }
}

thread_local! { static LAST_STATUS: std::cell::Cell<u16> = const { std::cell::Cell::new(0) }; }

/// HTTP status of this thread's last chat request (0 = no response, e.g. timeout).
pub fn last_status() -> u16 {
    LAST_STATUS.with(|c| c.get())
}

/// POST with retries for busy or starting servers (5xx). Never on 429: a retry spends the
/// same tokens-per-minute budget again, so the caller stops and tells the user how long to wait.
fn post(p: &Provider, path: &str, body: &Value) -> Result<Value, String> {
    // 5xx: NIM cold starts need the longer waits.
    let waits = [1500u64, 4000, 8000];
    for attempt in 0..=waits.len() {
        let mut r = req(p, path);
        if p.fail_fast {
            r = r.config().timeout_global(Some(Duration::from_secs(4))).build();
        }
        let res = r.send_json(body).map_err(|e| HttpError { status: 0, msg: e.to_string(), retry_after: None }).and_then(finish);
        LAST_STATUS.with(|c| {
            c.set(match &res {
                Ok(_) => 200,
                Err(e) => e.status,
            })
        });
        match res {
            Ok(v) => return Ok(v),
            Err(e) if !p.fail_fast && matches!(e.status, 500 | 502 | 503 | 504 | 529) && attempt < waits.len() => {
                log(&format!("HTTP {} from {}; retrying in {}ms", e.status, p.id, waits[attempt]));
                std::thread::sleep(Duration::from_millis(waits[attempt]));
            }
            Err(e) => return Err(describe(p, e)),
        }
    }
    unreachable!()
}

fn describe(p: &Provider, e: HttpError) -> String {
    match e.status {
        0 => format!("Can’t reach {}: {}", p.base_url, e.msg),
        401 if p.id == crate::chatgpt::ID => "ChatGPT didn’t accept the sign-in. Sign in again in Settings → AI.".into(),
        403 if p.id == crate::chatgpt::ID => format!("Your ChatGPT plan can’t be used here: {}", e.msg),
        429 if p.id == crate::chatgpt::ID => "You’ve reached a ChatGPT usage limit. Select Manage usage to review it.".into(),
        401 | 403 => format!("That API key was refused ({}). Check it in Settings → AI.", e.status),
        404 => format!("Model “{}” wasn’t found ({}). Choose another in Settings → AI.", p.model, e.msg),
        429 => {
            let who = info(&p.id).map_or(p.id.as_str(), |i| i.name);
            match e.retry_after {
                Some(s) => format!("Rate limited by {who} (HTTP 429). Try again in {s} s. {}", e.msg),
                None => format!("Rate limited by {who} (HTTP 429): {}", e.msg),
            }
        }
        500..=599 => format!(
            "The provider is busy or still starting “{}” ({}). Glide retried 3 times. Try again, or pick a smaller model. Details: {}",
            p.model, e.status, e.msg
        ),
        s => format!("{s}: {}", e.msg),
    }
}

pub fn to_openai(system: &str, msgs: &[Msg]) -> Vec<Value> {
    let mut out = vec![json!({"role": "system", "content": system})];
    for m in msgs {
        match m {
            Msg::User { text, image } => {
                let mut parts = vec![json!({"type": "text", "text": text})];
                if let Some(b64) = image {
                    parts.push(json!({"type": "image_url", "image_url": {"url": format!("data:image/jpeg;base64,{b64}")}}));
                }
                out.push(json!({"role": "user", "content": parts}));
            }
            Msg::Assistant { text, calls, .. } => {
                let mut v = json!({"role": "assistant", "content": text});
                if !calls.is_empty() {
                    v["tool_calls"] = calls
                        .iter()
                        .map(|c| json!({"id": c.id, "type": "function", "function": {"name": c.name, "arguments": c.args.to_string()}}))
                        .collect();
                }
                out.push(v);
            }
            Msg::Tool { results } => {
                for (id, text) in results {
                    out.push(json!({"role": "tool", "tool_call_id": id, "content": text}));
                }
            }
        }
    }
    out
}

pub fn to_anthropic(msgs: &[Msg]) -> Vec<Value> {
    let mut out: Vec<Value> = vec![];
    for m in msgs {
        match m {
            Msg::User { text, image } => {
                let mut blocks = vec![json!({"type": "text", "text": text})];
                if let Some(b64) = image { blocks.push(json!({"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": b64}})); }
                // tool_result blocks must share the user turn right after tool_use.
                match out.last_mut() {
                    Some(prev) if prev["role"] == "user" => prev["content"].as_array_mut().unwrap().extend(blocks),
                    _ => out.push(json!({"role": "user", "content": blocks})),
                }
            }
            Msg::Assistant { raw: Some(raw), .. } => out.push(json!({"role": "assistant", "content": raw})),
            Msg::Assistant { text, calls, raw: None } => {
                let mut content = vec![];
                if !text.is_empty() { content.push(json!({"type": "text", "text": text})); }
                for c in calls { content.push(json!({"type": "tool_use", "id": c.id, "name": c.name, "input": c.args})); }
                if content.is_empty() { content.push(json!({"type": "text", "text": "…"})); }
                out.push(json!({"role": "assistant", "content": content}));
            }
            Msg::Tool { results } => out.push(json!({"role": "user", "content": results.iter().map(|(id, t)| json!({"type": "tool_result", "tool_use_id": id, "content": t})).collect::<Vec<_>>()})),
        }
    }
    out
}

/// Responses API input. `raw` holds the model's own output items, replayed so its reasoning carries over.
pub fn to_responses(msgs: &[Msg]) -> Vec<Value> {
    let mut out = vec![];
    for m in msgs {
        match m {
            Msg::User { text, image } => {
                let mut parts = vec![json!({"type": "input_text", "text": text})];
                if let Some(b64) = image {
                    parts.push(json!({"type": "input_image", "image_url": format!("data:image/jpeg;base64,{b64}")}));
                }
                out.push(json!({"role": "user", "content": parts}));
            }
            Msg::Assistant { text, calls, raw } => {
                let raw = raw.as_ref().and_then(Value::as_array);
                let has_calls = raw.is_some_and(|r| r.iter().any(|i| i["type"] == "function_call"));
                if let Some(items) = raw.filter(|_| has_calls || calls.is_empty()) {
                    // Nothing is stored at OpenAI, so reasoning only replays when it came back encrypted.
                    out.extend(items.iter().filter(|i| i["type"] != "reasoning" || i["encrypted_content"].is_string()).cloned());
                    continue;
                }
                if !text.is_empty() {
                    out.push(json!({"role": "assistant", "content": text}));
                }
                for c in calls {
                    out.push(json!({"type": "function_call", "call_id": c.id, "namespace": "glide", "name": c.name, "arguments": c.args.to_string()}));
                }
            }
            Msg::Tool { results } => {
                for (id, text) in results {
                    out.push(json!({"type": "function_call_output", "call_id": id, "output": text}));
                }
            }
        }
    }
    out
}

/// Fallback for models that answer with JSON text instead of tool calls.
pub fn text_tool_calls(text: &str, names: &[&str]) -> Vec<ToolCall> {
    let mut candidates = vec![];
    if let Some(start) = text.find("```") {
        let rest = &text[start + 3..];
        let rest = rest.strip_prefix("json").unwrap_or(rest);
        if let Some(end) = rest.find("```") {
            candidates.push(rest[..end].trim().to_string());
        }
    }
    if let Some(i) = text.find(['[', '{']) {
        candidates.push(text[i..].trim().to_string());
    }
    for c in candidates {
        let Ok(v) = serde_json::from_str::<Value>(&c) else { continue };
        let list = if let Value::Array(a) = v { a } else { vec![v] };
        let calls: Vec<ToolCall> = list
            .iter()
            .enumerate()
            .filter_map(|(i, o)| {
                let name = ["name", "tool", "action"].iter().find_map(|k| o.get(*k)?.as_str())?;
                if !names.contains(&name) {
                    return None;
                }
                // Accept nested args or flat {"action": "open_url", "url": "..."}.
                let args = ["args", "arguments", "input", "parameters"].iter().find_map(|k| o.get(*k).cloned()).unwrap_or_else(|| {
                    let mut flat = o.clone();
                    if let Some(m) = flat.as_object_mut() {
                        for k in ["name", "tool", "action"] {
                            m.remove(k);
                        }
                    }
                    flat
                });
                Some(ToolCall { id: format!("text_{i}"), name: name.to_string(), args })
            })
            .collect();
        if !calls.is_empty() {
            return calls;
        }
    }
    vec![]
}

fn parse_args(v: &Value) -> Value {
    match v {
        Value::String(s) => serde_json::from_str(s).unwrap_or(json!({})),
        Value::Null => json!({}),
        o => o.clone(),
    }
}

pub fn chat(p: &Provider, system: &str, msgs: &[Msg], tools: &[Tool], max_tokens: u32) -> Result<Reply, String> {
    let names: Vec<&str> = tools.iter().map(|t| t.name).collect();
    let mut reply = Reply::default();
    if p.format == "anthropic" {
        // Thinking shares max_tokens with the reply, so leave room for it.
        let mut body = json!({
            "model": p.model, "max_tokens": max_tokens.max(16000), "system": system, "messages": to_anthropic(msgs),
            "tools": tools.iter().map(|t| json!({"name": t.name, "description": t.description, "input_schema": t.parameters})).collect::<Vec<_>>(),
        });
        apply_thinking(p, &mut body);
        let v = post(p, "/messages", &body).map_err(|e| thinking_hint(p, e))?;
        if v["stop_reason"] == "refusal" {
            return Err("The model declined this request.".into());
        }
        reply.finish = match v["stop_reason"].as_str() {
            Some("max_tokens") => "length".into(),
            s => s.unwrap_or("").into(),
        };
        reply.raw = v.get("content").cloned();
        for b in v["content"].as_array().into_iter().flatten() {
            match b["type"].as_str() {
                Some("text") => {
                    if !reply.text.is_empty() {
                        reply.text.push('\n');
                    }
                    reply.text.push_str(b["text"].as_str().unwrap_or(""));
                }
                Some("tool_use") => reply.calls.push(ToolCall {
                    id: b["id"].as_str().unwrap_or("").into(),
                    name: b["name"].as_str().unwrap_or("").into(),
                    args: parse_args(&b["input"]),
                }),
                _ => {}
            }
        }
        reply.input = v.pointer("/usage/input_tokens").and_then(Value::as_u64).unwrap_or(0);
        reply.output = v.pointer("/usage/output_tokens").and_then(Value::as_u64).unwrap_or(0);
    } else if p.format == "responses" {
        // ChatGPT plan usage requires store: false, stream: true and namespaced tools, and rejects max_output_tokens.
        let functions: Vec<Value> = tools
            .iter()
            .map(|t| json!({"type": "function", "name": t.name, "description": t.description, "parameters": t.parameters, "strict": false}))
            .collect();
        let mut body = json!({
            "model": p.model, "instructions": system, "input": to_responses(msgs), "store": false, "stream": true,
            "include": ["reasoning.encrypted_content"], "reasoning": {"effort": "low"},
            "tools": [{"type": "namespace", "name": "glide", "description": "See and control the user's Mac.", "tools": functions}],
        });
        apply_thinking(p, &mut body);
        let v = post(p, "/responses", &body).map_err(|e| thinking_hint(p, e))?;
        reply.finish = if v["incomplete_details"]["reason"] == "max_output_tokens" { "length" } else { "stop" }.into();
        for item in v["output"].as_array().into_iter().flatten() {
            match item["type"].as_str() {
                Some("message") => {
                    let text = item["content"].as_array().into_iter().flatten().filter_map(|c| c["text"].as_str());
                    reply.text.extend(text);
                }
                Some("function_call") => reply.calls.push(ToolCall {
                    id: item["call_id"].as_str().unwrap_or("").into(),
                    name: item["name"].as_str().unwrap_or("").into(),
                    args: parse_args(&item["arguments"]),
                }),
                _ => {}
            }
        }
        reply.raw = v.get("output").cloned();
        reply.input = v.pointer("/usage/input_tokens").and_then(Value::as_u64).unwrap_or(0);
        reply.output = v.pointer("/usage/output_tokens").and_then(Value::as_u64).unwrap_or(0);
    } else {
        let mut body = json!({
            "model": p.model, "messages": to_openai(system, msgs), "tool_choice": "auto",
            "tools": tools.iter().map(|t| json!({"type": "function", "function": {"name": t.name, "description": t.description, "parameters": t.parameters}})).collect::<Vec<_>>(),
        });
        let thinking = p.thinking != "auto" && p.thinking != "off";
        let limit = if thinking { max_tokens.max(8192) } else { max_tokens };
        // OpenAI's reasoning models take max_completion_tokens; other servers still read max_tokens.
        body[if p.id == "openai" { "max_completion_tokens" } else { "max_tokens" }] = json!(limit);
        apply_thinking(p, &mut body);
        low_latency(p, &mut body);
        let v = post(p, "/chat/completions", &body).map_err(|e| thinking_hint(p, e))?;
        let m = &v["choices"][0]["message"];
        reply.finish = v["choices"][0]["finish_reason"].as_str().unwrap_or("").to_string();
        reply.text = match &m["content"] {
            Value::String(s) => s.clone(),
            Value::Array(a) => a.iter().filter_map(|c| c["text"].as_str()).collect(),
            _ => String::new(),
        };
        for (i, c) in m["tool_calls"].as_array().into_iter().flatten().enumerate() {
            reply.calls.push(ToolCall {
                id: c["id"].as_str().map(str::to_string).unwrap_or(format!("call_{i}")),
                name: c.pointer("/function/name").and_then(Value::as_str).unwrap_or("").into(),
                args: parse_args(&c["function"]["arguments"]),
            });
        }
        reply.input = v.pointer("/usage/prompt_tokens").and_then(Value::as_u64).unwrap_or(0);
        reply.output = v.pointer("/usage/completion_tokens").and_then(Value::as_u64).unwrap_or(0);
    }
    reply.text = reply.text.trim().to_string();
    if reply.calls.is_empty() {
        reply.calls = text_tool_calls(&reply.text, &names);
    }
    Ok(reply)
}

pub fn list_models(p: &Provider) -> Result<Vec<String>, String> {
    let mut r = http().get(&format!("{}/models", p.base_url));
    if p.format == "anthropic" {
        r = r.header("x-api-key", &p.key).header("anthropic-version", "2023-06-01");
    } else if !p.key.is_empty() {
        r = r.header("authorization", &format!("Bearer {}", p.key));
    }
    let v = r.call().map_err(|e| e.to_string())?;
    let v = finish(v).map_err(|e| describe(p, e))?;
    if p.format == "responses" {
        // The account's own catalog, in the order OpenAI recommends.
        let shown = v["models"].as_array().into_iter().flatten().filter(|m| m["visibility"] == "list");
        return Ok(shown.filter_map(|m| m["slug"].as_str()).map(str::to_string).collect());
    }
    let list = v["data"].as_array().or(v["models"].as_array()).cloned().unwrap_or_default();
    let mut ids: Vec<String> =
        list.iter().filter_map(|m| m["id"].as_str().or(m["name"].as_str())).map(|s| s.trim_start_matches("models/").to_string()).collect();
    ids.sort();
    Ok(ids)
}

/// NVIDIA NIM and Gemini Flash default to no thinking and low temperature, for speed.
/// No output cap: a cap only cuts replies off (tool calls, answers, 3D scenes) and doesn't make short ones faster.
/// Skipped when the user picks a Thinking level above Off.
fn low_latency(p: &Provider, body: &mut Value) {
    if !matches!(p.thinking.as_str(), "auto" | "off") {
        return;
    }
    if !matches!(p.id.as_str(), "nvidia" | "gemini") {
        return;
    }
    let b = body.as_object_mut().unwrap();
    b.insert("temperature".into(), json!(0.1));
    if p.id == "nvidia" {
        b.insert("chat_template_kwargs".into(), json!({"enable_thinking": false}));
    } else {
        // Glide talks to Gemini's OpenAI-compatible endpoint, where thinkingConfig goes in extra_body.google, not generationConfig.
        b.remove("reasoning_effort");
        // Gemini 3 replaced the token budget with levels; "minimal" is its fastest.
        let cfg = if p.model.contains("gemini-3") { json!({"thinking_level": "minimal"}) } else { json!({"thinking_budget": 0}) };
        b.insert("extra_body".into(), json!({"google": {"thinking_config": cfg}}));
    }
}

/// A 400 right after turning Thinking on usually means the model doesn't take that parameter.
fn thinking_hint(p: &Provider, e: String) -> String {
    if p.thinking != "auto" && e.starts_with("400") {
        format!("{e}\nThis model may not support the Thinking setting. Set Thinking to Auto in Settings → AI.")
    } else {
        e
    }
}

pub fn test(p: &Provider) -> Result<String, String> {
    let tools = [Tool { name: "noop", description: "Unused.", parameters: json!({"type": "object", "properties": {}}) }];
    let r =
        chat(p, "You are a connection test.", &[Msg::User { text: "Reply with the single word: ready".into(), image: None }], &tools, 20)?;
    Ok(if r.text.is_empty() { "ready".into() } else { r.text })
}

#[cfg(test)]
mod tests {
    use super::*;
    fn convo() -> Vec<Msg> {
        let call = ToolCall { id: "t1".into(), name: "click".into(), args: json!({"x": 1, "y": 2}) };
        vec![
            Msg::User { text: "Task".into(), image: Some("AAA".into()) },
            Msg::Assistant { text: "ok".into(), calls: vec![call], raw: None },
            Msg::Tool { results: vec![("t1".into(), "ok".into())] },
            Msg::User { text: "Screen".into(), image: Some("AAA".into()) },
        ]
    }
    #[test]
    fn openai_shape() {
        let m = to_openai("sys", &convo());
        assert_eq!(m[0]["role"], "system");
        assert_eq!(m[2]["tool_calls"][0]["function"]["arguments"], r#"{"x":1,"y":2}"#);
        assert_eq!(m[3], json!({"role": "tool", "tool_call_id": "t1", "content": "ok"}));
        assert!(m[4]["content"][1]["image_url"]["url"].as_str().unwrap().starts_with("data:image/jpeg;base64,AAA"));
    }
    #[test]
    fn anthropic_merges_tool_results() {
        let m = to_anthropic(&convo());
        assert_eq!(m.len(), 3);
        assert_eq!(m[2]["content"][0]["type"], "tool_result");
        assert_eq!(m[2]["content"][2]["type"], "image");
    }
    #[test]
    fn responses_shape_and_replay() {
        let m = to_responses(&convo());
        assert_eq!(m[0]["content"][1]["type"], "input_image");
        assert_eq!(m[2]["type"], "function_call");
        assert_eq!(m[3], json!({"type": "function_call_output", "call_id": "t1", "output": "ok"}));
        let raw = json!([{"type": "reasoning", "id": "r1"}, {"type": "reasoning", "encrypted_content": "e"}, {"type": "function_call", "call_id": "t1"}]);
        let call = ToolCall { id: "t1".into(), name: "click".into(), args: json!({}) };
        let m = to_responses(&[Msg::Assistant { text: "ok".into(), calls: vec![call], raw: Some(raw) }]);
        assert_eq!(m, vec![json!({"type": "reasoning", "encrypted_content": "e"}), json!({"type": "function_call", "call_id": "t1"})]);
    }
    #[test]
    fn reads_response_streams() {
        let ok = "event: x\ndata: {\"type\":\"response.output_item.done\",\"item\":{\"type\":\"message\"}}\n\n\
                  data: {\"type\":\"response.completed\",\"response\":{\"output\":[],\"usage\":{\"input_tokens\":3}}}\n";
        let v = read_stream(ok).ok().unwrap();
        assert_eq!((&v["output"][0]["type"], &v["usage"]["input_tokens"]), (&json!("message"), &json!(3)));
        let limit = r#"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#;
        assert_eq!(read_stream(limit).err().unwrap().status, 429);
        assert_eq!(read_stream("data: {\"type\":\"response.created\"}").err().unwrap().status, 0);
    }
    #[test]
    fn json_text_fallback() {
        let c = text_tool_calls("Sure:\n```json\n[{\"name\":\"click\",\"args\":{\"x\":5}},{\"name\":\"bogus\"}]\n```", &["click"]);
        assert_eq!(c.len(), 1);
        assert_eq!(c[0].args, json!({"x": 5}));
        assert!(text_tool_calls("no json", &["click"]).is_empty());
    }
}

#[cfg(test)]
mod thinking_tests {
    use super::*;
    fn prov(id: &str, format: &str, model: &str, thinking: &str) -> Provider {
        Provider {
            id: id.into(),
            format: format.into(),
            base_url: String::new(),
            model: model.into(),
            key: String::new(),
            thinking: thinking.into(),
            fail_fast: false,
        }
    }
    #[test]
    fn maps_levels_per_provider() {
        let mut b = json!({"max_tokens": 16000});
        apply_thinking(&prov("anthropic", "anthropic", "claude-sonnet-5-5", "high"), &mut b);
        assert_eq!(b["thinking"], json!({"type": "adaptive"}));
        assert_eq!(b["output_config"]["effort"], "high");
        let mut b = json!({});
        apply_thinking(&prov("anthropic", "anthropic", "claude-haiku-4-5", "medium"), &mut b);
        assert_eq!(b["thinking"]["budget_tokens"], 6000);
        assert!(b["max_tokens"].as_u64().unwrap() > 6000);
        let mut b = json!({});
        apply_thinking(&prov("openrouter", "openai", "x", "off"), &mut b);
        assert_eq!(b["reasoning"], json!({"enabled": false}));
        let mut b = json!({});
        apply_thinking(&prov("gemini", "openai", "x", "max"), &mut b);
        assert_eq!(b["reasoning_effort"], "high");
        let mut b = json!({"a": 1});
        apply_thinking(&prov("openai", "openai", "x", "auto"), &mut b);
        assert_eq!(b, json!({"a": 1}));
    }
    #[test]
    fn nvidia_and_gemini_run_fast_by_default() {
        let mut b = json!({"max_tokens": 2048});
        low_latency(&prov("nvidia", "openai", "x", "auto"), &mut b);
        assert_eq!((b["max_tokens"].as_u64(), b["temperature"].as_f64()), (Some(2048), Some(0.1)));
        assert_eq!(b["chat_template_kwargs"]["enable_thinking"], false);
        let mut b = json!({"max_tokens": 2048, "reasoning_effort": "none"});
        low_latency(&prov("gemini", "openai", "x", "off"), &mut b);
        assert_eq!(b["max_tokens"], 2048);
        assert_eq!(b["extra_body"]["google"]["thinking_config"]["thinking_budget"], 0);
        assert!(b.get("reasoning_effort").is_none());
        let mut b = json!({"max_tokens": 2048});
        low_latency(&prov("gemini", "openai", "x", "high"), &mut b);
        assert_eq!(b["max_tokens"], 2048);
    }
    #[test]
    fn gemini_3_uses_minimal_level() {
        let mut b = json!({"max_tokens": 2048});
        low_latency(&prov("gemini", "openai", "gemini-3.5-flash-lite", "auto"), &mut b);
        assert_eq!(b["extra_body"]["google"]["thinking_config"], json!({"thinking_level": "minimal"}));
    }
    #[test]
    fn rate_limit_shows_retry_after() {
        let p = prov("gemini", "openai", "m", "auto");
        let e = |retry_after| HttpError { status: 429, msg: "Quota exceeded.".into(), retry_after };
        assert_eq!(describe(&p, e(Some(17))), "Rate limited by Google Gemini (HTTP 429). Try again in 17 s. Quota exceeded.");
        assert_eq!(describe(&p, e(None)), "Rate limited by Google Gemini (HTTP 429): Quota exceeded.");
    }
    #[test]
    fn parses_flat_action_json() {
        let c = text_tool_calls(r#"{"action": "open_url", "url": "https://youtube.com"}"#, &["open_url"]);
        assert_eq!((c[0].name.as_str(), &c[0].args), ("open_url", &json!({"url": "https://youtube.com"})));
    }
    #[test]
    fn replays_raw_claude_blocks() {
        let raw = json!([{"type": "thinking", "thinking": "", "signature": "sig"}, {"type": "tool_use", "id": "t1", "name": "click", "input": {}}]);
        let out = to_anthropic(&[
            Msg::User { text: "go".into(), image: None },
            Msg::Assistant { text: String::new(), calls: vec![], raw: Some(raw.clone()) },
        ]);
        assert_eq!(out[1]["content"], raw);
    }
}
