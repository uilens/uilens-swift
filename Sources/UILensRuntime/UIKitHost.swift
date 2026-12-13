#if os(iOS)
import UIKit
import SwiftUI
import UILensCore

/// Mounts an existing `UIView` directly. `update` re-applies args through the view's own API;
/// `teardown` releases observers the story installed.
public struct UIKitViewContent<V: UIView>: StoryContent {
    public let source: SourceKind
    public let platforms: [ApplePlatform] = [.iOS, .iPadOS]
    public let resource: String?
    let make: @MainActor () throws -> V
    let update: @MainActor (V) -> Void
    let teardown: @MainActor (V) -> Void

    public init(make: @escaping @MainActor () -> V, update: @escaping @MainActor (V) -> Void = { _ in },
                teardown: @escaping @MainActor (V) -> Void = { _ in }) {
        (self.source, self.resource, self.make, self.update, self.teardown) = (.uikitCode, nil, make, update, teardown)
    }

    /// Loads the first top-level `V` from a compiled nib bundled with the component module.
    public init(nib name: String, bundle: Bundle, update: @escaping @MainActor (V) -> Void = { _ in },
                teardown: @escaping @MainActor (V) -> Void = { _ in }) {
        self.source = .xib
        self.resource = "\(name).xib"
        self.make = {
            guard bundle.url(forResource: name, withExtension: "nib") != nil else { throw UIKitHostError.missingResource("\(name).nib in \(bundle.bundleURL.lastPathComponent)") }
            let objects = UINib(nibName: name, bundle: bundle).instantiate(withOwner: nil)
            guard let view = objects.compactMap({ $0 as? V }).first else {
                throw UIKitHostError.missingResource("a top-level \(V.self) in \(name).nib")
            }
            return view
        }
        (self.update, self.teardown) = (update, teardown)
    }

    public func host(_ instance: StoryInstance) -> AnyView {
        AnyView(UIKitViewHost(make: { try make() }, update: { update($0 as! V) }, teardown: { teardown($0 as! V) },
                               version: instance.args.version, environment: instance.environment))
    }
}

/// Mounts an existing `UIViewController` with proper parent containment.
public struct UIKitControllerContent<C: UIViewController>: StoryContent {
    public let source: SourceKind
    public let platforms: [ApplePlatform] = [.iOS, .iPadOS]
    public let resource: String?
    let make: @MainActor () throws -> C
    let update: @MainActor (C) -> Void

    public init(make: @escaping @MainActor () -> C, update: @escaping @MainActor (C) -> Void = { _ in }) {
        (self.source, self.resource, self.make, self.update) = (.uikitCode, nil, make, update)
    }

    /// Instantiates a scene from a compiled storyboard bundled with the component module.
    public init(storyboard name: String, identifier: String, bundle: Bundle, update: @escaping @MainActor (C) -> Void = { _ in }) {
        self.source = .storyboard
        self.resource = "\(name).storyboard#\(identifier)"
        self.make = {
            // An unknown identifier raises an uncatchable exception, so the compiled storyboard's
            // own scene table is checked first.
            try checkUIStoryboard(name, identifier: identifier, bundle: bundle)
            let board = UIStoryboard(name: name, bundle: bundle)
            guard let controller = board.instantiateViewController(withIdentifier: identifier) as? C else {
                throw UIKitHostError.missingResource("scene \"\(identifier)\" of type \(C.self) in \(name).storyboard")
            }
            return controller
        }
        self.update = update
    }

    public func host(_ instance: StoryInstance) -> AnyView {
        AnyView(UIKitControllerHost(make: { try make() }, update: { update($0 as! C) },
                                     version: instance.args.version, environment: instance.environment))
    }
}

/// Shorthands for story bodies.
@MainActor public func uiKitView<V: UIView>(_ make: @escaping @MainActor () -> V, update: @escaping @MainActor (V) -> Void = { _ in }) -> UIKitViewContent<V> {
    UIKitViewContent(make: make, update: update)
}

@MainActor public func uiKitController<C: UIViewController>(_ make: @escaping @MainActor () -> C, update: @escaping @MainActor (C) -> Void = { _ in }) -> UIKitControllerContent<C> {
    UIKitControllerContent(make: make, update: update)
}

func checkUIStoryboard(_ name: String, identifier: String, bundle: Bundle) throws {
    guard let url = bundle.url(forResource: name, withExtension: "storyboardc") else {
        throw UIKitHostError.missingResource("\(name).storyboardc in \(bundle.bundleURL.lastPathComponent)")
    }
    let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
    guard let scenes = info?["UIViewControllerIdentifiersToNibNames"] as? [String: Any], scenes[identifier] != nil else {
        throw UIKitHostError.missingResource("scene \"\(identifier)\" in \(name).storyboard")
    }
}

enum UIKitHostError: Error, CustomStringConvertible {
    case missingResource(String)
    var description: String {
        switch self { case .missingResource(let what): "Missing resource: \(what)" }
    }
}

extension StoryEnvironment.Appearance {
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

// A plain label, not a nested hosting controller's view, which would have no parent controller.
@MainActor private func failureView(_ error: Error) -> UIView {
    let label = UILabel()
    label.text = "Cannot load this story\n\(error)"
    label.textColor = .systemRed
    label.numberOfLines = 0
    label.textAlignment = .center
    label.preferredMaxLayoutWidth = 360
    label.accessibilityIdentifier = "uilens.story.loadError"
    return label
}

private struct UIKitViewHost: UIViewRepresentable {
    let make: @MainActor () throws -> UIView
    let update: @MainActor (UIView) -> Void
    let teardown: @MainActor (UIView) -> Void
    let version: Int
    let environment: StoryEnvironment

    final class Coordinator { var story: UIView?; var teardown: (@MainActor (UIView) -> Void)? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        do {
            let view = try make()
            context.coordinator.story = view
            context.coordinator.teardown = teardown
            return view
        } catch {
            return failureView(error)
        }
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let story = context.coordinator.story else { return }
        story.overrideUserInterfaceStyle = environment.appearance.interfaceStyle
        story.semanticContentAttribute = environment.rightToLeft ? .forceRightToLeft : .forceLeftToRight
        update(story)
        story.invalidateIntrinsicContentSize()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        if let story = coordinator.story { coordinator.teardown?(story) }
        coordinator.story = nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        uiView.storyFittingSize(proposal)
    }
}

private struct UIKitControllerHost: UIViewControllerRepresentable {
    let make: @MainActor () throws -> UIViewController
    let update: @MainActor (UIViewController) -> Void
    let version: Int
    let environment: StoryEnvironment

    final class Coordinator { var story: UIViewController? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        do {
            let controller = try make()
            context.coordinator.story = controller
            return controller
        } catch {
            let fallback = UIViewController()
            fallback.view = failureView(error)
            return fallback
        }
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        guard let story = context.coordinator.story else { return }
        story.overrideUserInterfaceStyle = environment.appearance.interfaceStyle
        story.view.semanticContentAttribute = environment.rightToLeft ? .forceRightToLeft : .forceLeftToRight
        update(story)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewController, context: Context) -> CGSize? {
        let preferred = uiViewController.preferredContentSize
        return preferred.width > 0 && preferred.height > 0 ? preferred : uiViewController.view.storyFittingSize(proposal)
    }
}

extension UIView {
    /// Native views report size in different ways; prefer Auto Layout, then intrinsic size, then frame.
    func storyFittingSize(_ proposal: ProposedViewSize) -> CGSize {
        let fitting = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        if fitting.width > 0, fitting.height > 0 { return fitting }
        let intrinsic = intrinsicContentSize
        let w = intrinsic.width > 0 ? intrinsic.width : (proposal.width ?? frame.width)
        let h = intrinsic.height > 0 ? intrinsic.height : (proposal.height ?? frame.height)
        return CGSize(width: max(w, 1), height: max(h, 1))
    }
}
#endif
