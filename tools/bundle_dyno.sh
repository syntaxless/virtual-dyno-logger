#!/bin/sh
# Copies the Virtual Dyno page into the app (App/Resources/Dyno), which the Dyno tab shows offline.
# Usage: tools/bundle_dyno.sh /path/to/virtual-dyno   (a checkout of syntaxless/virtual-dyno at the version to ship)
# Run it before each release so the app carries the newest dyno, then commit App/Resources/Dyno.
set -eu
SRC=${1:?path to a virtual-dyno checkout}
DEST="$(dirname "$0")/../App/Resources/Dyno"
grep -q 'window.dynoRun' "$SRC/index.html" || { echo "That dyno has no dynoRun() bridge for the app"; exit 1; }
rm -rf "$DEST"
mkdir -p "$DEST/fonts"
cp "$SRC/index.html" "$DEST/index.html"
cp "$SRC/fonts/vt323-latin-400-normal.woff2" "$SRC/fonts/OFL.txt" "$DEST/fonts/"
echo "Bundled dyno $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo '(not a git checkout)') into $DEST"
git -C "$SRC" rev-parse HEAD > "$DEST/VERSION" 2>/dev/null || true
