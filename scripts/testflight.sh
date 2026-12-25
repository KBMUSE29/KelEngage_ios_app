#!/bin/bash
# Archives the iPhone app (with the watch app) and uploads it to TestFlight, signed in with an App Store Connect API key,
# so Xcode needs no account. Ask Kel before running it. First raise CURRENT_PROJECT_VERSION and update TestFlight/.
#   scripts/testflight.sh --check   only checks that everything is ready; builds and uploads nothing
# The key stays outside this public repo: ~/.appstoreconnect/kelengage.env (ASC_KEY_ID, ASC_ISSUER_ID) and
# ~/.appstoreconnect/private_keys/AuthKey_<id>.p8. Never copy either here.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "testflight: $1" >&2; exit 1; }

env_file=~/.appstoreconnect/kelengage.env
[ -f "$env_file" ] || fail "missing $env_file"
source "$env_file"
key=~/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID:?}.p8
[ -f "$key" ] || fail "missing $key"
: "${ASC_ISSUER_ID:?}"

[ -z "$(git status --porcelain)" ] || fail "commit your changes first, so the build matches a commit"
builds=$(grep -o '"CURRENT_PROJECT_VERSION": "[0-9]*"' KelEngage_ios_app.xcodeproj/project.xcproj | grep -o '[0-9]*' | sort -u)
[ "$(echo "$builds" | wc -l)" -eq 1 ] || fail "targets have different build numbers: $(echo $builds)"
grep -q "^New in build $builds:" TestFlight/WhatToTest.en-US.txt || fail "TestFlight/WhatToTest.en-US.txt has no 'New in build $builds:'"
echo "Ready: build $builds from $(git rev-parse --short HEAD)"
[ "${1:-}" = "--check" ] && exit 0

scripts/rules-bundle.sh
out=$(mktemp -d)
archive=~/Library/Developer/Xcode/Archives/$(date +%F)/KelEngage-$builds.xcarchive
[ ! -e "$archive" ] || fail "$archive is already there"
auth=(-allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
cat > "$out/export.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>teamID</key><string>G2AZVQUD29</string>
</dict></plist>
PLIST
echo "Archiving (log: $out/archive.log)"
xcodebuild -project KelEngage_ios_app.xcodeproj -scheme KelEngage_ios_app -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" "${auth[@]}" archive > "$out/archive.log" 2>&1 \
  || { grep "error:" "$out/archive.log" | head; fail "archive failed"; }
echo "Uploading (log: $out/upload.log)"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$out/export.plist" -exportPath "$out/export" \
  "${auth[@]}" > "$out/upload.log" 2>&1 || { tail -5 "$out/upload.log"; fail "upload failed"; }
echo "Uploaded build $builds; Apple is processing it."
