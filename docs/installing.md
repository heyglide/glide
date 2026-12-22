# Installing Glide

## Requirements

- macOS 26 or later
- A Mac with Apple silicon

## Homebrew

```bash
brew install --cask heyglide/tap/glide
```

The cask lives in [heyglide/homebrew-tap](https://github.com/heyglide/homebrew-tap). It installs the latest stable release, then removes the `com.apple.quarantine` flag from **Glide.app** so the ad hoc signed build opens without a Gatekeeper prompt. Upgrade with `brew upgrade --cask glide`. Remove the app with `brew uninstall --cask glide`, or remove the app and its data with `brew uninstall --zap --cask glide`.

## Stable releases

1. Download `Glide-<version>-arm64.dmg` from the [latest release](https://github.com/heyglide/glide/releases/latest).
2. Open it and drag **Glide** into **Applications**.

The same app is available as `Glide-<version>-arm64.zip`, with a checksum: `shasum -a 256 -c Glide-<version>-arm64.zip.sha256`.

### Gatekeeper

Release builds are signed ad hoc and are not yet notarized, so macOS blocks the first launch. To open Glide anyway, open **System Settings → Privacy & Security** and click **Open Anyway** next to the Glide message.

To clear the quarantine flag from the command line instead:

```bash
xattr -dr com.apple.quarantine /Applications/Glide.app
```

## Updates

Glide checks for a new version every 2 hours and shows what changed. **Install Update** downloads it, checks its signature, replaces the app and reopens it. **Later** asks again at the next check, and **Skip This Version** waits for the one after. To check now, choose **Check for Updates…** in the menu bar menu or in **Settings → About**, where you can also turn automatic checks off.

Glide must be in `/Applications` (or another folder you can write to), not opened from the disk image. Versions up to 0.2.0 have no updater: install the next version by hand once.

## Nightly builds

The [nightly prerelease](https://github.com/heyglide/glide/releases/tag/nightly) is rebuilt every day from `main` whenever there are new commits. Nightlies are untested and may break. Do not use them for important work.

## Permissions

Setup asks for Accessibility and Screen Recording. Glide asks for the other two the first time you use voice. You can change them later in **System Settings → Privacy & Security**.

| Permission | Required | Why |
|---|---|---|
| Screen Recording | Yes | To see the screen while a task runs |
| Accessibility | Yes | To click, type, and notice when you take over |
| Microphone | For voice | Push-to-talk |
| Speech Recognition | For voice | To turn speech into text, on device when supported |

After an update, macOS may treat the new build as a different app. If Glide says it can't see the screen or can't click, turn its permission off and on again.

## Uninstall

Quit Glide and move it to the Trash. To also remove its data, see [Privacy → Removing all data](privacy.md#removing-all-data).
