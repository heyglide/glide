#!/bin/bash
# Build dist/<name>.dmg, the drag-to-Applications installer, from build/Glide.app.
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:?usage: scripts/dmg.sh <name>}
test -d build/Glide.app || { echo "build/Glide.app not found: run ./build.sh first" >&2; exit 1; }
mkdir -p dist

# dmgbuild writes the window layout directly, so this needs no Finder scripting and works in CI.
venv=build/dmg-venv
test -x "$venv/bin/dmgbuild" || { python3 -m venv "$venv" && "$venv/bin/pip" install --quiet --disable-pip-version-check dmgbuild==1.6.5; }

swift scripts/dmg-background.swift build/dmg-background.png 1
swift scripts/dmg-background.swift build/dmg-background@2x.png 2
tiffutil -cathidpicheck build/dmg-background.png build/dmg-background@2x.png -out build/dmg-background.tiff 2>/dev/null
rm -f "dist/$name.dmg"
"$venv/bin/dmgbuild" -s scripts/dmg-settings.py Glide "dist/$name.dmg"
echo "dist/$name.dmg"
