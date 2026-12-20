#!/bin/bash
# Requires the matching Debug build on the iPad. Ends the running session.
set -euo pipefail
cd "$(dirname "$0")/.."
device="${1:?Pass the iPad identifier from xcrun devicectl list devices}"
app=${ANYSCRIBBLE_BUNDLE_PREFIX:-com.quentinqin.anyscribble}.pad
dir="$(mktemp -d)"
cleanup() {
    if [ -n "${proc:-}" ]; then kill "$proc" 2>/dev/null || true; fi
    rm -f "$dir/key" "$dir/probe"
    rmdir "$dir"
    if [ -n "${launched:-}" ]; then
        xcrun devicectl device process launch --device "$device" --terminate-existing --timeout 20 "$app"
    fi
}
trap cleanup EXIT
swiftc -O Shared/{Stream,Ink,Link}.swift Mac/{Capture,VideoEncoder,CursorStream}.swift Tests/StreamProbe.swift -o "$dir/probe"
"$dir/probe" "$dir/key" &
proc=$!
for i in {1..50}; do if [ -s "$dir/key" ]; then break; fi; sleep 0.1; done
test -s "$dir/key"
xcrun devicectl device process launch --device "$device" --terminate-existing --timeout 20 "$app" -- --stream-probe "$(cat "$dir/key")"
launched=yes
wait "$proc"
proc=
