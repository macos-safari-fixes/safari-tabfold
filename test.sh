#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -warnings-as-errors -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$tmp/Modules}" \
   Sources/{Outline,Access,Watcher}.swift Tests/main.swift -o "$tmp/check"
"$tmp/check"
