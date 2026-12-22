#!/usr/bin/env bash
# Proves the component module ships without UILens, stories or fixtures: builds the kit in
# release and fails if any UILens or story symbol or resource is in the product.
set -euo pipefail
kit="$(cd "$(dirname "$0")/../Samples/DesignSystem/Kit" && pwd)"
swift build --package-path "$kit" -c release >/dev/null
products="$(swift build --package-path "$kit" -c release --show-bin-path)"
if grep -R -l -a -E 'UILens|DesignSystemStories' "$products" --include='*.o' --include='*.swiftmodule' --include='*.nib' >/dev/null 2>&1; then
  echo "FAIL: UILens or story code found in the release build of DesignSystemKit" >&2
  exit 1
fi
if swift package --package-path "$kit" show-dependencies | grep -qi uilens; then
  echo "FAIL: DesignSystemKit depends on UILens" >&2
  exit 1
fi
echo "OK: the release build of DesignSystemKit contains no UILens or story code"

# The UIKit framework is built by Xcode, not SwiftPM. Skipped when the project has not been
# generated (`mise exec -- xcodegen generate --spec Samples/DesignSystem/iOS/project.yml`).
ios="$(cd "$(dirname "$0")/../Samples/DesignSystem/iOS" && pwd)"
if [ -d "$ios/DesignSystemCatalogiOS.xcodeproj" ]; then
  derived="$(mktemp -d)"
  trap 'rm -rf "$derived"' EXIT
  xcodebuild -project "$ios/DesignSystemCatalogiOS.xcodeproj" -target DesignSystemUIKit -configuration Release \
    -sdk iphonesimulator SYMROOT="$derived" build >/dev/null
  framework="$derived/Release-iphonesimulator/DesignSystemUIKit.framework"
  if otool -L "$framework/DesignSystemUIKit" | grep -qi uilens || grep -R -l -a -E 'UILens|DesignSystemStories' "$framework" >/dev/null 2>&1; then
    echo "FAIL: UILens or story code found in the release build of DesignSystemUIKit" >&2
    exit 1
  fi
  echo "OK: the release build of DesignSystemUIKit contains no UILens or story code"
else
  echo "SKIP: DesignSystemUIKit (generate the iOS project to check it)"
fi
