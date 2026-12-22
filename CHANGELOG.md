# Changelog

All notable changes to Glide are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-22

### Added

- **In-app updates**: Glide checks every 2 hours, shows what's new, then downloads, verifies, installs and reopens with one click. Check any time from the menu bar or Settings → About.
- The disk image opens as a drag-to-Applications installer.
- **Continue with ChatGPT**: use a ChatGPT plan instead of an API key, through OpenAI's official Sign in with ChatGPT flow for open-source apps (preview). Tokens stay in the Keychain and renew by themselves.
- **Continue with OpenRouter**: sign in through the browser instead of copying a key.
- Pasting an API key recognizes the provider, tests the key and connects. A key is saved only after it works.
- Errors in the bar have a button that opens the setting that fixes them.
- `key_press` action for single keys (arrows, Return, Esc, Space, Tab) with a `repeat` count of up to 10. Keys are sent by virtual key code, with a 30 ms hold, so games such as 2048 register them.
- A 250 ms pause between turns, so animations settle before the next screenshot.
- Accessibility-first targeting: each turn lists the active window's elements as `[id] role "label" @(x,y,w,h)`, and the model clicks them by id. Screenshots are sent only when the list is sparse or the model calls the new `look` tool.
- Screenshots are cropped to the active window, and an unchanged frame is never sent twice.
- One-step commands (open an app or URL, switch apps, screenshot, play/pause, next/previous track, volume, mute, `press <shortcut>`) run without a model call.
- A fixed risk gate asks before `rm -rf`, `sudo` and similar commands, ⌘Q, ⌘⌫, and buy/checkout/pay buttons, even when the model didn't flag them.
- Homebrew cask: `brew install --cask heyglide/tap/glide`. Each stable release updates the cask in `heyglide/homebrew-tap`.

### Changed

- Setup is three screens instead of five: connect an AI, allow two permissions, try a task. It resumes where you left off after the restart macOS asks for. Microphone and speech are requested the first time you use voice.
- Settings has five panes instead of seven. Rarely used options are under Advanced, usage moved to AI, and instructions and memory share Personalize.
- The default limit is 25 turns per task (Settings → General → Max steps per task).
- Release builds run on `macos-latest` and are re-signed ad hoc and verified before packaging. Tags matching `v*` trigger a release.
- The repository moved to `heyglide/glide`.
- The system prompt no longer contains the screen size, so it stays identical between turns and tasks and prompt caching can hit.
- The Rust core is built for macOS 26, matching the app.

### Fixed

- Tasks no longer stop with HTTP 410 when Gemini is slow and an NVIDIA key is saved. The stand-in was a model NVIDIA has retired. Glide now uses the NVIDIA model from Settings, and goes back to Gemini if that fails too. NVIDIA's default model, also retired, is now `nvidia/nemotron-3-nano-omni-30b-a3b-reasoning`.
- Setup and Settings now read permissions from one live check, so they always agree. Screen Recording is also detected when macOS keeps reporting its old state.
- Crash (SIGTRAP) when Glide pressed a letter key, for example while playing 2048. macOS requires keyboard-layout lookups on the main thread, so all synthetic mouse and keyboard events are now posted on the main thread.
- A panic in the core is now reported as an error instead of crashing the app or leaving a task stuck as running.
- Screen capture no longer force-unwraps the display or the JSON encoding.

## [0.2.0] - 2026-12-20

### Added

- Native Rust core and Swift/AppKit shell with Liquid Glass UI. This replaces the Electron prototype.
- Spotlight-style command bar, a menu bar item, and onboarding with a permissions checklist.
- Providers: OpenRouter, OpenAI, Anthropic, Google Gemini, NVIDIA NIM, Groq, xAI, Mistral, Together AI, and Custom (any OpenAI-compatible server). Keys are stored in the Keychain.
- A per-provider Thinking setting (Auto, Off, Low, Medium, High, Max).
- Compound actions: `open_url`, `open_app`, `click_and_type`.
- `annotate` with normalized ring, arrow, box and freehand shapes, and labelled pills; Esc clears them.
- `explain_3d`: an interactive SceneKit explainer card.
- Push-to-talk on the global shortcut, with on-device speech recognition and a live level meter.
- Spoken replies through `AVSpeechSynthesizer`, with a choice of voice.
- Session memory: the last 8 tasks as text, reset after 15 minutes idle.
- Long-term `memory.json`, with a `remember` tool and a Memory pane in Settings.
- Per-turn latency logging in `~/Library/Logs/Glide/core.log`.
- Gemini failover to NVIDIA NIM on HTTP 429 or after 4 seconds without a response, when an NVIDIA key is set.

### Changed

- Screenshots are downscaled to 1280 px wide and sent as JPEG at quality 70.
- The default Gemini model is `gemini-3.5-flash-lite`, with minimal thinking.

### Fixed

- An empty or truncated model reply is no longer reported as "Done.".

[Unreleased]: https://github.com/heyglide/glide/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/heyglide/glide/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/heyglide/glide/releases/tag/v0.2.0
