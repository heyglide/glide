<div align="center">

<img src="assets/icon.png" width="128" height="128" alt="Glide app icon">

# Glide

**Your Mac, on autopilot, or right beside you.**

Glide reads your screen, then clicks, types and navigates for you. Or it draws on the screen to show you how.

[![CI](https://github.com/heyglide/glide/actions/workflows/ci.yml/badge.svg)](https://github.com/heyglide/glide/actions/workflows/ci.yml)
[![Nightly](https://github.com/heyglide/glide/actions/workflows/nightly.yml/badge.svg)](https://github.com/heyglide/glide/releases/tag/nightly)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-lightgrey.svg)

[Download](https://github.com/heyglide/glide/releases/latest) · [Install](docs/installing.md) · [Architecture](docs/architecture.md) · [Providers](docs/providers.md) · [Privacy](docs/privacy.md) · [Contributing](CONTRIBUTING.md)

</div>

---

## Overview

Glide is a native macOS agent. It has a Rust core and a Swift/AppKit shell, and the UI uses Liquid Glass. Press **⌃Space** and say or type what you want. Glide takes a screenshot, asks the AI model you configured, and then does one of three things:

- **Do:** it acts, with its own visible cursor.
- **Guide:** it annotates the screen to show you how.
- **Explain:** it answers, out loud if you like.

Glide brings no AI of its own. It runs on your account with any supported provider, or on a local model.

## Features

| | |
|---|---|
| **Compound actions** | `open_url`, `open_app` and `click_and_type` finish common tasks in a turn or two. |
| **Screen drawing** | Rings, arrows, boxes and freehand marks with labels, on a click-through overlay. They fade on their own; **Esc** clears them. |
| **3D explainers** | A floating SceneKit card you can rotate and zoom, for spatial and conceptual questions. |
| **Two-way voice** | Hold **⌃Space** to talk. Speech recognition runs on device. Replies are spoken with the system voice you choose. |
| **Memory** | Remembers the last 4 tasks of the session (as text only), plus facts you ask it to keep in `memory.json`. You can view and edit them in Settings. |
| **You stay in control** | Move the mouse or type to take over. **Esc** twice stops a task. Sending, buying, posting and deleting wait for your **Allow**. |
| **Bring your own model** | OpenRouter, OpenAI, Anthropic, Google Gemini, NVIDIA NIM, Groq, xAI, Mistral, Together AI, or any OpenAI-compatible server (Ollama, LM Studio, vLLM, llama.cpp). |

## Requirements

- macOS 26 or later, Apple silicon
- A ChatGPT plan, an API key for a [supported provider](docs/providers.md), or a local OpenAI-compatible server

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask heyglide/tap/glide
```

Homebrew clears the quarantine flag after installing, so Glide opens without a Gatekeeper prompt. Upgrade with `brew upgrade --cask glide`.

Or download the latest `Glide-<version>-arm64.zip` from [Releases](https://github.com/heyglide/glide/releases/latest), unzip it, and move **Glide.app** to `/Applications`.

Builds are currently signed ad hoc and are not notarized. If you install from the zip, Control-click Glide.app on first launch and choose **Open**. See [Installing](docs/installing.md) for permissions and nightly builds.

## Usage

| Action | Shortcut |
|---|---|
| Show or hide Glide | Tap **⌃Space** (configurable) |
| Push to talk | Hold **⌃Space**, release to send |
| Voice on or off in the bar | **⌘D** |
| Allow or cancel a sensitive step | **↩** / **Esc** |
| Clear drawings, stop speech | **Esc** |
| Stop a task | **Esc** twice, or **Stop** |
| Take over | Move the mouse or type. Glide resumes when you stop. |

## Build from source

```bash
git clone https://github.com/heyglide/glide.git
cd glide
./build.sh            # release build into build/Glide.app
open build/Glide.app
```

You need Rust (stable) and Xcode 26 or later. See [CONTRIBUTING.md](CONTRIBUTING.md) for the development workflow.

## Project layout

```
core/     Rust static library: agent loop, AI providers, input control, settings, Keychain, memory
shell/    Swift package: AppKit and SwiftUI panel, overlay, settings, voice, screen capture
assets/   App icon and menu bar glyph (SVG)
scripts/  Icon rendering, packaging, release notes
docs/     Architecture, providers, privacy, installing, releasing
```

## Documentation

- [Installing](docs/installing.md): download, Gatekeeper, permissions, nightlies
- [Architecture](docs/architecture.md): how the core, shell and agent loop fit together
- [Providers](docs/providers.md): endpoints, default models, thinking settings, failover
- [Privacy and data](docs/privacy.md): what leaves your Mac, and what stays
- [Releasing](docs/releasing.md): versioning, tags, CI pipelines

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md) first. Report security issues privately as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). Provider logos come from [lobe-icons](https://github.com/lobehub/lobe-icons) (MIT) and are trademarks of their owners.
