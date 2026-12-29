#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="build/Lightfield.app/Contents"
mkdir -p "$app"/{MacOS,Resources}
cp Info.plist "$app/"
cp stage.html "$app/Resources/"
swiftc -module-cache-path "${TMPDIR:-/tmp}/lightfield-swift" -O main.swift -o "$app/MacOS/Lightfield"
codesign --force --sign - "$app/.."
codesign --verify --strict "$app/.."
