#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "Running TrackpadGesturesTests (Core logic, recognizer, storage)..."
swift run --package-path "$ROOT_DIR" TrackpadGesturesTests

echo "Verifying TrackpadGesturesApp builds with Command Line Tools..."
swift build --package-path "$ROOT_DIR" --product TrackpadGestures
