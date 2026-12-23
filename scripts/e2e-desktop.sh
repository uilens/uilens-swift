#!/usr/bin/env bash
# End-to-end check of the packaged desktop the way a person uses it: unpack the ZIP somewhere else,
# connect an ordinary package, edit, break, crash, disconnect, uninstall. Works on temporary copies.
# Usage: scripts/e2e-desktop.sh [--require-all] [<UILens-….zip>]   (default: what package-app.sh wrote)
#
# A stage whose command this build does not have yet (exit status 70) is reported as NOT RUN;
# --require-all turns that into a failure. A release candidate needs --require-all.
#
# What it relies on: UILENS_STATE_DIR moves everything the desktop stores, and in it
# projects/<id>/status.json is a ReloadStatus whose hostPID is set only while that host is connected,
# and projects/<id>/index.json is the catalog the host sent.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
require_all=
if [ "${1:-}" = --require-all ]; then require_all=1; shift; fi
zip="${1:-$repo/.build/package/UILens-$("$repo/scripts/version.sh")-macos-arm64.zip}"
[ -f "$zip" ] || { echo "$zip does not exist; run scripts/package-app.sh first" >&2; exit 64; }
zip="$(cd "$(dirname "$zip")" && pwd)/$(basename "$zip")"

# Short, because a Unix socket path may have 103 characters.
work="$(mktemp -d /private/tmp/ue2e.XXXXXX)"
mkdir "$work/home" "$work/tmp" "$work/state"
app="$work/Apps/UILens.app"
cli="$app/Contents/Helpers/uilens"
state="$work/state"
project="$work/CleanKit"
component="$project/Sources/CleanKit/PriceTag.swift"
app_pid=
missing=0
# Foundation ignores HOME and follows CFFIXED_USER_HOME, so caches and settings of this run stay in
# $work, and a build cannot lean on what this Mac has cached.

# Everything macOS keeps for an application outside its own directories.
traces() { ls -d "$HOME"/Library/*/io.github.uilens.desktop* 2>/dev/null || true; }
traces_before="$(traces)"
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }
new_traces() { comm -13 <(sort <<< "$traces_before") <(traces | sort); }
# Only what this run added: a UILens the user has installed keeps its settings.
remove_traces() {
  local added; added="$(new_traces)"
  [ -n "$added" ] || return 0
  # Through defaults first, or the preferences daemon writes its copy back.
  if grep -qF io.github.uilens.desktop.plist <<< "$added"; then defaults delete io.github.uilens.desktop 2>/dev/null || true; fi
  while read -r path; do rm -rf "$path"; done <<< "$added"
}
cleanup() {
  alive "$app_pid" && kill "$app_pid" 2>/dev/null || true
  # Only processes that run from this run's own directory.
  pkill -f "$work/" 2>/dev/null || true
  remove_traces
  rm -rf "$work"
}
trap cleanup EXIT

stage() { name="$1"; began=$SECONDS; }
pass() { printf 'PASS     %-34s %s\n' "$name" "$1 ($((SECONDS - began)) s)"; }
not_run() { missing=$((missing + 1)); printf 'NOT RUN  %-34s %s\n' "$name" "$1"; }
fail() {
  printf 'FAIL     %-34s %s\n' "$name" "$1" >&2
  for log in "$work"/*.log; do [ -s "$log" ] && { echo "--- $(basename "$log")"; tail -25 "$log"; } >&2; done
  exit 1
}

# uilens <timeout> <arguments…>: runs the packaged command in the project; its status is in $status.
uilens() {
  local limit="$1"; shift
  status=0
  # macOS has no timeout(1).
  (cd "$project" && HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp/" UILENS_STATE_DIR="$state" \
    perl -e 'alarm shift; exec @ARGV or die' "$limit" "$cli" "$@") > "$work/uilens-$1.log" 2>&1 || status=$?
}

# wait_status <seconds> <python condition on d>: prints "<generation> <hostPID>" once it holds.
wait_status() {
  python3 - "$state" "$1" "$2" <<'PY'
import glob, json, sys, time
state, limit, condition = sys.argv[1], float(sys.argv[2]), sys.argv[3]
end = time.monotonic() + limit
while time.monotonic() < end:
    for path in glob.glob(f"{state}/projects/*/status.json"):
        try: d = json.load(open(path))
        except (OSError, ValueError): continue
        d = {"generation": 0, "hostPID": None, "diagnostics": [], **d}
        if eval(condition): print(d["generation"], d["hostPID"]); sys.exit(0)
    time.sleep(0.25)
sys.exit(1)
PY
}

stage "Unpack"
(cd "$(dirname "$zip")" && shasum -a 256 -c SHA256SUMS >/dev/null) || fail "the checksum does not match SHA256SUMS"
mkdir "$work/Apps"
ditto -x -k "$zip" "$work/Apps"
codesign --verify --deep --strict "$app" 2> "$work/codesign.log" || fail "the signature is broken"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
"$cli" --help > /dev/null || fail "the command line tool does not start"
pass "UILens $version, $(du -sk "$app" | cut -f 1) KB"

stage "Launch without compiling"
launched="$(python3 -c 'import time; print(time.time())')"
open -g -n "$app" --env "HOME=$work/home" --env "CFFIXED_USER_HOME=$work/home" --env "TMPDIR=$work/tmp/" --env "UILENS_STATE_DIR=$state" \
  --stdout "$work/desktop.log" --stderr "$work/desktop.log" --args --state-dir "$state" || fail "macOS did not open the application"
for ((i = 0; i < 100; i++)); do app_pid="$(pgrep -f "^$app/Contents/MacOS/UILensApp" | head -1 || true)"; [ -n "$app_pid" ] && break; sleep 0.1; done
alive "$app_pid" || fail "no process"
swiftc -O -o "$work/app-control" "$repo/scripts/app-control.swift" 2> "$work/swiftc.log" || fail "app-control.swift does not compile"
for ((i = 0; i < 50; i++)); do windows="$("$work/app-control" windows "$app_pid")"; [ "$windows" -gt 0 ] && break; sleep 0.2; done
[ "$windows" -gt 0 ] || fail "no window appeared"
seconds="$(python3 -c "import time; print(f'{time.time() - $launched:.1f}')")"
sleep 3
alive "$app_pid" || fail "the desktop quit by itself"
[ -z "$(pgrep -P "$app_pid" || true)" ] || fail "the desktop started another process with no project open"
pass "pid $app_pid, window seen within $seconds s"

rsync -a --exclude .build --exclude .swiftpm "$repo/Samples/CleanPackage/" "$project/"
git -C "$project" init -q
git -C "$project" add -A
git -C "$project" -c core.hooksPath=/dev/null -c user.name=e2e -c user.email=e2e@localhost -c commit.gpgsign=false commit -qm "Clean package"
changes() { git -C "$project" status --porcelain --untracked-files=all; }

stage "Connect the project (init)"
connected=
uilens 300 init --yes
if [ "$status" = 70 ]; then not_run "uilens init is not in this build"
elif [ "$status" != 0 ]; then fail "exit status $status"
else
  [ -f "$project/uilens.json" ] || fail "no uilens.json"
  outside="$(changes | cut -c 4- | grep -v -E '^(uilens\.json|\.gitignore|UILensPreview/)' || true)"
  [ -z "$outside" ] || fail "changed files that are not UILens's: $outside"
  before="$(changes; git -C "$project" diff; cd "$project" && find uilens.json UILensPreview -type f -exec shasum {} +)"
  uilens 300 init --yes
  [ "$status" = 0 ] || fail "the second run ended with status $status"
  after="$(changes; git -C "$project" diff; cd "$project" && find uilens.json UILensPreview -type f -exec shasum {} +)"
  [ "$before" = "$after" ] || fail "the second run changed files"
  connected=1
  pass "$(changes | wc -l | tr -d ' ') files, the second run changed nothing"
fi

stage "Build the preview host (build)"
if [ -z "$connected" ]; then not_run "needs a connected project"; else
  uilens 900 build
  if [ "$status" = 70 ]; then not_run "uilens build is not in this build"; connected=
  elif [ "$status" != 0 ]; then fail "exit status $status"
  else
    first=$((SECONDS - began))
    uilens 300 build
    [ "$status" = 0 ] || fail "the second build ended with status $status"
    pass "first $first s, again $((SECONDS - began - first)) s"
  fi
fi

stage "Open and connect (open)"
host_pid=
if [ -z "$connected" ]; then not_run "needs a built host"; else
  uilens 60 open
  if [ "$status" = 70 ]; then not_run "uilens open is not in this build"
  elif [ "$status" != 0 ]; then fail "exit status $status"
  else
    result="$(wait_status 300 'd["phase"] == "succeeded" and d["hostPID"]')" || fail "no host connected; $(cat "$state"/projects/*/status.json 2>/dev/null || echo "no status.json in $state/projects")"
    read -r generation host_pid <<< "$result"
    alive "$host_pid" || fail "the reported host $host_pid is not running"
    [ "$(pgrep -f "^$app/Contents/MacOS/UILensApp")" = "$app_pid" ] || fail "open started a second desktop"
    pass "host pid $host_pid"
  fi
fi

if [ -z "$host_pid" ]; then
  for name in "Edit a component" "Keep the last good host" "Recover a killed host"; do not_run "needs a connected host"; done
else
  stage "Edit a component"
  touch "$work/marker"
  sed -i '' 's/Text(title).font(.headline)/Text(title).font(.title)/' "$component"
  result="$(wait_status 300 "d['phase'] == 'succeeded' and d['generation'] > $generation and d['hostPID'] not in (None, $host_pid)")" || fail "the host was not rebuilt and relaunched"
  read -r generation host_pid <<< "$result"
  alive "$app_pid" || fail "the desktop did not survive the rebuild"
  [ -z "$(find "$project/.uilens/sdk" -type f -newer "$work/marker" -not -path '*/.build/*' 2>/dev/null)" ] || fail "the SDK was written again"
  [ ! -e "$project/.build" ] || fail "the package itself was built, not only its preview host"
  pass "host pid $host_pid, the desktop kept running"

  stage "Keep the last good host"
  echo 'let broken = ' >> "$component"
  wait_status 300 "d['phase'] == 'failed' and d['diagnostics'] and d['diagnostics'][0]['file'].endswith('PriceTag.swift') and d['diagnostics'][0]['line'] > 0" >/dev/null || fail "no error with its file and line"
  alive "$host_pid" || fail "the last good host is gone"
  alive "$app_pid" || fail "the desktop did not survive the failed build"
  sed -i '' '$d' "$component"
  result="$(wait_status 300 "d['phase'] == 'succeeded' and d['generation'] > $generation and d['hostPID']")" || fail "the fix did not recover"
  read -r generation host_pid <<< "$result"
  pass "error with file and line, recovered as pid $host_pid"

  stage "Recover a killed host"
  kill -KILL "$host_pid"
  result="$(wait_status 120 "d['hostPID'] not in (None, $host_pid)")" || fail "no new host"
  read -r generation host_pid <<< "$result"
  alive "$host_pid" || fail "the new host $host_pid is not running"
  alive "$app_pid" || fail "the desktop did not survive the crash of its host"
  pass "new host pid $host_pid"
fi

stage "Profile a story (profile)"
if [ -z "$connected" ]; then not_run "needs a built host"; else
  story="$(python3 -c "import glob, json; print(json.load(open(glob.glob('$state/projects/*/index.json')[0]))['stories'][0]['id'])" 2>/dev/null || true)"
  if [ -z "$story" ]; then not_run "no index.json in $state/projects/<id>"; else
    uilens 300 profile --story "$story" --warmup 2 --repeat 5 --output "$work/profile.json"
    if [ "$status" = 70 ]; then not_run "uilens profile is not in this build"
    elif [ "$status" != 0 ]; then fail "exit status $status"
    else
      python3 -c "import json; r = json.load(open('$work/profile.json')); assert r['schemaVersion'] == 1 and r['outcome'] == 'completed' and r['series']" 2> "$work/profile.log" || fail "the report is not a completed schema 1 report"
      pass "$story"
    fi
  fi
fi

stage "Run the tests (test)"
if [ -z "$connected" ]; then not_run "needs a connected project"; else
  uilens 900 test
  if [ "$status" = 70 ] || grep -q '^Usage:' "$work/uilens-test.log"; then not_run "uilens test does not read uilens.json in this build"
  elif [ "$status" != 0 ]; then fail "exit status $status"
  else pass "exit status 0"; fi
fi

stage "Refuse a faulty host"
real_host="$(find "$work" -type f -name CleanKitPreview -perm +111 -not -path '*.dSYM/*' | head -1)"
if [ -z "$real_host" ]; then not_run "needs a built host"; else
  # A desktop of its own, so that nothing the faulty host says reaches the state the other stages use.
  for fault in "none:hostPID" "protocol:speaks protocol 2.0" "index:catalog of the preview host is not usable" "oversized:frame of 2147483647 bytes"; do
    faulty_state="$work/faulty-${fault%%:*}"
    HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp/" UILENS_STATE_DIR="$faulty_state" UILENS_FAULT="${fault%%:*}" UILENS_REAL_HOST="$real_host" \
      "$app/Contents/MacOS/UILensApp" --project "$project" --host "$repo/scripts/faulty-host.py" > "$work/faulty.log" 2>&1 & faulty_pid=$!
    for ((i = 0; i < 150; i++)); do grep -qsF "${fault#*:}" "$faulty_state"/projects/*/status.json && break; sleep 0.2; done
    grep -qsF "${fault#*:}" "$faulty_state"/projects/*/status.json || fail "${fault%%:*}: the desktop does not say \"${fault#*:}\""
    alive "$faulty_pid" || fail "${fault%%:*}: the desktop did not survive"
    kill "$faulty_pid"; wait "$faulty_pid" || fail "${fault%%:*}: the desktop did not quit cleanly"
  done
  alive "$app_pid" || fail "the other desktop is gone"
  pass "another protocol, a malformed index and an oversized message are named, not fatal"
fi

stage "Release isolation"
"$repo/scripts/check-release-isolation.sh" "$project" > "$work/isolation.log" 2>&1 || fail "see the log"
pass "$([ -n "$connected" ] && echo "with the project connected" || echo "of the clean package, not connected")"

stage "Quit"
"$work/app-control" quit "$app_pid" || fail "the desktop refused to quit"
for ((i = 0; i < 100; i++)); do alive "$app_pid" || break; sleep 0.1; done
alive "$app_pid" && fail "still running after 10 s"
app_pid=
sleep 1
[ -z "$(pgrep -f "$work/" || true)" ] || fail "processes outlived the desktop: $(pgrep -fl "$work/")"
[ -z "$(find "$work" -type s)" ] || fail "sockets are left: $(find "$work" -type s)"
pass "no process and no socket left"

stage "Disconnect and uninstall"
# The same steps as in docs/install.md.
if [ -n "$connected" ]; then
  uilens 60 init --remove --yes
  [ "$status" = 0 ] || fail "init --remove: exit status $status"
fi
# The stage that edits a component changed it for good.
git -C "$project" checkout -q -- "$component"
[ -z "$(changes)" ] || fail "the project still differs: $(changes)"
rm -rf "$app" "$state" "$work/home/Library/Caches/UILens" "$work/home/Library/Application Support/UILens"
left="$(new_traces)"
remove_traces
[ -z "$(new_traces)" ] || fail "cannot remove $(new_traces)"
# Some compilers keep expanded macros in the temporary directory, named after the module, whoever builds it.
strays="$(cd "$work" && find . -mindepth 1 -maxdepth 5 -iname '*uilens*' ! -name '*.log' ! -path './tmp/swift-generated-sources/*' || true)"
[ -z "$strays" ] || fail "files are left: $strays"
pass "removed${left:+, also what macOS keeps: ${left//$HOME/~}}"

if [ "$missing" -gt 0 ]; then
  echo "$missing stages were NOT RUN; everything that ran passed"
  [ -z "$require_all" ] || exit 1
else
  echo "OK: every stage passed"
fi
