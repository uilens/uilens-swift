import Foundation
import Testing
import UILensRuntime
import UILensTesting
@testable import DesignSystemCatalogiOS

/// Goldens of the UIKit stories. The simulator only captures; `uilens test` and `uilens watch`
/// compare the captures with pixel-diff on the Mac. Without a golden for this OS and device the
/// test is reported as skipped.
@MainActor
@Suite("UIKit snapshots")
struct SnapshotTests {
    let snapshots = StorySnapshots(
        registry: StoryRegistry(UIKitStories.all),
        goldens: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Goldens"))

    @Test(.stories("design-system-uikit/badge--default"))
    func badge() throws { try snapshots.verify("design-system-uikit/badge--default") }

    @Test(.stories("design-system-uikit/banner--default"))
    func bannerLight() throws { try snapshots.verify("design-system-uikit/banner--default") }

    @Test(.stories("design-system-uikit/banner--default"))
    func bannerDark() throws { try snapshots.verify("design-system-uikit/banner--default", appearance: .dark) }

    @Test(.stories("design-system-uikit/profile--default"))
    func profile() throws { try snapshots.verify("design-system-uikit/profile--default") }

    @Test(.stories("design-system-uikit/checklist--default"))
    func checklist() throws { try snapshots.verify("design-system-uikit/checklist--default") }
}
