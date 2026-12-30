#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/lf-living.XXXXXXXX")"
trap 'rm -f "$work/check"; rmdir "$work"' EXIT
/usr/bin/swiftc tests/living/main.swift host/{PanelCore,TurnLayout,CardOrigin,Lightfield}.swift -o "$work/check"
"$work/check"
