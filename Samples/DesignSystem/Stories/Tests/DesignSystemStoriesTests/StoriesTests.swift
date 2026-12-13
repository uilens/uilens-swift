import DesignSystemKit
import DesignSystemStories
import Foundation
import SwiftUI
import Testing
import UILensCore
import UILensManager
import UILensRuntime
#if os(macOS)
import AppKit
import DesignSystemAppKit
#endif

@MainActor
@Suite("Design system sample")
struct StoriesTests {
    let registry = StoryRegistry(DesignSystemStories.all)

    @Test func registersEveryStoryWithStableIds() throws {
        #expect(registry.issues.isEmpty)
        let ids = registry.stories.map(\.id.value)
        for expected in ["design-system/button--default", "design-system/button--app-kit", "design-system/card--default",
                         "design-system/contact-form--default", "design-system/notice--default",
                         "design-system/screens/contacts--data", "design-system/screens/contacts--error"] {
            #expect(ids.contains(expected), "missing \(expected)")
        }
        // Labels are display-only: the SwiftUI button keeps the KMP-derived ID.
        #expect(try registry.story(StoryId("design-system/button--default"))?.displayName == "SwiftUI")
    }

    @Test func recordsToolkitAndSourcePerStory() throws {
        #if os(macOS)
        #expect(try registry.story(StoryId("design-system/button--app-kit"))?.apple.source == .appkitCode)
        #expect(try registry.story(StoryId("design-system/notice--default"))?.apple.source == .xib)
        #expect(try registry.story(StoryId("design-system/notice--default"))?.apple.resource == "NoticeView.xib")
        #endif
        #expect(try registry.story(StoryId("design-system/card--default"))?.entry.args.map(\.name)
            == ["title", "message", "symbol", "accent", "showBadge", "badge", "alignment"])
        let issues = registry.stories.filter { !$0.problems.isEmpty }.map(\.id)
        #expect(issues.isEmpty, "stories with problems: \(issues)")
    }

    @Test func indexIsWrittenInKMPSchema() throws {
        let data = try registry.index().encode()
        let decoded = try StoryIndex.decode(data)
        #expect(decoded.stories.count == registry.stories.count)
    }

    #if os(macOS)
    /// Mode A on AppKit: the same NSView instance receives the new value, no rebuild or remount.
    @Test func appKitArgChangeUpdatesTheLiveView() throws {
        let state = ManagerState(registry: registry)
        state.selected = try StoryId("design-system/button--app-kit")
        let instance = try #require(state.current)
        let host = NSHostingView(rootView: StoryHostView(instance: instance))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        let button = try #require(host.firstSubview(of: DSPillButton.self))
        #expect(button.title == "Continue")
        state.set("text", .text("Pay now"))
        state.set("variant", .enumCase("danger"))
        host.layoutSubtreeIfNeeded()
        #expect(host.firstSubview(of: DSPillButton.self) === button)
        #expect(button.title == "Pay now")
        #expect(button.variant == .danger)
        state.set("enabled", .boolean(false))
        host.layoutSubtreeIfNeeded()
        #expect(!button.isEnabled)
    }

    @Test(.enabled(if: InterfaceBuilder.compiled("NoticeView", "nib"), InterfaceBuilder.reason))
    func nibStoryLoadsThroughTheNativeLoader() throws {
        let state = ManagerState(registry: registry)
        state.selected = try StoryId("design-system/notice--default")
        let instance = try #require(state.current)
        let host = NSHostingView(rootView: StoryHostView(instance: instance))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        let notice = try #require(host.firstSubview(of: NoticeView.self))
        #expect(notice.titleLabel.stringValue == "Update available")
        state.set("message", .text("Changed live"))
        host.layoutSubtreeIfNeeded()
        #expect(notice.messageLabel.stringValue == "Changed live")
    }

    @Test(.enabled(if: InterfaceBuilder.compiled("ContactForm", "storyboardc"), InterfaceBuilder.reason))
    func storyboardSceneLoadsByIdentifier() throws {
        let state = ManagerState(registry: registry)
        state.selected = try StoryId("design-system/welcome--default")
        let instance = try #require(state.current)
        let host = NSHostingView(rootView: StoryHostView(instance: instance))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        let start = try #require(host.allSubviews(of: NSButton.self).first { $0.title == "Get started" })
        state.set("greeting", .text("Hello"))
        host.layoutSubtreeIfNeeded()
        #expect(host.allSubviews(of: NSTextField.self).contains { $0.stringValue == "Hello" })
        start.performClick(nil)
        #expect(state.log.events.last?.name == "onStart")
        state.selected = try StoryId("design-system/welcome--unknown-scene")
        let bad = NSHostingView(rootView: StoryHostView(instance: try #require(state.current)))
        bad.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        bad.layoutSubtreeIfNeeded()
        #expect(bad.allSubviews(of: NSTextField.self).contains { $0.stringValue.contains("scene \"Nope\"") })
    }

    @Test func missingNibShowsAnErrorInsteadOfCrashing() throws {
        let state = ManagerState(registry: registry)
        state.selected = try StoryId("design-system/notice--missing-nib")
        let instance = try #require(state.current)
        let host = NSHostingView(rootView: StoryHostView(instance: instance))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        host.layoutSubtreeIfNeeded()
        #expect(host.firstSubview(of: NoticeView.self) == nil)
    }

    @Test func controllerStoryRoutesCallbacksToTheActionLog() throws {
        let state = ManagerState(registry: registry)
        state.selected = try StoryId("design-system/contact-form--default")
        let instance = try #require(state.current)
        let host = NSHostingView(rootView: StoryHostView(instance: instance))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        host.layoutSubtreeIfNeeded()
        let submit = try #require(host.allSubviews(of: NSButton.self).first { $0.title == "Save" })
        submit.performClick(nil)
        #expect(state.log.events.last?.name == "onSubmit")
        state.set("submitTitle", .text("Create"))
        host.layoutSubtreeIfNeeded()
        #expect(submit.title == "Create")
    }
    #endif

    /// Preview edits never touch component sources: the kit's files are identical afterwards.
    @Test func editingDoesNotWriteSources() throws {
        let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Kit/Sources")
        func fingerprint() throws -> [String: Data] {
            var out: [String: Data] = [:]
            let files = FileManager.default.enumerator(at: kit, includingPropertiesForKeys: nil)!
            for case let url as URL in files where !url.hasDirectoryPath { out[url.path] = try Data(contentsOf: url) }
            return out
        }
        let before = try fingerprint()
        #expect(!before.isEmpty)
        let state = ManagerState(registry: registry)
        for story in registry.stories {
            state.selected = story.id
            for arg in state.current?.args.all ?? [] where arg.spec.isEditable {
                if case .text = arg.current { state.set(arg.spec.name, .text("edited")) }
            }
        }
        #expect(try fingerprint() == before)
    }
}

#if os(macOS)
extension NSView {
    func allSubviews<T: NSView>(of type: T.Type) -> [T] {
        subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + $0.allSubviews(of: type) }
    }
    func firstSubview<T: NSView>(of type: T.Type) -> T? { allSubviews(of: type).first }
}
#endif

#if os(macOS)
/// SwiftPM's native build system (the default before Swift 6.4) copies .xib and .storyboard files
/// without compiling them; those stories then show a "copied without being compiled" error, which
/// `missingNibShowsAnErrorInsteadOfCrashing` covers. Swift Build and Xcode compile them.
enum InterfaceBuilder {
    static let reason: Comment = "Interface Builder files were not compiled by this build system"
    static func compiled(_ name: String, _ ext: String) -> Bool {
        DesignSystemAppKitResources.bundle.url(forResource: name, withExtension: ext) != nil
    }
}
#endif
