#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/lf-overflow.XXXXXXXX")"
trap 'rm -f "$work/main.swift" "$work/check"; rmdir "$work"' EXIT
cp tests/LightfieldOverflow.swift "$work/main.swift"
/usr/bin/swiftc "$work/main.swift" host/{PanelCore,TurnLayout,CardOrigin,Lightfield}.swift -o "$work/check"
"$work/check"
