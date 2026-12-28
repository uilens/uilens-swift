#!/usr/bin/env bash
# Proves that component modules ship without UILens, stories or fixtures: builds them in release and
# fails if any UILens or story symbol or resource is in the product.
# Usage: scripts/check-release-isolation.sh               the samples of this repository
#        scripts/check-release-isolation.sh <package> …   these SwiftPM packages, e.g. a connected project
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
marks='UILens|DesignSystemStories'

check_package() {
  local package name products found dependencies
  package="$(cd "$1" && pwd)"
  name="$(basename "$package")"
  swift build --package-path "$package" -c release -j 4 >/dev/null
  products="$(swift build --package-path "$package" -c release --show-bin-path)"
  # Objects of the modules, and the executables and libraries linked from them.
  found="$(find "$products" -type f \( -name '*.o' -o -name '*.a' -o -name '*.dylib' -o -name '*.swiftmodule' -o -name '*.nib' -o -perm -u+x \) \
    -exec grep -l -a -E "$marks" {} + || true)"
  if [ -n "$found" ]; then
    printf 'FAIL: UILens or story code found in the release build of %s:\n%s\n' "$name" "$found" >&2
    exit 1
  fi
  dependencies="$(swift package --package-path "$package" show-dependencies)"
  if grep -qi uilens <<< "$dependencies"; then
    echo "FAIL: $name depends on UILens" >&2
    exit 1
  fi
  echo "OK: the release build of $name contains no UILens or story code"
}

# A framework target that Xcode builds; checked only when its project has been generated.
check_framework() {
  local spec="$1" target="$2" sdk="$3" project derived framework linked
  project="$(find "$spec" -maxdepth 1 -name '*.xcodeproj')"
  if [ -z "$project" ]; then
    echo "SKIP: $target (generate the project first: mise exec -- xcodegen generate --spec ${spec#"$repo"/}/project.yml)"
    return
  fi
  derived="$(mktemp -d)"
  xcodebuild -project "$project" -target "$target" -configuration Release -sdk "$sdk" -jobs 4 SYMROOT="$derived" OBJROOT="$derived/obj" build >/dev/null
  framework="$(find "$derived" -path "$derived/obj" -prune -o -name "$target.framework" -print | head -1)"
  [ -n "$framework" ] || { echo "FAIL: no $target.framework was built" >&2; exit 1; }
  linked="$(otool -L "$framework/$target")"
  if grep -qi uilens <<< "$linked" || grep -R -l -a -E "$marks" "$framework" >/dev/null 2>&1; then
    echo "FAIL: UILens or story code found in the release build of $target" >&2
    exit 1
  fi
  rm -rf "$derived"
  echo "OK: the release build of $target contains no UILens or story code"
}

if [ $# -gt 0 ]; then
  for package in "$@"; do check_package "$package"; done
  exit 0
fi
check_package "$repo/Samples/DesignSystem/Kit"
check_package "$repo/Samples/CleanPackage"
check_framework "$repo/Samples/DesignSystem/iOS" DesignSystemUIKit iphonesimulator
check_framework "$repo/Samples/XcodeApp" StudioKit macosx
