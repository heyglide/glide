#!/bin/bash
# Print the CHANGELOG.md section for a version (without the heading).
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:?usage: scripts/release-notes.sh <version>}
notes=$(awk -v v="$version" '
  /^## \[/ { if (found) exit; if (index($0, "[" v "]")) { found = 1; next } }
  found { print }
' CHANGELOG.md)
if [ -z "${notes//[[:space:]]/}" ]; then
  echo "No CHANGELOG.md entry for $version." >&2
  exit 1
fi
printf '%s\n\n---\n\nNew here? Open the **.dmg** and drag Glide into Applications. Glide is not notarized, so if macOS blocks the first launch, open **System Settings → Privacy & Security** and click **Open Anyway**. See [Installing](https://github.com/heyglide/glide/blob/main/docs/installing.md).\n' "$notes"
