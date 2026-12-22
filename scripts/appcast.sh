#!/bin/bash
# Write dist/appcast.xml, the signed update feed, for the release zip dist/Glide-<version>-arm64.zip.
# Signs with SPARKLE_PRIVATE_KEY when set (CI), otherwise with the key generate_keys put in your Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:?usage: scripts/appcast.sh <version>}
zip="dist/Glide-$version-arm64.zip"
repo=https://github.com/heyglide/glide
plist() { /usr/libexec/PlistBuddy -c "Print $1" shell/Info.plist; }

test -f "$zip" || { echo "$zip not found: run scripts/package.sh first" >&2; exit 1; }
if [ "$(plist SUPublicEDKey)" = REPLACE_WITH_PUBLIC_KEY ]; then
  echo "Set SUPublicEDKey in shell/Info.plist first: see docs/releasing.md" >&2; exit 1
fi

# Sparkle compares CFBundleVersion, so a release that doesn't raise it would never be offered.
build=$(plist CFBundleVersion)
code=$(curl -sSL -o build/live-appcast.xml -w '%{http_code}' "$repo/releases/latest/download/appcast.xml")
case $code in
  200)
    live=$(sed -n 's:.*<sparkle\:version>\([0-9]*\)</sparkle\:version>.*:\1:p' build/live-appcast.xml | head -1)
    live_name=$(sed -n 's:.*<sparkle\:shortVersionString>\(.*\)</sparkle\:shortVersionString>.*:\1:p' build/live-appcast.xml | head -1)
    if [ "$live_name" != "$version" ] && [ "$build" -le "${live:?no version in the live appcast}" ]; then
      echo "CFBundleVersion $build must be higher than the released $live" >&2; exit 1
    fi ;;
  404) echo "No appcast published yet: this is the first one." ;;
  *) echo "Could not read the live appcast (HTTP $code)" >&2; exit 1 ;;
esac

feed=build/appcast
rm -rf "$feed" && mkdir -p "$feed"
cp "$zip" "$feed/"
# The notes shown in the update window, without the footer meant for GitHub.
./scripts/release-notes.sh "$version" | sed '/^---$/,$d' > "$feed/Glide-$version-arm64.md"

args=(--download-url-prefix "$repo/releases/download/v$version/" --link "$repo/releases/tag/v$version" --embed-release-notes --maximum-deltas 0 "$feed")
tool=shell/.build/artifacts/sparkle/Sparkle/bin/generate_appcast
if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  printf '%s' "$SPARKLE_PRIVATE_KEY" | "$tool" --ed-key-file - "${args[@]}"
else
  "$tool" "${args[@]}"
fi
grep -q 'sparkle:edSignature=' "$feed/appcast.xml" || { echo "The appcast is not signed: is the private key the pair of SUPublicEDKey?" >&2; exit 1; }
cp "$feed/appcast.xml" dist/appcast.xml
echo dist/appcast.xml
