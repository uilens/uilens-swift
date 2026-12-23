#!/usr/bin/env bash
# Builds UILens.app (desktop, CLI and SDK) for Apple silicon, signs it ad hoc and writes a ZIP and
# its checksum. Not notarized; docs/install.md says what macOS shows because of that.
# Usage: scripts/package-app.sh [out-dir]   (default: .build/package)
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$repo/.build/package}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
app="$out/UILens.app"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fail() { echo "package-app: $*" >&2; exit 1; }

version="$("$repo/scripts/version.sh")"
# CFBundleVersion takes numbers and the suffixes a, b and fc: 0.1.0-alpha.1 becomes 0.1.0a1.
build="$(sed -e 's/-alpha\./a/' -e 's/-beta\./b/' -e 's/-rc\./fc/' <<< "$version")"
commit="$(git -C "$repo" rev-parse HEAD)"
[ -z "$(git -C "$repo" status --porcelain)" ] || commit="$commit-dirty"
epoch="$(git -C "$repo" log -1 --format=%ct)"

echo "UILens $version ($build), commit $commit"
start=$SECONDS
# The prefix maps keep this Mac's directory names out of assertion messages and debug information.
flags=(-c release --arch arm64 -j 4 --package-path "$repo"
  -Xswiftc -file-prefix-map -Xswiftc "$repo=." -Xcc "-ffile-prefix-map=$repo=." -Xlinker -S)
for product in UILensApp uilens; do
  swift build "${flags[@]}" --product "$product" > "$work/build.log" 2>&1 || { tail -60 "$work/build.log" >&2; fail "$product does not build"; }
done
products="$(swift build "${flags[@]}" --show-bin-path)"
echo "Built in $((SECONDS - start)) s"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/Licenses"
cp "$products/UILensApp" "$app/Contents/MacOS/UILensApp"
cp "$products/uilens" "$app/Contents/Helpers/uilens"
# A resource bundle's generated accessor falls back to its build path, so a missing copy would work
# here and crash everywhere else.
bundles="$(find "$products" -maxdepth 1 -name 'UILensSwift_*.bundle' ! -name '*Tests.bundle')"
[ -z "$bundles" ] || fail "a target has resources now, and this script does not place them: $bundles"

for binary in "$app/Contents/MacOS/UILensApp" "$app/Contents/Helpers/uilens"; do
  # Debug maps name every object file by its absolute path.
  strip -S -x "$binary" 2>/dev/null
  # SwiftPM adds the toolchain that built it; the app uses the Swift runtime of the system only.
  otool -l "$binary" | sed -n '/LC_RPATH/,/path /s/^ *path \(.*\) (offset.*/\1/p' | grep '/Contents/Developer/' | while read -r rpath; do
    install_name_tool -delete_rpath "$rpath" "$binary" 2>/dev/null
  done
  foreign="$(otool -L "$binary" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)"
  [ -z "$foreign" ] || fail "$(basename "$binary") needs libraries that are not part of macOS: $foreign"
  [ "$(lipo -archs "$binary")" = arm64 ] || fail "$(basename "$binary") is not an arm64 binary"
done

plist="$app/Contents/Info.plist"
cp "$repo/packaging/Info.plist" "$plist"
plutil -replace CFBundleShortVersionString -string "$version" "$plist"
plutil -replace CFBundleVersion -string "$build" "$plist"
plutil -replace UILensCommit -string "$commit" "$plist"
printf 'APPL????' > "$app/Contents/PkgInfo"
swift "$repo/packaging/icon.swift" "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
"$repo/scripts/make-sdk.sh" "$app/Contents/Resources/SDK"
cp "$repo/LICENSE" "$app/Contents/Resources/Licenses/UILens.txt"
cp "$app/Contents/Resources/SDK/Vendor/pixel-diff/LICENSE" "$app/Contents/Resources/Licenses/pixel-diff.txt"

# Reported, not fatal: a path left in a dependency tells where the build ran, and breaks nothing.
leaks="$(find "$app" -type f -exec sh -c 'strings -a - "$1" | grep -F -e "$2" -e "$HOME" | sed "s|^|$(basename "$1"): |"' _ {} "$repo" \; | sort -u)"
[ -z "$leaks" ] && echo "No path of this Mac in the shipped files" || printf 'Paths of this Mac in the shipped files:\n%s\n' "$leaks"

xattr -cr "$app"
# Ad hoc ("-"): no identity is used even when the keychain holds one.
codesign --remove-signature "$app/Contents/Helpers/uilens"
codesign --remove-signature "$app/Contents/MacOS/UILensApp"
codesign --sign - --timestamp=none --identifier io.github.uilens.cli "$app/Contents/Helpers/uilens"
codesign --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
signature="$(codesign -dv "$app" 2>&1)"
grep -q '^Signature=adhoc$' <<< "$signature" || fail "the signature is not ad hoc: $signature"

# One timestamp for every file, so that the same build gives the same archive.
export TZ=UTC
find "$app" -exec touch -h -t "$(date -r "$epoch" +%Y%m%d%H%M.%S)" {} +
name="UILens-$version-macos-arm64.zip"
rm -f "$out/$name"
(cd "$out" && ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent UILens.app "$name" && shasum -a 256 "$name" > SHA256SUMS)
echo "App $(du -sk "$app" | cut -f 1) KB (desktop $(stat -f %z "$app/Contents/MacOS/UILensApp") bytes, CLI $(stat -f %z "$app/Contents/Helpers/uilens") bytes), ZIP $(stat -f %z "$out/$name") bytes"
echo "$out/$name"
cat "$out/SHA256SUMS"
