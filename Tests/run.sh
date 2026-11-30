#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
xcrun clang -O2 -c Transport.c -o "$tmp/transport.o"
xcrun swiftc -swift-version 5 -import-objc-header Transport.h "$tmp/transport.o" -lcurl \
    Monitor.swift Appearance.swift Window.swift LocalFeed.swift LANIdentity.swift Peer.swift MenuCheck.swift Tests/LAN.swift -o "$tmp/lan-test"
"$tmp/lan-test"
