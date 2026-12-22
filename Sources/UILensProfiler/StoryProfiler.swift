import SwiftUI
import UILensCore
import UILensProtocol
import UILensRuntime

#if os(macOS)
import AppKit
public typealias NativeView = NSView
#else
import UIKit
public typealias NativeView = UIView
#endif

/// Where the profiler shows a story. The preview host gives it the real preview window, so what is
/// measured is what the person sees.
@MainActor
public protocol ProfileSurface: AnyObject {
    /// A new instance with these args and this environment; the story is not shown yet.
    func makeInstance(_ selection: UILensProtocol.Selection) throws(WireFailure) -> StoryInstance
    /// Shows the story in place of the current one.
    func mount(_ instance: StoryInstance)
    func unmount()
    /// The native view that contains the mounted story; nil while nothing is mounted.
    var hostView: NativeView? { get }
}

/// Measures one story at a time inside this process.
@MainActor
public final class StoryProfiler {
    let surface: any ProfileSurface
    let context: ProfileContext
    public init(surface: any ProfileSurface, context: ProfileContext) { (self.surface, self.context) = (surface, context) }

    /// Runs until done, cancelled (by cancelling the task) or timed out, and always reports what was
    /// collected. Throws only when the run could not start.
    public func run(_ request: ProfileRequest, progress: @escaping @MainActor (_ completed: Int, _ total: Int) -> Void) async throws(WireFailure) -> ProfileReport {
        throw WireFailure(.unsupported, "Not implemented yet (T10.1)")
    }
}
