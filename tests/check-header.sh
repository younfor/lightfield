#!/bin/bash
# Run the real native panel with synthetic documents, no user content.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/lf-header.XXXXXXXX")"
trap 'rm -f "$work/main.swift" "$work/check"; rmdir "$work"' EXIT
cp tests/LightfieldHeader.swift "$work/main.swift"
/usr/bin/swiftc "$work/main.swift" host/{PanelCore,MarkdownRenderer,OverlayCanvas,NotesWindow,Captions,TurnLayout,CardOrigin,Lightfield}.swift -o "$work/check"
"$work/check"
