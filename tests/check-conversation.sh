#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/lf-chat.XXXXXXXX")"
trap 'rm -f "$work/chat"; rmdir "$work"' EXIT
/usr/bin/swiftc -D CARD_CHAT_CHECKS tests/conversation/main.swift \
  host/{PanelCore,TurnLayout,CardOrigin,Lightfield,CardDictation,CardConversation}.swift -o "$work/chat"
LIGHTFIELD_CARD_BRIDGE="$PWD/tests/conversation/fixture.py" "$work/chat"
