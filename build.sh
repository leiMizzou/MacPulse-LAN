#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
out=${1:-"$root/build"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
app="$out/M5 资源浮窗.app"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
stage="$tmp/M5 资源浮窗.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
cd "$root"
sdk=$(xcrun --sdk macosx --show-sdk-path)
for arch in arm64 x86_64; do
    target="$arch-apple-macos14.0"
    xcrun clang -O2 -target "$target" -isysroot "$sdk" -c Transport.c -o "$tmp/$arch.o"
    xcrun swiftc -sdk "$sdk" -import-objc-header Transport.h "$tmp/$arch.o" -lcurl -O -swift-version 5 -target "$target" \
        Localization.swift Monitor.swift Appearance.swift Window.swift Board.swift LocalFeed.swift LANIdentity.swift Peer.swift MenuCheck.swift Main.swift \
        -o "$tmp/$arch"
done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$stage/Contents/MacOS/M5PulseFloat"
cp Info.plist "$stage/Contents/Info.plist"
cp LICENSE "$stage/Contents/Resources/LICENSE"
ditto Resources "$stage/Contents/Resources"
sensor=${MACMON_BIN:-$(command -v macmon || true)}
if [[ -n "$sensor" ]]; then
    [[ -x "$sensor" ]] && lipo -verify_arch arm64 "$sensor" || { echo 'MACMON_BIN must name an executable arm64 macmon binary.' >&2; exit 1; }
    mkdir -p "$stage/Contents/Helpers"
    install -m 755 "$sensor" "$stage/Contents/Helpers/macmon"
    codesign --force --sign - --identifier local.macpulse.sensor "$stage/Contents/Helpers/macmon"
    cp Host/LICENSE-macmon "$stage/Contents/Resources/"
else
    echo 'Building without the optional macmon sensors. See README.md to enable power, temperature and fan readings.'
fi
codesign --force --sign - --identifier local.macpulse.float "$stage"
codesign --verify --deep --strict "$stage"
# Replace only a previous build of this app; preserve it if installation fails.
if [[ -e "$app" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)" != 'local.macpulse.float' ]]; then
    echo "Another item already exists at $app." >&2; exit 1
fi
replace=$(mktemp -d "$out/.macpulse-build.XXXXXXXX")
trap 'rm -rf "$tmp"; if [[ -d "$replace/previous.app" && ! -e "$app" ]]; then mv "$replace/previous.app" "$app"; fi; rm -rf "$replace"' EXIT
ditto "$stage" "$replace/new.app"
codesign --verify --deep --strict "$replace/new.app"
if [[ -d "$app" ]]; then mv "$app" "$replace/previous.app"; fi
mv "$replace/new.app" "$app"
echo "$app"
