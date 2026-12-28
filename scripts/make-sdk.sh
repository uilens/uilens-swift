#!/usr/bin/env bash
# Writes the SDK that UILens.app carries: the sources a project's preview target compiles, with
# pixel-diff vendored, so that a project needs no network access. See docs/architecture.md.
# Usage: scripts/make-sdk.sh <out>   (replaces an SDK that is already there)
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
[ $# -eq 1 ] || { echo "Usage: scripts/make-sdk.sh <out>" >&2; exit 64; }
out="$1"
fail() { echo "make-sdk: $*" >&2; exit 1; }

if [ -e "$out" ]; then
  # Only an earlier SDK or an empty directory is replaced, so a mistyped path deletes nothing.
  [ -d "$out" ] || fail "$out is not a directory"
  [ -f "$out/sdk.json" ] || [ -z "$(ls -A "$out")" ] || fail "$out is not empty and holds no SDK"
  rm -rf "$out"
fi
mkdir -p "$out/Sources"
out="$(cd "$out" && pwd)"

version="$("$repo/scripts/version.sh")"
protocol="$("$repo/scripts/version.sh" --protocol)"

cp "$repo/packaging/sdk/Package.swift" "$out/Package.swift"
cp "$repo/LICENSE" "$out/LICENSE"
targets="$(sed -n 's/^        \.target(name: "\([A-Za-z]*\)".*/\1/p' "$out/Package.swift")"
[ -n "$targets" ] || fail "no targets in packaging/sdk/Package.swift"
for target in $targets; do
  [ -d "$repo/Sources/$target" ] || fail "Sources/$target does not exist"
  rsync -a --exclude .DS_Store "$repo/Sources/$target" "$out/Sources/"
done

pin() { plutil -extract pins json -o - "$repo/Package.resolved" | python3 -c "import json,sys; print(next(p for p in json.load(sys.stdin) if p['identity'] == 'pixel-diff')['state']['$1'])"; }
checkout="$repo/.build/checkouts/pixel-diff"
core="$repo/.build/artifacts/pixel-diff/CPixelDiff/CPixelDiff.xcframework"
[ -d "$checkout" ] && [ -d "$core" ] || swift package --package-path "$repo" resolve >/dev/null
# The vendored copy must be the version the package pins, unmodified.
[ "$(git -C "$checkout" rev-parse HEAD)" = "$(pin revision)" ] || fail "$checkout is not at the revision Package.resolved pins; run: swift package resolve"
[ -z "$(git -C "$checkout" status --porcelain)" ] || fail "$checkout has local changes; run: swift package reset"
vendor="$out/Vendor/pixel-diff"
mkdir -p "$vendor/swift/Sources"
cp "$repo/packaging/sdk/pixel-diff.Package.swift" "$vendor/Package.swift"
cp "$checkout/LICENSE" "$vendor/LICENSE"
cp -R "$checkout/swift/Sources/PixelDiff" "$checkout/swift/Sources/PixelDiffXCTest" "$vendor/swift/Sources/"
cp -R "$core" "$vendor/"
printf 'pixel-diff %s\nhttps://github.com/pyrlyn/pixel-diff\nrevision %s\n' "$(pin version)" "$(pin revision)" > "$vendor/VERSION"

# Checkouts are read-only; a project's copy of the SDK has to be replaceable.
find "$out" -type d -exec chmod 755 {} +
find "$out" -type f -exec chmod 644 {} +

# The hash covers relative names and contents only, so the same sources give the same SDK anywhere.
sha256="$(cd "$out" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -d ' ' -f 1)"
printf '{"version": "%s", "protocol": "%s", "sha256": "%s"}\n' "$version" "$protocol" "$sha256" > "$out/sdk.json"
echo "SDK $version, protocol $protocol, $(find "$out" -type f | wc -l | tr -d ' ') files, $(du -sk "$out" | cut -f 1) KB, sha256 $sha256"
