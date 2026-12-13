#!/usr/bin/env bash
# Runs the iOS catalog's tests through the probe on the first available iPhone simulator (or
# the one given), so CI exercises the same path as the Tests panel. Snapshots are compared on
# the Mac; without goldens for the simulator's OS they report skipped.
# Usage: scripts/ios-test.sh [simulator-udid]
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
udid="${1:-$(xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
ios = sorted((r for r in devices if "iOS" in r), reverse=True)
print(next((d["udid"] for r in ios for d in devices[r] if d["name"].startswith("iPhone")), ""))
')}"
if [ -z "$udid" ]; then
  echo "FAIL: no available iPhone simulator" >&2
  exit 1
fi
mise exec -- xcodegen generate --spec Samples/DesignSystem/iOS/project.yml >/dev/null
swift run uilens test --project Samples/DesignSystem/iOS/DesignSystemCatalogiOS.xcodeproj \
  --scheme DesignSystemCatalogiOS --simulator "$udid" --state-dir .uilens/ios
