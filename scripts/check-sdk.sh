#!/usr/bin/env bash
# Builds a copy of the SDK the way a project's Mac without a connection would: no network for any
# process, empty SwiftPM caches, no dependency resolution.
# Usage: scripts/check-sdk.sh <sdk>
set -euo pipefail
[ -f "${1:-}/sdk.json" ] || { echo "Usage: scripts/check-sdk.sh <sdk>" >&2; exit 64; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp -R "$1" "$work/UILensSwift"
# SwiftPM's own sandbox cannot start inside this one, hence --disable-sandbox; this one is stricter
# about the network, which is the point.
offline() { sandbox-exec -p '(version 1)(allow default)(deny network*)' "$@"; }
if offline curl -sI --max-time 5 https://github.com >/dev/null 2>&1; then echo "FAIL: the sandbox does not block the network" >&2; exit 1; fi
start=$SECONDS
for product in UILensPreview UILensTesting; do
  offline swift build --package-path "$work/UILensSwift" --product "$product" -j 4 --disable-sandbox \
    --disable-automatic-resolution --cache-path "$work/cache" --config-path "$work/config" --security-path "$work/security" \
    > "$work/build.log" 2>&1 || { tail -40 "$work/build.log" >&2; echo "FAIL: $product does not build offline" >&2; exit 1; }
done
fetched="$(find "$work/UILensSwift/.build/checkouts" "$work/UILensSwift/.build/repositories" "$work/cache/repositories" -mindepth 1 -maxdepth 1 2>/dev/null || true)"
[ -z "$fetched" ] || { echo "FAIL: packages were fetched: $fetched" >&2; exit 1; }
echo "OK: the SDK builds with the network blocked and empty caches in $((SECONDS - start)) s"
