#if os(macOS)
import AppKit
import SwiftUI
import UILensCore

/// Mounts an existing `NSView` directly. `update` re-applies args through the view's own API;
/// `teardown` releases observers the story installed.
public struct AppKitViewContent<V: NSView>: StoryContent {
    public let source: SourceKind
    public let platforms: [ApplePlatform] = [.macOS]
    public let resource: String?
    let make: @MainActor () throws -> V
    let update: @MainActor (V) -> Void
    let teardown: @MainActor (V) -> Void

    public init(make: @escaping @MainActor () -> V, update: @escaping @MainActor (V) -> Void = { _ in },
                teardown: @escaping @MainActor (V) -> Void = { _ in }) {
        (self.source, self.resource, self.make, self.update, self.teardown) = (.appkitCode, nil, make, update, teardown)
    }

    /// Loads the first top-level `V` from a compiled nib bundled with the component module.
    public init(nib name: String, bundle: Bundle, update: @escaping @MainActor (V) -> Void = { _ in },
                teardown: @escaping @MainActor (V) -> Void = { _ in }) {
        self.source = .xib
        self.resource = "\(name).xib"
        self.make = {
            // NSNib raises an Objective-C exception (not nil) for a missing nib on current macOS,
            // which Swift cannot catch, so the resource is checked first.
            guard bundle.url(forResource: name, withExtension: "nib") != nil, let nib = NSNib(nibNamed: name, bundle: bundle) else {
                throw HostError.missing(name, compiled: "nib", source: "xib", in: bundle)
            }
            var objects: NSArray?
            guard nib.instantiate(withOwner: nil, topLevelObjects: &objects), let view = objects?.compactMap({ $0 as? V }).first else {
                throw HostError.missingResource("a top-level \(V.self) in \(name).nib")
            }
            return view
        }
        (self.update, self.teardown) = (update, teardown)
    }

    public func host(_ instance: StoryInstance) -> AnyView {
        AnyView(AppKitViewHost(make: { try make() }, update: { update($0 as! V) }, teardown: { teardown($0 as! V) },
                               version: instance.args.version, environment: instance.environment))
    }
}

/// Mounts an existing `NSViewController` with proper parent containment.
public struct AppKitControllerContent<C: NSViewController>: StoryContent {
    public let source: SourceKind
    public let platforms: [ApplePlatform] = [.macOS]
    public let resource: String?
    let make: @MainActor () throws -> C
    let update: @MainActor (C) -> Void

    public init(make: @escaping @MainActor () -> C, update: @escaping @MainActor (C) -> Void = { _ in }) {
        (self.source, self.resource, self.make, self.update) = (.appkitCode, nil, make, update)
    }

    /// Instantiates a scene from a compiled storyboard bundled with the component module.
    public init(storyboard name: String, identifier: String, bundle: Bundle, update: @escaping @MainActor (C) -> Void = { _ in }) {
        self.source = .storyboard
        self.resource = "\(name).storyboard#\(identifier)"
        self.make = {
            // An unknown identifier raises an uncatchable exception, so the compiled storyboard's
            // own scene table is checked first.
            try checkStoryboard(name, identifier: identifier, bundle: bundle, key: "NSViewControllerIdentifiersToNibNames")
            let board = NSStoryboard(name: name, bundle: bundle)
            guard let controller = board.instantiateController(withIdentifier: identifier) as? C else {
                throw HostError.missingResource("scene \"\(identifier)\" of type \(C.self) in \(name).storyboard")
            }
            return controller
        }
        self.update = update
    }

    public func host(_ instance: StoryInstance) -> AnyView {
        AnyView(AppKitControllerHost(make: { try make() }, update: { update($0 as! C) },
                                     version: instance.args.version, environment: instance.environment))
    }
}

/// Shorthands for story bodies.
@MainActor public func appKitView<V: NSView>(_ make: @escaping @MainActor () -> V, update: @escaping @MainActor (V) -> Void = { _ in }) -> AppKitViewContent<V> {
    AppKitViewContent(make: make, update: update)
}

@MainActor public func appKitController<C: NSViewController>(_ make: @escaping @MainActor () -> C, update: @escaping @MainActor (C) -> Void = { _ in }) -> AppKitControllerContent<C> {
    AppKitControllerContent(make: make, update: update)
}

/// Confirms a compiled storyboard exists and lists `identifier` among its scenes.
func checkStoryboard(_ name: String, identifier: String, bundle: Bundle, key: String) throws {
    guard let url = bundle.url(forResource: name, withExtension: "storyboardc") else {
        throw HostError.missing(name, compiled: "storyboardc", source: "storyboard", in: bundle)
    }
    let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
    guard let scenes = info?[key] as? [String: Any], scenes[identifier] != nil else {
        throw HostError.missingResource("scene \"\(identifier)\" in \(name).storyboard")
    }
}

enum HostError: Error, CustomStringConvertible {
    case missingResource(String)
    var description: String {
        switch self { case .missingResource(let what): "Missing resource: \(what)" }
    }

    /// A compiled Interface Builder file is missing. When the source file sits in the bundle
    /// instead, SwiftPM's native build system copied it as it is (before Swift 6.4 that is the
    /// default for `swift build`), and the fix is a build that compiles it, not a new file.
    static func missing(_ name: String, compiled: String, source: String, in bundle: Bundle) -> HostError {
        let where_ = bundle.bundleURL.lastPathComponent
        guard bundle.url(forResource: name, withExtension: source) != nil else { return .missingResource("\(name).\(compiled) in \(where_)") }
        return .missingResource("\(name).\(compiled) in \(where_): \(name).\(source) was copied without being compiled. "
            + "Build with Swift Build (the default from Swift 6.4, or swift build --build-system swiftbuild) or with Xcode")
    }
}

extension StoryEnvironment.Appearance {
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

// A plain label, not a nested NSHostingView: hosting SwiftUI inside a representable that is
// itself being sized raises an AppKit layout exception.
@MainActor private func failureView(_ error: Error) -> NSView {
    let label = NSTextField(wrappingLabelWithString: "Cannot load this story\n\(error)")
    label.textColor = .systemRed
    label.alignment = .center
    label.preferredMaxLayoutWidth = 360
    label.setAccessibilityIdentifier("uilens.story.loadError")
    return label
}

private struct AppKitViewHost: NSViewRepresentable {
    let make: @MainActor () throws -> NSView
    let update: @MainActor (NSView) -> Void
    let teardown: @MainActor (NSView) -> Void
    let version: Int
    let environment: StoryEnvironment

    final class Coordinator { var story: NSView?; var teardown: (@MainActor (NSView) -> Void)? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        do {
            let view = try make()
            context.coordinator.story = view
            context.coordinator.teardown = teardown
            return view
        } catch {
            return failureView(error)
        }
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let story = context.coordinator.story else { return }
        story.appearance = environment.appearance.nsAppearance
        story.userInterfaceLayoutDirection = environment.rightToLeft ? .rightToLeft : .leftToRight
        update(story)
        story.invalidateIntrinsicContentSize()
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let story = coordinator.story { coordinator.teardown?(story) }
        coordinator.story = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        nsView.storyFittingSize(proposal)
    }
}

private struct AppKitControllerHost: NSViewControllerRepresentable {
    let make: @MainActor () throws -> NSViewController
    let update: @MainActor (NSViewController) -> Void
    let version: Int
    let environment: StoryEnvironment

    final class Coordinator { var story: NSViewController? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSViewController(context: Context) -> NSViewController {
        do {
            let controller = try make()
            context.coordinator.story = controller
            return controller
        } catch {
            let fallback = NSViewController()
            fallback.view = failureView(error)
            return fallback
        }
    }

    func updateNSViewController(_ controller: NSViewController, context: Context) {
        guard let story = context.coordinator.story else { return }
        story.view.appearance = environment.appearance.nsAppearance
        story.view.userInterfaceLayoutDirection = environment.rightToLeft ? .rightToLeft : .leftToRight
        update(story)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: NSViewController, context: Context) -> CGSize? {
        let preferred = nsViewController.preferredContentSize
        return preferred.width > 0 && preferred.height > 0 ? preferred : nsViewController.view.storyFittingSize(proposal)
    }
}

extension NSView {
    /// Native views report size in different ways; prefer Auto Layout, then intrinsic size, then frame.
    func storyFittingSize(_ proposal: ProposedViewSize) -> CGSize {
        let fitting = fittingSize
        if fitting.width > 0, fitting.height > 0 { return fitting }
        let intrinsic = intrinsicContentSize
        let w = intrinsic.width > 0 ? intrinsic.width : (proposal.width ?? frame.width)
        let h = intrinsic.height > 0 ? intrinsic.height : (proposal.height ?? frame.height)
        return CGSize(width: max(w, 1), height: max(h, 1))
    }
}
#endif
