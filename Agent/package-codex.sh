#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
out="$PWD/build/AnyScribble-Codex.zip"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/AnyScribble-Codex.zip"; rmdir "$tmp"' EXIT
cd Agent
COPYFILE_DISABLE=1 /usr/bin/zip -q "$tmp/AnyScribble-Codex.zip" \
  "Codex/Install AnyScribble.command" Codex/LICENSE Codex/.agents/plugins/marketplace.json \
  Codex/plugins/anyscribble/plugin.json Codex/plugins/anyscribble/skills/listen/{SKILL.md,agents/openai.yaml,scripts/audio.py,scripts/pen.py}
mv "$tmp/AnyScribble-Codex.zip" "$out"
printf '%s\n' "$out"
