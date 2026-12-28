#if os(macOS)
import AppKit
import SwiftUI

/// Shows a story and lets the profiler see its layout passes. No public API reports the layout of
/// somebody else's view, so a host that wants `layout.passes` mounts here and returns this view as
/// ``ProfileSurface/hostView``. Outside a profile it only hosts. macOS only: on iOS
/// `UIHostingController` owns its view, which cannot be subclassed.
public final class StoryContainerView: NSView {
    private var hosted: NSView?
    var onLayout: (() -> Void)?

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
