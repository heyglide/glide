# Contributing to Glide

Thank you for helping improve Glide. This guide covers setup, conventions and the review process.

## Development setup

**Prerequisites**

- macOS 26 or later on Apple silicon
- Xcode 26 or later (for the Swift 6 toolchain and the macOS 26 SDK)
- Rust stable, with `rustfmt` and `clippy` (`rustup component add rustfmt clippy`)

**Build and run**

```bash
./build.sh debug      # or ./build.sh for a release build
open build/Glide.app
```

`build.sh` builds the Rust core as a static library, builds the Swift shell against it, assembles `build/Glide.app`, renders the icon and signs the app ad hoc.

macOS ties permissions such as Screen Recording and Accessibility to the app's code signature. An ad hoc signature changes on every rebuild, so you may need to turn these permissions off and on again in System Settings after a rebuild.

**Logs**

The core writes per-turn timing and errors to `~/Library/Logs/Glide/core.log`. Request bodies, screenshots and keys are never logged.

## Checks

Run these before you open a pull request. CI runs the same checks.

```bash
cd core
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test
cd .. && ./build.sh debug
```

## Commit messages

Glide follows [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/). Pull requests are squash-merged, and CI checks the PR title.

```
<type>(<optional scope>): <summary in the imperative, lower case, no period>
```

| Type | Use for |
|---|---|
| `feat` | A user-facing feature |
| `fix` | A bug fix |
| `perf` | A performance improvement |
| `refactor` | A code change that adds no feature and fixes no bug |
| `docs` | Documentation only |
| `style` | Formatting only |
| `test` | Tests only |
| `build` | The build system, packaging or dependencies |
| `ci` | CI configuration |
| `chore` | Maintenance |
| `revert` | Reverting an earlier commit |

Common scopes are `core`, `shell`, `agent`, `providers`, `voice`, `memory`, `overlay`, `settings`, `deps` and `release`. Mark a breaking change with `!` (for example `feat(core)!: …`) and explain it in a `BREAKING CHANGE:` footer.

## Pull requests

- Keep each pull request to one logical change.
- Add or update tests for new logic in `core/`.
- Update the docs and the `Unreleased` section of [CHANGELOG.md](CHANGELOG.md) when behaviour changes.
- For UI changes, include before and after screenshots.
- Never commit API keys, screenshots of private data, or files from `~/Library/Application Support/Glide`.

## Code style

- **Rust:** `rustfmt` with the repository's `rustfmt.toml`, and clippy with no warnings. Prefer the standard library and existing crates over new dependencies.
- **Swift:** follow the style of the surrounding code. UI is SwiftUI hosted in AppKit windows, and shared state lives in `AppModel`.
- Comment the *why*, not the *what*.

## Reporting bugs and requesting features

Use the [issue templates](https://github.com/kebabmario/glide/issues/new/choose). For bugs, include your macOS version, your provider and model, and the relevant lines from `core.log`. Remove anything private from the log lines first.
