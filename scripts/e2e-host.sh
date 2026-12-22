#!/usr/bin/env bash
# End-to-end check of the preview host: builds the sample's host on its own, starts it the way UILens
# Desktop does, and drives it over the real socket: a SwiftUI and an AppKit story, args, the window,
# stills, a kill and a second start.
# Usage: scripts/e2e-host.sh [evidence-dir]   (evidence-dir gets the stills)
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
stories="$repo/Samples/DesignSystem/Stories"

swift build -j 4 --package-path "$stories" --product DesignSystemPreview
export UILENS_E2E_HOST="$(swift build --package-path "$stories" --show-bin-path)/DesignSystemPreview"
if [ -n "${1:-}" ]; then
  mkdir -p "$1"
  export UILENS_E2E_EVIDENCE="$(cd "$1" && pwd)"
fi
swift test -j 4 --package-path "$repo" --filter HostEndToEndTests
