import QuartzCore
import SwiftUI

/// The real clock, run loop, display link and process counters.
///
/// When a change was committed is found with a probe: an empty view beside the story, marked as
/// needing layout. It is laid out in the same pass over the window as the story, and Core Animation
/// commits before the run loop gets to its next boundary. Waiting for the end of the run-loop turn
/// alone is not enough on macOS, where layout may wait for the next display cycle, some turns later.
@MainActor
final class LiveSystem: NSObject, ProfileSystem {
    var onLayout: ((Double) -> Void)?
    var onTurn: ((_ start: Double, _ end: Double) -> Void)?
    var onRefresh: (() -> Void)?
    var refreshes: [Refresh] = []
    var now: Double { CACurrentMediaTime() }

    private enum Awaited { case commit(view: () -> NativeView?), turnEnd, refresh(after: Double), time }
    private var awaited: (what: Awaited, id: Int, continuation: CheckedContinuation<Double?, Never>)?
    private var lastWait = 0
    private var probeState = ProbeState.idle
    private enum ProbeState { case idle, marked, laidOut }
    /// When the probe was last laid out, until that is reported.
    private var layoutEnd: Double?

    private let probe = ProbeView(frame: .zero)
    private weak var window: NativeWindow?
    private var link: CADisplayLink?
    private var observers: [CFRunLoopObserver] = []
    private var turnStart: Double?
    private var timer: (any DispatchSourceTimer)?

    func start() {
        // First of all observers when the thread wakes, last when it goes to sleep, so that a turn
        // includes the commit Core Animation makes from an observer of its own.
        observe([.afterWaiting], order: .min) { $0.turnStart = $0.now }
        observe([.beforeTimers], order: .min) { $0.boundary(sleeping: false) }
        observe([.beforeWaiting], order: .max) { $0.boundary(sleeping: true) }
        // AppKit leaves the run loop to handle an event, so what follows an exit is still work.
        observe([.exit], order: .max) { $0.boundary(sleeping: false) }
        turnStart = now
        probe.onLayout = { [weak self] in
            guard let self, probeState != .idle else { return }
            probeState = .laidOut
            layoutEnd = now
            if probe.isLastPass { reportLayout() }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.answer(nil) } }
        timer.resume()
        self.timer = timer
        followScreen()
    }

    func stop() {
        observers.forEach { CFRunLoopRemoveObserver(CFRunLoopGetMain(), $0, .commonModes) }
        observers = []
        link?.invalidate()
        link = nil
        timer?.cancel()
        timer = nil
        probe.removeFromSuperview()
        #if os(macOS)
        container?.onLayout = nil
        #endif
        answer(nil)
    }

    func commit(of view: @escaping () -> NativeView?, until: Double) async -> Double? {
        // At once, since the container may lay out before the first boundary.
        if let shown = view() { follow(shown) }
        (probeState, layoutEnd) = (.idle, nil)
        return await wait(for: .commit(view: view), until: until)
    }

    func turnEnd(until: Double) async -> Double? { await wait(for: .turnEnd, until: until) }

    func refresh(after time: Double, until: Double) async -> Double? {
        if isVisible, let seen = refreshes.first(where: { $0.shown >= time }) { return seen.shown }
        return await wait(for: .refresh(after: time), until: until)
    }

    func sleep(until: Double) async { _ = await wait(for: .time, until: until) }

    func usage() -> ProcessUsage? { .current() }

    // MARK: Waiting

    /// The profiler does one thing at a time, so there is at most one waiter.
    private func wait(for what: Awaited, until: Double) async -> Double? {
        lastWait += 1
        let id = lastWait
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: nil) }
                awaited = (what, id, continuation)
                timer?.schedule(deadline: .now() + max(until - now, 0), leeway: .milliseconds(1))
            }
        } onCancel: {
            Task { @MainActor in if self.awaited?.id == id { self.answer(nil) } }
        }
    }

    private func answer(_ time: Double?) {
        guard let waiter = awaited else { return }
        awaited = nil
        timer?.schedule(deadline: .distantFuture)
        waiter.continuation.resume(returning: time)
    }

    // MARK: Run loop

    private func observe(_ activity: CFRunLoopActivity, order: CFIndex, _ body: @escaping @MainActor (LiveSystem) -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { [weak self] _, _ in
            MainActor.assumeIsolated { if let self { body(self) } }
        }
        guard let observer else { return }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        observers.append(observer)
    }

    /// The main thread is back in its run loop: whatever ran since the last boundary is over.
    private func boundary(sleeping: Bool) {
        let time = now
        if let turnStart { onTurn?(turnStart, time) }
        turnStart = sleeping ? nil : time
        if case .turnEnd? = awaited?.what { return answer(time) }
        guard case .commit(let view)? = awaited?.what else { return }
        switch probeState {
        case .laidOut:
            reportLayout()
            probeState = .idle
            answer(time)
        case .marked: break
        // Marked only at the first boundary after the change: a layout the story forced inside its
        // own handler must not pass for the one that is committed.
        case .idle: mark(view)
        }
    }

    private func reportLayout() {
        if let layoutEnd { onLayout?(layoutEnd) }
        layoutEnd = nil
    }

    private func mark(_ view: () -> NativeView?) {
        guard let shown = view() else { return }
        follow(shown)
        guard let root = window?.probeRoot else { return }
        // The last subview is laid out last, so the end of its layout is the end of the pass, native
        // subviews of the story included.
        if root.subviews.last !== probe { root.addSubview(probe) }
        probeState = .marked
        probe.requestLayout()
    }

    // MARK: Display

    private func follow(_ view: NativeView) {
        #if os(macOS)
        if container !== view {
            container?.onLayout = nil
            container = view as? any LayoutReporting
            container?.onLayout = { [weak self] in self?.passes += 1 }
        }
        #endif
        if let shown = view.window, shown !== window {
            window = shown
            followScreen()
        }
    }

    @objc private func displayDidRefresh(_ link: CADisplayLink) {
        refreshes.append(Refresh(shown: link.timestamp, due: link.targetTimestamp))
        onRefresh?()
        if case .refresh(let time)? = awaited?.what, isVisible, link.timestamp >= time { answer(link.timestamp) }
    }

    #if os(macOS)
    private weak var container: (any LayoutReporting)?
    private var passes = 0
    var layoutPasses: Int? {
        get { container == nil ? nil : passes }
        set { passes = newValue ?? 0 }
    }
    private var screen: NSScreen?
    private func followScreen() {
        let shown = window?.screen ?? NSScreen.main
        guard link == nil || shown != screen else { return }
        link?.invalidate()
        // The screen's link rather than the window's: it can run before the first mount, so the
        // first iteration does not pay for starting it. Visibility is checked separately.
        link = shown?.displayLink(target: self, selector: #selector(displayDidRefresh))
        link?.add(to: .main, forMode: .common)
        screen = shown
    }
    private var isVisible: Bool { window?.occlusionState.contains(.visible) ?? false }
    #else
    var layoutPasses: Int? { get { nil } set {} }
    private func followScreen() {
        guard link == nil else { return }
        link = CADisplayLink(target: self, selector: #selector(displayDidRefresh))
        link?.add(to: .main, forMode: .common)
    }
    private var isVisible: Bool { window?.isHidden == false && UIApplication.shared.applicationState != .background }
    #endif
}

#if os(macOS)
typealias NativeWindow = NSWindow
extension NSWindow { fileprivate var probeRoot: NSView? { contentView } }

private final class ProbeView: NSView {
    var onLayout: (() -> Void)?
    let isLastPass = true
    func requestLayout() { needsLayout = true }
    override func layout() { super.layout(); onLayout?() }
}
#else
typealias NativeWindow = UIWindow
extension UIWindow { fileprivate var probeRoot: UIView? { self } }

private final class ProbeView: UIView {
    var onLayout: (() -> Void)?
    // UIKit lays views out level by level, and repeats that for the views a pass has added, such as a
    // native view inside SwiftUI. Asking again in every pass gives the probe a turn after them; the
    // number covers views nested in each other that many times.
    private var passes = 0
    var isLastPass: Bool { passes == 0 }
    func requestLayout() {
        passes = 8
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if passes > 0 { passes -= 1 }
        if passes > 0 { setNeedsLayout() }
        onLayout?()
    }
}
#endif
