#!/bin/bash
# No devices, screen capture, microphone or agent accounts required.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/checks
check() {
    local name=$1
    shift
    swiftc "$@" "Tests/$name.swift" -o "build/checks/$name"
    "build/checks/$name"
}
check Mapping Shared/Ink.swift
check ZoomCheck Shared/{Ink,Stream}.swift
check LinkCheck Shared/Link.swift
build/checks/LinkCheck --wrong-code
python3 Tests/StrokePathsCheck.py
