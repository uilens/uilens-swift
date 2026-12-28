#if os(macOS)
import AppKit
import SwiftUI

/// A host view that tells when it was laid out. No public API reports the layout of somebody else's
/// view, so a host that wants `layout.passes` returns such a view as ``ProfileSurface/hostView``.
/// macOS only: on iOS `UIHostingController` owns its view, which cannot be subclassed.
@MainActor
public protocol LayoutReporting: NSView {
    /// Set by the profiler for the time of a profile, otherwise nil. Call it after every layout.
    var onLayout: (() -> Void)? { get set }
}

/// Shows a story and lets the profiler see its layout passes, for a host without a view of its own.
public final class StoryContainerView: NSView, LayoutReporting {
    private var hosted: NSView?
    public var onLayout: (() -> Void)?

    public func show(_ content: some View) {
        clear()
        let view = LayoutReportingView(rootView: AnyView(content))
        view.onLayout = { [weak self] in self?.onLayout?() }
        // The host decides how large the preview is; the story must not resize its window.
        view.sizingOptions = []
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        hosted = view
    }

    public func clear() {
        hosted?.removeFromSuperview()
        hosted = nil
    }
}

private final class LayoutReportingView: NSHostingView<AnyView> {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }
}
#endif
