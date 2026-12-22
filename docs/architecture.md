# Architecture

Glide has two parts: a Rust static library that holds all the logic (`core/`), and a thin Swift/AppKit app that holds all the UI and the macOS integration (`shell/`). They talk through a three-function C ABI that passes JSON both ways.

```
┌──────────────────────── Glide.app ────────────────────────┐
│  Swift shell (AppKit + SwiftUI)                           │
│   Panel · Overlay · Explainer · Settings · Onboarding     │
│   HotKey · PushToTalk · Voice (SFSpeech) · Speaker (TTS)  │
│   ScreenCaptureKit capture · InputWatch                   │
│   Updater (Sparkle: feed, signature, install, relaunch)   │
│                    ▲ events (JSON)   │ commands (JSON)    │
│                    │                 ▼                    │
│  Rust core (libglide_core.a)                              │
│   agent.rs  ─ screenshot → model → tools loop, session    │
│   providers.rs ─ OpenAI-compatible + Anthropic clients    │
│   chatgpt.rs ─ ChatGPT plan session, token refresh        │
│   control.rs ─ eased mouse, clicks, typing (enigo)        │
│   store.rs  ─ settings.json, memory.json, Keychain keys   │
└───────────────────────────────────────────────────────────┘
```

## C ABI

Declared in `shell/Sources/CGlideCore/include/glide_core.h` and implemented in `core/src/lib.rs`.

| Function | Purpose |
|---|---|
| `glide_init(data_dir, event_cb, capture_cb, ctx)` | Opens the store and registers two callbacks: one for events, one for taking a screenshot. |
| `glide_call(json) -> json` | Runs a command such as `settings`, `set_key`, `run`, `stop`, `confirm`, `memory` or `clear_session`. Some commands block on the network, so the shell calls them off the main thread. |
| `glide_free(ptr)` | Frees a string returned by `glide_call`. |

Events from the core include `state`, `say`, `cursor`, `ripple`, `annotate`, `explain_3d`, `usage` and `end`. `AppModel.handle(_:)` in `Model.swift` routes them to the UI.

## Agent loop

`Agent::run` starts a background thread for each task.

0. **Fast path.** `fastpath::parse` recognises one-step commands: open, launch, focus or switch to an app or URL, take a screenshot, media and volume keys, and `press <shortcut>`. These run at once with no model call. If one fails (for example, no app has that name), the task goes to the model.
1. **Context.** The system prompt is static: rules, the user's custom instructions, and saved facts from `memory.json`. It never contains the screen size or the time, so provider prompt caching hits on every turn. It is followed by the session history: up to 4 earlier tasks, as text only.
2. **Capture.** The shell reads the frontmost window over the Accessibility API (`Accessibility.swift`): up to 40 interactive elements with role, label and frame, in at most 150 ms. It also takes a JPEG of that window only (the whole display when the model calls `look` with `full`), at most 960 px wide and quality 55, plus a hash of a quantized thumbnail. Glide's own windows are left out.
3. **What the model sees.** Each turn's message names the app and window and lists the elements as `[id] role "label" @(x,y,w,h)` in screenshot pixels (`ax.rs`). `vision::Gate` attaches the screenshot only when the list is sparse (fewer than 6 labelled elements, as in games, canvases and unlabelled apps) or after the model called `look`, and never when the frame hash matches the last image sent. An unchanged list is replaced by `[elements unchanged]`. Only the newest screenshot is kept in the request.
4. **Model call.** `providers::chat` sends the request in OpenAI or Anthropic format with the tool schema. Per-turn latency goes to `~/Library/Logs/Glide/core.log`.
5. **Tools.** Each tool call goes through a gate. The gate pauses while the user is moving the mouse or typing, stops on abort, and asks for confirmation before sensitive actions. `risk::check` always asks, whatever the model said and whatever the sensitive-action setting, before typing `rm -rf`, `sudo` and similar commands, pressing ⌘Q or ⌘⌫, or clicking an element labelled buy, checkout, pay, place order, empty trash and the like. It needs no model call. Then the call runs.
6. **Pacing.** Glide waits 250 ms between turns, so animations settle. The number of turns is capped by the **Max steps per task** setting (default 25).
7. **Finish.** The loop repeats until the model calls `done`, or replies with text only. An empty or truncated reply is an error, never a silent success.

### Tools

| Tool | Effect |
|---|---|
| `click`, `move`, `drag`, `scroll`, `type`, `key`, `wait` | Basic input, done through the visible Glide cursor. `click`, `move`, `scroll` and `click_and_type` take an element `id` or screenshot `x`,`y`. |
| `look` | Attach a screenshot next turn, of the active window or (`full`) the whole display |
| `key_press` | One key (arrows, Return, Esc, Space, Tab) by virtual key code, repeated up to 10 times. Used for games and lists. |
| `open_url`, `open_app`, `click_and_type` | Compound actions that save turns |
| `annotate`, `clear_annotations` | Draw rings, arrows, boxes and freehand marks with labels on the overlay |
| `explain_3d` | Open a rotatable SceneKit scene built from simple shapes |
| `say` | Show a short message and speak it |
| `remember` | Save a fact to `memory.json` |
| `done` | Finish, with a summary or answer for the user |

Any action may also carry optional `say` and `remember` fields.

Coordinates may be in screenshot pixels, or normalized to the 0–1 range.

All synthetic input goes through `control::on_main`, which runs each event on the main thread. macOS asserts that keyboard-layout lookups (HIToolbox) happen there.

## Shell

- **PanelController.** The Spotlight-style glass bar and the activity card. It is a non-activating `NSPanel` at status-bar level.
- **OverlayController.** A full-screen, click-through panel for the cursor, ripples and annotations.
- **ExplainerController.** A draggable, resizable 3D card.
- **HotKey / PushToTalk.** A Carbon hot key. A tap shows or hides the bar; holding it for more than 0.3 s records speech.
- **Voice / Speaker.** `SFSpeechRecognizer` (on device when supported) and `AVSpeechSynthesizer`.
- **InputWatch.** A global event monitor. It pauses the agent when you take over, clears drawings on Esc, and stops the task on Esc pressed twice.

## Data on disk

| Path | Contents |
|---|---|
| `~/Library/Application Support/Glide/settings.json` | Preferences, provider overrides, usage counters |
| `~/Library/Application Support/Glide/memory.json` | Facts you asked Glide to remember |
| Login Keychain, service `app.glide.keys` | API keys and the ChatGPT session, one item per provider |
| `~/Library/Logs/Glide/core.log` | Timing and errors. No request bodies, screenshots or keys. |
