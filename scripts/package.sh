#!/bin/bash
# Zip build/Glide.app into dist/<name>.zip with a SHA-256 checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:?usage: scripts/package.sh <name>}
test -d build/Glide.app || { echo "build/Glide.app not found: run ./build.sh first" >&2; exit 1; }
rm -rf dist && mkdir -p dist
ditto -c -k --sequesterRsrc --keepParent build/Glide.app "dist/$name.zip"
(cd dist && shasum -a 256 "$name.zip" > "$name.zip.sha256")
echo "dist/$name.zip"
