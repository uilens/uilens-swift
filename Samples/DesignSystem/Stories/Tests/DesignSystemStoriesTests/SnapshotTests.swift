import DesignSystemStories
import Foundation
import Testing
import UILensRuntime
import UILensTesting

/// Goldens of the sample's stories. A golden is per platform, OS, appearance, viewport and scale;
/// where none exists yet the test is skipped. Record with `uilens test --record`.
@MainActor
@Suite("Snapshots")
struct SnapshotTests {
    let snapshots = StorySnapshots(
        registry: StoryRegistry(DesignSystemStories.all),
        goldens: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Goldens"))

    @Test(.stories("design-system/card--default"))
    func cardLight() throws { try snapshots.verify("design-system/card--default") }

    @Test(.stories("design-system/card--default"))
    func cardDark() throws { try snapshots.verify("design-system/card--default", appearance: .dark) }

    @Test(.stories("design-system/button--default"))
    func swiftUIButton() throws { try snapshots.verify("design-system/button--default") }

    #if os(macOS)
    @Test(.stories("design-system/button--app-kit"))
    func appKitButton() throws { try snapshots.verify("design-system/button--app-kit") }

    @Test(.stories("design-system/notice--default"),
          .enabled(if: InterfaceBuilder.compiled("NoticeView", "nib"), InterfaceBuilder.reason))
    func xibNotice() throws { try snapshots.verify("design-system/notice--default") }
    #endif
}
