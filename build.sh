#!/bin/bash
# Builds "Live Earth.app" from Sources and Resources.
set -euo pipefail
cd "$(dirname "$0")"
A="build/Live Earth.app/Contents"
mkdir -p "$A/MacOS" "$A/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/*.swift -o "$A/MacOS/LiveEarth"
cp Resources/* "$A/Resources/"
cat > "$A/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.live-earth-wallpaper</string>
<key>CFBundleName</key><string>Live Earth</string>
<key>CFBundleExecutable</key><string>LiveEarth</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - "build/Live Earth.app"
