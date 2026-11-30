#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
xcrun clang -O2 -c Transport.c -o "$tmp/transport.o"
xcrun swiftc -swift-version 5 -import-objc-header Transport.h "$tmp/transport.o" -lcurl \
    Localization.swift Monitor.swift Appearance.swift Window.swift LocalFeed.swift LANIdentity.swift Peer.swift MenuCheck.swift Tests/LAN.swift -o "$tmp/lan-test"
"$tmp/lan-test"
app="$tmp/LocalizationTests.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
ditto Resources "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.macpulse.localization-tests</string>
<key>CFBundleExecutable</key><string>LocalizationTests</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 Localization.swift Tests/LocalizationTests.swift -o "$app/Contents/MacOS/LocalizationTests"
"$app/Contents/MacOS/LocalizationTests"
