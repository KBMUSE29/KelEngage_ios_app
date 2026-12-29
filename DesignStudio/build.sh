#!/bin/zsh
# Builds Kel Engage Studio.app. Usage: DesignStudio/build.sh [--install]   (--install copies it to ~/Applications and opens it)
set -e
cd "${0:A:h}"
out=${STUDIO_OUT:-build}; app="$out/Kel Engage Studio.app"
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun swiftc -O -parse-as-library -swift-version 5 -default-isolation MainActor -target arm64-apple-macos26.0 Studio.swift -o "$app/Contents/MacOS/Studio"
cp -R web "$app/Contents/Resources/web"
[[ -f AppIcon.icns ]] && cp AppIcon.icns "$app/Contents/Resources/"
repo=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")   # The main checkout, also when built from a worktree.
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Kel Engage Studio</string>
<key>CFBundleIdentifier</key><string>com.lucidape.kelengage.studio</string>
<key>CFBundleExecutable</key><string>Studio</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -insert StudioRepo -string "$repo" "$app/Contents/Info.plist"   # Where Send to Claude works.
codesign --force --sign - "$app" 2>/dev/null
if [[ $1 == --install ]]; then
  mkdir -p ~/Applications
  rm -rf ~/"Applications/Kel Engage Studio.app"; cp -R "$app" ~/Applications/
  open ~/"Applications/Kel Engage Studio.app"
fi
echo "Built $app"
