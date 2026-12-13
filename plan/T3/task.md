---
status: in progress
priority: P0
complexity: 4
readiness: 100%
agent: Claude Code / claude-opus-5-5
---

# T3. SwiftUI and UIKit host, AppKit and Interface Builder

Implement a real iOS/iPadOS simulator host, UIKit native lifecycle, and trusted XIB/storyboard fixtures on both OS families.

## Done when

Successful macOS and simulator checks exercise an existing view, controller, and compiled resource.

## Execution plan

1. Split the sample Kit: AppKit IB resources live in the macOS-only `DesignSystemAppKit` target so `swift build` never compiles an iOS XIB for macOS or the reverse.
2. macOS stories for a XIB view (`NoticeView`) and a storyboard scene (`ContactForm.storyboard` / `Welcome`), plus failure stories for a missing nib and an unknown scene; tests in `Samples/DesignSystem/Stories/Tests`.
3. Make `UILensManager` compile for iOS and add `UILensMobile`: a SwiftUI app scene with native navigation on iPhone and a split view on iPad.
4. `Samples/DesignSystem/iOS/project.yml` (xcodegen): framework `DesignSystemUIKit` (UIView, UIViewController, XIB, storyboard; no UILens dependency) and app `DesignSystemCatalogiOS` with SwiftUI and UIKit stories, plus unit tests that load the compiled nib and storyboard in the simulator.
5. Verify: `swift test` (root and Stories), `scripts/check-release-isolation.sh`, `xcodebuild test` on the iOS simulator, and simulator screenshots of the catalog on iPhone and iPad.
