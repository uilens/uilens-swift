# T3 closing report

## What was done

- Sample kit split: `DesignSystemKit` (SwiftUI and code-built AppKit) and the macOS-only `DesignSystemAppKit` with `NoticeView.xib`, `ContactForm.storyboard` (`Welcome` scene) and their classes. SwiftPM compiles each IB file only for its own OS family.
- macOS stories for the XIB view and the storyboard scene, with failure stories for a missing nib and an unknown scene identifier (native label, no ObjC exception).
- `UILensManager` builds for iOS. Option-drag pan is macOS-only. The toolbar and the story header fit a phone width (they stack or scroll). The inspector is a half-height sheet on iPhone with a trailing toolbar button (`uilens.inspector`). Panels are accessibility containers so inner identifiers survive.
- Launch options, `FileStore`, `ReloadMonitor`, `IndexWriter` and the new `CatalogBootstrap` moved to `UILensManager/HostSupport.swift`, shared by `UILensDesktop` and the new `UILensMobile` (`MobileCatalogScene`, flushes state when the scene leaves the foreground).
- `Samples/DesignSystem/iOS` (xcodegen, xcodegen pinned in `mise.toml`):
  - `DesignSystemUIKit` framework: `DSBadgeView` (code UIView), `BannerView` (XIB), `ProfileViewController` (storyboard), `ChecklistViewController` (code UITableViewController). No UILens dependency.
  - `DesignSystemCatalogiOS` app with UIKit stories (badge, banner, profile, checklist) next to the shared SwiftUI stories.
  - Unit tests and a UI test.
- `scripts/check-release-isolation.sh` also builds `DesignSystemUIKit` in release and checks it.

Not committed; no PR yet.

## How it was checked

- `swift test`: 37 passed (15 + 22).
- `swift test --package-path Samples/DesignSystem/Stories`: 9 passed, including XIB, storyboard and missing-resource stories.
- `scripts/check-release-isolation.sh`: OK for `DesignSystemKit` and `DesignSystemUIKit`.
- `xcodebuild … test` on the iPhone Duo simulator (iOS 27.1). 7 unit tests passed:
  - code view and code controller updated in place;
  - XIB and storyboard loaded from the compiled framework bundle, args applied, action logged;
  - missing nib and unknown scene shown as errors.
- The UI test passed. It drives the real app:
  - launches on the storyboard story;
  - opens Controls and flips a switch, and the preview follows;
  - types into a text control;
  - relaunches and finds the override restored in the preview;
  - taps the scene's button and finds `onFollow` in Actions.
- Evidence in `docs/evidence`:
  - `t3-ios-storyboard-iphone.png`
  - `t3-ios-controls-sheet.png`
  - `t3-ios-xib-wide.png`
  - `t3-ios-controller-inspector.png`
  - `t3-appkit-storyboard.png`

## Not covered

- No real iPad simulator: the installed iOS 27.1 runtime supports only the iPhone Duo device type. The regular-width layout was checked on the unfolded Duo, which still reports the phone idiom (so the inspector is a sheet there, not a column).
- Physical devices were not tested.
