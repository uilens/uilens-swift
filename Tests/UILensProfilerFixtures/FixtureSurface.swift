import SwiftUI
import UILensCore
import UILensProfiler
import UILensProtocol
import UILensRuntime

/// A window with a story container: what a preview host gives the profiler, without the host.
@MainActor
public final class FixtureSurface: ProfileSurface {
    public let registry = StoryRegistry([SwiftUIFixtures.self, NativeFixtures.self])
    public let container = StoryContainerView()
    private var isMounted = false
    public init() {}

    public func makeInstance(_ selection: UILensProtocol.Selection) throws(WireFailure) -> StoryInstance {
        guard let story = registry.story(selection.story) else { throw WireFailure(.unknownStory, "No story \(selection.story). There are: \(registry.stories.map(\.id.value).joined(separator: ", "))") }
        let instance = StoryInstance(story, log: ActionLog(), telemetry: RenderTelemetry(), environment: selection.environment)
        let rejected = instance.args.load(selection.args)
        if let (name, reason) = rejected.first { throw WireFailure(.malformed, "\(name): \(reason)") }
        return instance
    }

    public func mount(_ instance: StoryInstance) {
        container.show(StoryHostView(instance: instance).fixedSize())
        isMounted = true
    }
    public func unmount() {
        container.clear()
        isMounted = false
    }
    public var hostView: NativeView? { isMounted ? container : nil }
}

#if os(macOS)
import AppKit

/// Shows `view` in a small window that never takes the keyboard. Close it when done.
@MainActor
public func openFixtureWindow(showing view: NSView) async -> NSWindow {
    NSApplication.shared.setActivationPolicy(.accessory)
    let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
    let window = NSPanel(contentRect: NSRect(x: screen.maxX - 340, y: screen.minY + 20, width: 320, height: 200),
                         styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
    window.title = "UILens profiler test"
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    // Above other windows, so that the window server does not call it covered.
    window.level = .floating
    window.contentView = view
    window.orderFrontRegardless()
    // The window server says with an event that the window can be seen, and never does on a locked
    // screen. A test process has nobody who handles events.
    let app = NSApplication.shared
    if !app.isRunning { app.finishLaunching() }
    let end = Date(timeIntervalSinceNow: 1)
    while !window.occlusionState.contains(.visible), Date() < end {
        if app.isRunning {
            try? await Task.sleep(for: .milliseconds(10))
        } else if let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true) {
            app.sendEvent(event)
        }
    }
    return window
}
#else
import UIKit

/// Hosts a story the way an iOS preview host does.
public final class StoryContainerView: UIView {
    private var hosted: UIHostingController<AnyView>?

    public func show(_ content: some View) {
        clear()
        let controller = UIHostingController(rootView: AnyView(content))
        controller.view.frame = bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.backgroundColor = .clear
        let parent = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        parent?.addChild(controller)
        addSubview(controller.view)
        controller.didMove(toParent: parent)
        hosted = controller
    }

    public func clear() {
        hosted?.willMove(toParent: nil)
        hosted?.view.removeFromSuperview()
        hosted?.removeFromParent()
        hosted = nil
    }
}

@MainActor
public func openFixtureWindow(showing view: UIView) async -> UIWindow {
    let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first!
    let window = UIWindow(windowScene: scene)
    let controller = UIViewController()
    view.frame = controller.view.bounds
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    controller.view.addSubview(view)
    window.rootViewController = controller
    window.isHidden = false
    return window
}
#endif
