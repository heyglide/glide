# Releasing

Glide uses [Semantic Versioning](https://semver.org) and [Conventional Commits](https://www.conventionalcommits.org). The app version lives in `shell/Info.plist` as `CFBundleShortVersionString`.

## Pipelines

| Workflow | Trigger | What it does |
|---|---|---|
| `ci.yml` | Push to `main`, pull requests | `cargo fmt --check`, `clippy -D warnings`, `cargo test`, a full app build with bundle and signature checks, plus `shellcheck` and `actionlint` |
| `pr-title.yml` | Pull requests | Requires the PR title to be a Conventional Commit |
| `nightly.yml` | Daily at 04:00 UTC, or manually | If `main` has changed, tests, builds and packages the app, then replaces the rolling `nightly` prerelease |
| `release.yml` | Pushing a `v*` tag, or manually | Checks the tag against `Info.plist`, runs the checks, builds the app, signs it ad hoc, builds the zip, the disk image and the signed update feed, publishes a GitHub Release with notes from `CHANGELOG.md`, then bumps the Homebrew cask |
| `audit.yml` | Weekly, and on dependency changes | Runs `cargo audit` against the RustSec advisory database |
| Dependabot | Weekly | Opens grouped update PRs for Cargo crates and GitHub Actions |

A release contains:

- `Glide-<version>-arm64.dmg`: the installer people download, built by `scripts/dmg.sh`
- `Glide-<version>-arm64.zip` and its `.sha256`: used by Homebrew and by in-app updates, built by `scripts/package.sh`
- `appcast.xml`: the signed update feed, built by `scripts/appcast.sh`

## Cutting a release

1. Move the entries under `## [Unreleased]` in `CHANGELOG.md` into a new `## [x.y.z] - YYYY-MM-DD` section, and update the comparison links at the bottom.
2. In `shell/Info.plist`, set `CFBundleShortVersionString` to the version and raise `CFBundleVersion` by 1 (updates compare this number, and the workflow stops if it isn't higher), and `version` in `core/Cargo.toml`.
3. Commit the change:
   ```bash
   git commit -am "chore(release): x.y.z"
   ```
4. Tag and push:
   ```bash
   git tag -a vx.y.z -m "Glide x.y.z"
   git push origin main vx.y.z
   ```
5. Watch the **Release** workflow. It fails without publishing if the tag and `Info.plist` disagree, if `CHANGELOG.md` has no section for the version, or if update signing isn't set up.

A tag with a suffix, such as `v0.3.0-beta.1`, is published as a prerelease.

## In-app updates

Installed copies read `https://github.com/heyglide/glide/releases/latest/download/appcast.xml` every 2 hours, using [Sparkle](https://sparkle-project.org). GitHub always points that address at the newest stable release, so there is no feed to host or commit.

### Once: create the signing key

1. Download Sparkle's tools, then create the key pair. The private key is saved in your login Keychain, and the public key is printed:
   ```bash
   cd shell && swift package resolve
   ```
   ```bash
   ./.build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```
2. In `shell/Info.plist`, replace `REPLACE_WITH_PUBLIC_KEY` under `SUPublicEDKey` with the printed public key, and commit it.
3. Export the private key to a file, add its contents as the repository secret `SPARKLE_PRIVATE_KEY` (**Settings → Secrets and variables → Actions**), then delete the file:
   ```bash
   ./.build/artifacts/sparkle/Sparkle/bin/generate_keys -x ~/Desktop/glide-sparkle-key
   ```

Back up the private key in a password manager, and never commit it. If it is lost, installed copies reject every later update, and everyone has to download Glide again. Anyone who has it and can edit a release can ship code to every user.

### Every release

`release.yml` does this. To do it by hand:

```bash
./build.sh release
```
```bash
./scripts/package.sh Glide-x.y.z-arm64
```
```bash
./scripts/dmg.sh Glide-x.y.z-arm64
```
```bash
./scripts/appcast.sh x.y.z
```

`appcast.sh` runs Sparkle's `generate_appcast`, which signs the zip and embeds the `CHANGELOG.md` section as the release notes. Upload everything in `dist/` to the GitHub release. The signature covers that exact zip: if you rebuild one, upload both.

Every stable release must include `appcast.xml`. Without it, the feed address returns 404 and update checks fail until the next release.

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
2. Replace `codesign --force --sign -` in `build.sh` with `codesign --options runtime --sign "Developer ID Application: …"`.
3. Add `xcrun notarytool submit --wait` and `xcrun stapler staple` steps to `release.yml` before packaging.

Until then, macOS treats each update as a new app and can drop its Accessibility and Screen Recording permissions. After an update, Glide says so and offers a button to allow them again. A Developer ID keeps the permissions across updates.
