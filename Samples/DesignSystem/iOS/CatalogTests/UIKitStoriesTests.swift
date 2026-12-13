import DesignSystemUIKit
import SwiftUI
import Testing
import UIKit
import UILensCore
import UILensManager
import UILensRuntime
@testable import DesignSystemCatalogiOS

/// Runs in the simulator inside the catalog app, so nibs and storyboards are the compiled ones.
@MainActor
struct UIKitStoriesTests {
    let state = ManagerState(registry: StoryRegistry(UIKitStories.all))

    func mount(_ id: String) throws -> UIView {
        state.selected = try StoryId(id)
        let host = UIHostingController(rootView: StoryHostView(instance: try #require(state.current)))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.rootViewController = host
        window.makeKeyAndVisible()
        settle(host.view)
        return host.view
    }

    /// SwiftUI applies state to UIKit representables on its next update pass, not inside
    /// `layoutIfNeeded`, so the run loop has to turn once before the view reflects a change.
    func settle(_ view: UIView) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        view.layoutIfNeeded()
    }

    @Test func registryHasNoIssues() {
        #expect(state.registry.issues.isEmpty)
        #expect(state.registry.stories.count == 8)
        let sources = Set(state.registry.stories.map(\.apple.source))
        #expect(sources == [SourceKind.uikitCode, .xib, .storyboard])
    }

    @Test func codeViewUpdatesInPlace() throws {
        let root = try mount("design-system-uikit/badge--default")
        let badge = try #require(root.allSubviews(of: DSBadgeView.self).first)
        state.set("text", .text("Beta"))
        state.set("tone", .enumCase("success"))
        settle(root)
        #expect(root.allSubviews(of: DSBadgeView.self).first === badge)
        #expect(badge.label.text == "Beta")
        #expect(badge.tone == .success)
    }

    @Test func xibLoadsAndTakesArgs() throws {
        let root = try mount("design-system-uikit/banner--default")
        let banner = try #require(root.allSubviews(of: BannerView.self).first)
        #expect(banner.titleLabel.text == "Offline")
        state.set("message", .text("Back online"))
        settle(root)
        #expect(banner.messageLabel.text == "Back online")
    }

    @Test func missingNibShowsAnError() throws {
        let root = try mount("design-system-uikit/banner--missing-nib")
        #expect(root.allSubviews(of: BannerView.self).isEmpty)
        #expect(root.allSubviews(of: UILabel.self).contains { $0.text?.contains("NoSuchBanner") == true })
    }

    @Test func storyboardSceneLoadsAndReportsActions() throws {
        let root = try mount("design-system-uikit/profile--default")
        let follow = try #require(root.allSubviews(of: UIButton.self).first { $0.accessibilityIdentifier == "profile.follow" })
        state.set("name", .text("Grace Hopper"))
        settle(root)
        #expect(root.allSubviews(of: UILabel.self).contains { $0.text == "Grace Hopper" })
        follow.sendActions(for: .touchUpInside)
        #expect(state.log.events.last?.name == "onFollow")
    }

    @Test func unknownSceneShowsAnError() throws {
        let root = try mount("design-system-uikit/profile--unknown-scene")
        #expect(root.allSubviews(of: UILabel.self).contains { $0.text?.contains("Nope") == true })
    }

    @Test func codeControllerUpdatesInPlace() throws {
        let root = try mount("design-system-uikit/checklist--default")
        let table = try #require(root.allSubviews(of: UITableView.self).first)
        state.set("first", .text("Plan"))
        settle(root)
        #expect(root.allSubviews(of: UITableView.self).first === table)
        #expect(table.numberOfRows(inSection: 0) == 3)
        #expect(table.cellForRow(at: IndexPath(row: 0, section: 0))?.accessoryType == .checkmark)
        state.set("firstChecked", .boolean(false))
        settle(root)
        #expect(table.cellForRow(at: IndexPath(row: 0, section: 0))?.accessoryType == UITableViewCell.AccessoryType.none)
    }
}

extension UIView {
    func allSubviews<T: UIView>(of type: T.Type) -> [T] {
        subviews.flatMap { ($0 as? T).map { [$0] } ?? [] } + subviews.flatMap { $0.allSubviews(of: type) }
    }
}
