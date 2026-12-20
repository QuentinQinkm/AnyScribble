#!/bin/bash
# Pass a fresh directory for the synthetic WAV, two keys and private answer file.
set -eu
cd "$(dirname "$0")/.."
mkdir -p "$1"
out=$(cd "$1" && pwd)
swiftc -suppress-warnings -parse-as-library Shared/{Ink,Link,Moments,AgentSignal}.swift Mac/{TakeReport,ChatQueue}.swift Tests/PluginTake.swift -o "$out/generate"
cd "$out"
index=first
if (( RANDOM % 2 )); then index=second; fi
/usr/bin/say -r 155 -o sample.aiff "This is an Any Scribble plugin test. Look only at the $index sketch. Which label does the red arrow point to? Also tell me if that arrow points left or right. Do not change anything."
/usr/bin/afconvert -f WAVE -d LEI16@24000 -c 1 sample.aiff sample.wav
python3 - <<'PY'
import wave
with wave.open("sample.wav") as source, wave.open("voice.wav","wb") as target:
    target.setparams(source.getparams())
    target.writeframes(source.readframes(source.getnframes()))
PY
./generate "$(uuidgen)" voice.wav "$index" "$out/Library/Application Support/AnyScribble/Takes"
