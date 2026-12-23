#!/bin/sh
# Makes Engage web's rules bundle for the iPhone (KBMUSE29/KelEngage `node tools/ios-rules.js`, IPHONE_PLAN §9.4) in
# KelEngage_ios_app/Store/Rules: engage-rules.js (NA and KH for JavaScriptCore), engage-rules.json (commit, schema
# version, sha256) and engage-rules-vectors.json (made-up test calls the app's tests replay). KelEngage is private, so
# these files are never committed here (.gitignore). Run after the rules change, before building.
set -eu
src="${KELENGAGE_REPO:-$HOME/Documents/repos/KelEngage}"
out="$(cd "$(dirname "$0")/.." && pwd)/KelEngage_ios_app/Store/Rules"
mkdir -p "$out"
cd "$src"
[ -d node_modules/esbuild ] || npm ci --silent
node tools/ios-rules.js "$out"
cat "$out/engage-rules.json"; echo
