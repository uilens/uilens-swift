#if os(macOS)
import AppKit
import SwiftUI
import UILensCore
import UILensProfiler
import UILensProtocol
import UILensRuntime

/// The story in its interactive window. The window stays with the desktop's without belonging to it:
/// macOS has no public way to put a view of one process into a window of another.
@MainActor
final class PreviewStage {
    static let capabilities: [Capability] = [.previewWindow]

    let storyView: NSView
    private let hosting = StoryHostingView(rootView: StageContent(instance: nil))
    private let window: NSWindow
    private let canvas: CenteringView
    /// The desktop is this process's parent, as nothing else sets the variables it was started with.
    private let desktop = getppid()
    private var observer: (any NSObjectProtocol)?
    private var isMeasuring = false
    /// Whether the window stays when a measurement that needed it is over.
    private var isWanted = false

    init(title: String) {
        storyView = hosting
        canvas = CenteringView(content: hosting)
        let scroll = NSScrollView()
        scroll.documentView = canvas
        (scroll.hasVerticalScroller, scroll.hasHorizontalScroller, scroll.autohidesScrollers) = (true, true, true)
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 360),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "\(title) — Interactive Preview"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // A fade that is held back, such as behind the lock screen, would leave the window up.
        window.animationBehavior = .none
        window.contentView = scroll
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followDesktop() }
        }
    }

    var environment = StoryEnvironment() {
        didSet {
            window.appearance = switch environment.appearance {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    func show(_ instance: StoryInstance?) {
        hosting.rootView = StageContent(instance: instance)
        canvas.needsLayout = true
    }

    var contentSize: CGSize { storyView.fittingSize }
    var scale: Double { window.backingScaleFactor }

    // MARK: Window

    func place(_ placement: UILensProtocol.WindowPlacement) {
        isWanted = placement.visible
        guard placement.visible else {
            if !isMeasuring { window.orderOut(nil) }
            return
        }
        let main = NSScreen.screens.first?.frame ?? .zero
        // Numbers from the wire: a window that is off every screen or without an area cannot be found again.
        let size = CGSize(width: min(max(placement.width, 160), 8192), height: min(max(placement.height, 120), 8192))
        var frame = window.frameRect(forContentRect: CGRect(origin: .zero, size: size))
        frame.origin = CGPoint(x: placement.x, y: main.maxY - placement.y - frame.height)
        if frame.origin.x.isFinite, frame.origin.y.isFinite, NSScreen.screens.contains(where: { $0.frame.intersects(frame) }) {
            window.setFrame(frame, display: true)
        } else {
            window.center()
        }
        if placement.raise || !window.isVisible { window.orderFrontRegardless() }
        followDesktop()
    }

    /// The system draws no frames for a window that nobody can see, so there is nothing to measure
    /// in it. Puts the window in front of everything, without taking the focus.
    func beginMeasuring() async {
        isWanted = window.isVisible
        isMeasuring = true
        if !isWanted { window.center() }
        window.level = .floating
        window.orderFrontRegardless()
        // The window server tells a moment later. Behind the lock screen it never does, and then the
        // report says that frames were not available.
        for _ in 0..<50 where !window.occlusionState.contains(.visible) { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func endMeasuring() {
        isMeasuring = false
        if isWanted { followDesktop() } else { window.orderOut(nil) }
    }

    /// Above the desktop while the person works in it, so that using a control does not bury the
    /// preview. In any other app it is an ordinary window, right above the desktop's.
    private func followDesktop() {
        guard !isMeasuring, window.isVisible, let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        guard front != desktop, front != getpid() else { window.level = .floating; return }
        guard window.level != .normal else { return }
        window.level = .normal
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let below = list.first { ($0[kCGWindowOwnerPID] as? pid_t) == desktop && ($0[kCGWindowLayer] as? Int) == 0 }
        if let number = below?[kCGWindowNumber] as? Int { window.order(.above, relativeTo: number) } else { window.orderBack(nil) }
    }

    // MARK: Drawing

    /// Lays out and commits, then waits for the next turn of the main queue.
    func commit() async {
        canvas.needsLayout = true
        canvas.layoutSubtreeIfNeeded()
        CATransaction.flush()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    /// Native views appear on the run-loop turns after SwiftUI asked for them.
    func settle() async {
        for _ in 0..<3 {
            await commit()
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    func capture() throws(WireFailure) -> Data {
        let bounds = storyView.bounds
        guard bounds.width >= 1, bounds.height >= 1 else { throw WireFailure(.storyFailed, "The story has no size, so there is nothing to capture") }
        guard bounds.width * scale <= 16384, bounds.height * scale <= 16384, let bitmap = storyView.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw WireFailure(.storyFailed, "A story of \(Int(bounds.width))×\(Int(bounds.height)) points is too large to capture")
        }
        storyView.cacheDisplay(in: bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw WireFailure(.internalError, "The capture could not be written as PNG") }
        return png
    }
}

/// Tells the canvas when the story wants another size, such as after a longer title.
private final class StoryHostingView: NSHostingView<StageContent>, LayoutReporting {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        superview?.needsLayout = true
    }
}

/// Keeps the story in the middle of the window, or scrollable when it is larger.
private final class CenteringView: NSView {
    private let content: NSView
    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        addSubview(content)
    }
    required init?(coder: NSCoder) { fatalError("Made in code only") }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let size = content.fittingSize, room = enclosingScrollView?.contentView.bounds.size ?? size
        setFrameSize(CGSize(width: max(size.width, room.width), height: max(size.height, room.height)))
        content.frame = CGRect(x: ((frame.width - size.width) / 2).rounded(), y: ((frame.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override func viewDidMoveToSuperview() {
        guard let clip = superview else { return }
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: clip)
    }
    @objc private func resized() { needsLayout = true }
}
#endif
