#!/usr/bin/env bash
# End-to-end check of Mode B on a temporary copy of the repository (the real sources are never
# edited): first build and launch, an edit to a component relaunches the host at the same story,
# a syntax error is reported with file:line while the host keeps running, and the fix recovers.
# Usage: scripts/e2e-reload.sh [evidence-dir]   (evidence-dir gets before/after PNGs)
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
evidence="${1:-}"
work="$(mktemp -d)/uilens"
state="$work/.uilens"
story="design-system/card--default"
card="$work/Samples/DesignSystem/Kit/Sources/DesignSystemKit/SwiftUI/DSCard.swift"

echo "Copying the repository to $work"
rsync -a --exclude .build --exclude .git --exclude .uilens --exclude DerivedData --exclude '*.xcodeproj' "$repo/" "$work/"
swift build --package-path "$repo" --product uilens >/dev/null
uilens="$(swift build --package-path "$repo" --show-bin-path)/uilens"

mkdir -p "$state"
printf '{"selected":"%s"}\n' "$story" > "$state/manager.json"

"$uilens" watch --package "$work/Samples/DesignSystem/Stories" --product DesignSystemCatalog \
  --root "$work/Samples/DesignSystem/Kit/Sources" --root "$work/Samples/DesignSystem/Stories/Sources" \
  --state-dir "$state" > "$work/watch.log" 2>&1 &
watcher=$!
cleanup() { kill -INT "$watcher" 2>/dev/null || true; wait "$watcher" 2>/dev/null || true; }
trap cleanup EXIT

field() { python3 -c "import json,sys; d=json.load(open('$state/status.json')); print(d.get('$1') if d.get('$1') is not None else '')" 2>/dev/null || true; }
# Waits until status.json reaches a generation and phase.
wait_for() {
  local generation="$1" phase="$2" limit="${3:-600}"
  for ((i = 0; i < limit * 2; i++)); do
    if [ "$(field generation)" = "$generation" ] && [ "$(field phase)" = "$phase" ]; then return 0; fi
    sleep 0.5
  done
  echo "FAIL: no generation $generation $phase; status: $(cat "$state/status.json" 2>/dev/null)" >&2
  tail -30 "$work/watch.log" >&2
  exit 1
}
snapshot() {
  [ -n "$evidence" ] || return 0
  local bin; bin="$(swift build --package-path "$work/Samples/DesignSystem/Stories" --show-bin-path)/DesignSystemCatalog"
  local snap; snap="$(mktemp -d)"
  printf '{"selected":"%s"}\n' "$story" > "$snap/manager.json"
  # The watcher's status file, so a failed build shows its stale banner in the picture.
  "$bin" --state-dir "$snap" --status "$state/status.json" --snapshot "$evidence/$1" >/dev/null
}

echo "1. First build (cold) and launch"
wait_for 1 succeeded 900
pid1="$(field hostPID)"
kill -0 "$pid1"
echo "   host pid $pid1, first build $(field firstBuildMillis) ms"
snapshot t4-before.png

echo "2. Edit DSCard.swift: the title becomes uppercase"
sed -i '' 's/Text(title).font(DSTokens.titleFont)/Text(title.uppercased()).font(DSTokens.titleFont)/' "$card"
wait_for 2 succeeded
pid2="$(field hostPID)"
[ "$pid2" != "$pid1" ] || { echo "FAIL: the host was not relaunched" >&2; exit 1; }
for ((i = 0; i < 40; i++)); do grep -q "change-to-preview" "$state/timings.jsonl" 2>/dev/null && break; sleep 0.5; done
python3 - "$state/timings.jsonl" "$story" <<'PY' || { echo "FAIL: no change-to-preview timing for $story" >&2; cat "$state/timings.jsonl" >&2; exit 1; }
import json, sys
lines = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
hit = [l for l in lines if l["kind"] == "change-to-preview" and l.get("story") == sys.argv[2]]
assert hit
print(f"   change to preview {hit[-1]['millis']} ms")
PY
python3 -c "import json; assert json.load(open('$state/manager.json'))['selected'] == '$story'"
echo "   relaunched as pid $pid2 at $story, build $(field buildMillis) ms"
snapshot t4-after.png

echo "3. Break the build"
echo 'let broken = ' >> "$card"
wait_for 3 failed
python3 - "$state/status.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
first = d["diagnostics"][0]
assert first["file"].endswith("DSCard.swift") and first["line"] > 0, d
print(f"   diagnostic {first['file'].rsplit('/', 1)[-1]}:{first['line']}:{first['column']}: {first['message']}")
PY
kill -0 "$pid2" || { echo "FAIL: the host died with the failed build" >&2; exit 1; }
echo "   host pid $pid2 still running with the last good preview"
snapshot t4-stale.png

echo "4. Fix the build"
sed -i '' '$d' "$card"
wait_for 4 succeeded
kill -0 "$(field hostPID)"
echo "   recovered, host pid $(field hostPID)"

echo "Timings ($state/timings.jsonl):"
sed 's/^/   /' "$state/timings.jsonl"
cleanup
trap - EXIT
if kill -0 "$(field hostPID)" 2>/dev/null; then echo "FAIL: the host outlived the watcher" >&2; exit 1; fi
if grep -q "data race" "$work/watch.log"; then echo "FAIL: data race reported" >&2; grep "data race" "$work/watch.log" >&2; exit 1; fi
echo "OK: Mode B reload, failure and recovery"
