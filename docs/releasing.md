# Releasing

Glide uses [Semantic Versioning](https://semver.org) and [Conventional Commits](https://www.conventionalcommits.org). The app version lives in `shell/Info.plist` as `CFBundleShortVersionString`.

## Pipelines

| Workflow | Trigger | What it does |
|---|---|---|
| `ci.yml` | Push to `main`, pull requests | `cargo fmt --check`, `clippy -D warnings`, `cargo test`, a full app build with bundle and signature checks, plus `shellcheck` and `actionlint` |
| `pr-title.yml` | Pull requests | Requires the PR title to be a Conventional Commit |
| `nightly.yml` | Daily at 04:00 UTC, or manually | If `main` has changed, tests, builds and packages the app, then replaces the rolling `nightly` prerelease |
| `release.yml` | Pushing a `v*` tag, or manually | Checks the tag against `Info.plist`, runs the checks, builds the app, signs it ad hoc, zips it with `ditto`, publishes a GitHub Release with notes from `CHANGELOG.md`, then bumps the Homebrew cask |
| `audit.yml` | Weekly, and on dependency changes | Runs `cargo audit` against the RustSec advisory database |
| Dependabot | Weekly | Opens grouped update PRs for Cargo crates and GitHub Actions |

Release artifacts are `Glide-<version>-arm64.zip` and its `.sha256` checksum, built by `scripts/package.sh`.

## Cutting a release

1. Move the entries under `## [Unreleased]` in `CHANGELOG.md` into a new `## [x.y.z] - YYYY-MM-DD` section, and update the comparison links at the bottom.
2. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `shell/Info.plist`, and `version` in `core/Cargo.toml`.
3. Commit the change:
   ```bash
   git commit -am "chore(release): x.y.z"
   ```
4. Tag and push:
   ```bash
   git tag -a vx.y.z -m "Glide x.y.z"
   git push origin main vx.y.z
   ```
5. Watch the **Release** workflow. It fails without publishing if the tag and `Info.plist` disagree, or if `CHANGELOG.md` has no section for the version.

A tag with a suffix, such as `v0.3.0-beta.1`, is published as a prerelease.

## Homebrew cask

The cask is `Casks/glide.rb` in [heyglide/homebrew-tap](https://github.com/heyglide/homebrew-tap). This repository keeps the source copy in `packaging/homebrew/Casks/glide.rb`.

After each stable release, the `homebrew` job in `release.yml` sets `version` and `sha256` in the tap's cask and pushes the change. Prereleases are skipped. The job needs a repository secret:

| Secret | Value |
|---|---|
| `HOMEBREW_TAP_TOKEN` | A fine-grained personal access token with **Contents: Read and write** on `heyglide/homebrew-tap` only |

Without the secret the job prints a warning and skips the bump.

To set up the tap the first time, copy `packaging/homebrew/Casks/glide.rb` to `Casks/glide.rb` in `heyglide/homebrew-tap` and push it. The first release then fills in the real checksum.

## Signing and notarization

Builds are currently signed ad hoc (`codesign --sign -`). To ship Developer ID builds:

1. Add the certificate and the notarization credentials as repository secrets.
2. Replace the ad hoc signing step in `build.sh` with `codesign --options runtime --sign "Developer ID Application: …"`.
3. Add `xcrun notarytool submit --wait` and `xcrun stapler staple` steps to `release.yml` before packaging.
