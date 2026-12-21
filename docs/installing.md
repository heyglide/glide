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

1. Download `Glide-<version>-arm64.zip` from the [latest release](https://github.com/heyglide/glide/releases/latest).
2. Optionally check the download against the published checksum:
   ```bash
   shasum -a 256 -c Glide-<version>-arm64.zip.sha256
   ```
3. Unzip the file and move **Glide.app** to `/Applications`.

### Gatekeeper

Release builds are signed ad hoc and are not yet notarized, so macOS blocks the first launch. To open Glide anyway, either:

- Control-click **Glide.app**, choose **Open**, then click **Open** again; or
- open **System Settings → Privacy & Security** and click **Open Anyway** next to the Glide message.

To clear the quarantine flag from the command line instead:

```bash
xattr -dr com.apple.quarantine /Applications/Glide.app
```

## Nightly builds

The [nightly prerelease](https://github.com/heyglide/glide/releases/tag/nightly) is rebuilt every day from `main` whenever there are new commits. Nightlies are untested and may break. Do not use them for important work.

## Permissions

The onboarding screen walks you through each permission. You can change them later in **System Settings → Privacy & Security**.

| Permission | Required | Why |
|---|---|---|
| Screen Recording | Yes | To see the screen while a task runs |
| Accessibility | Yes | To click, type, and notice when you take over |
| Microphone | For voice | Push-to-talk |
| Speech Recognition | For voice | To turn speech into text, on device when supported |

After an update, macOS may treat the new build as a different app. If Glide says it can't see the screen or can't click, turn its permission off and on again.

## Uninstall

Quit Glide and move it to the Trash. To also remove its data, see [Privacy → Removing all data](privacy.md#removing-all-data).
