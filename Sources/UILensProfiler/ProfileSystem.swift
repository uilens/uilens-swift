import Darwin

/// One callback of a display link. All times are seconds on the clock of ``ProfileSystem/now``.
struct Refresh: Equatable {
    /// The display refresh this callback belongs to.
    var shown: Double
    /// When the next refresh is due.
    var due: Double
}

struct ProcessUsage: Equatable {
    var cpuSeconds: Double
    var footprintBytes: Double
}

/// The clock and every source of samples. The profiler reads the running system only through this,
/// so tests drive it with a scripted clock.
@MainActor
protocol ProfileSystem: AnyObject {
    /// Seconds on a monotonic clock that stops while the machine sleeps.
    var now: Double { get }
    /// Layout passes of the mounted story since the last reset to zero; nil where no hook sees them.
    var layoutPasses: Int? { get set }
    /// Called with the end of the window's first layout pass after ``commit(of:until:)`` was asked.
    var onLayout: ((Double) -> Void)? { get set }
    /// Called with every stretch in which the main thread did not get back to its run loop.
    var onTurn: ((_ start: Double, _ end: Double) -> Void)? { get set }
    var onRefresh: (() -> Void)? { get set }
    /// Refreshes since the last time the profiler cleared them, oldest first.
    var refreshes: [Refresh] { get set }

    func start()
    func stop()
    /// Waits until the changes made so far were laid out and committed, and returns when that was.
    /// `view` is asked until it has an answer, since a surface may mount in a later turn. Nil at
    /// `until`, or when the task is cancelled.
    func commit(of view: @escaping () -> NativeView?, until: Double) async -> Double?
    /// Waits until the main thread is back in its run loop. Nil at `until`, or when cancelled.
    func turnEnd(until: Double) async -> Double?
    /// The first display refresh at or after `time`. Nil at `until`, when cancelled, or while the
    /// window is not visible.
    func refresh(after time: Double, until: Double) async -> Double?
    func sleep(until: Double) async
    func usage() -> ProcessUsage?
}

extension ProcessUsage {
    /// CPU time of every thread this process ever had, and its physical footprint: the number
    /// Activity Monitor and Xcode call Memory.
    static func current() -> ProcessUsage? {
        var times = rusage()
        guard getrusage(RUSAGE_SELF, &times) == 0 else { return nil }
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return ProcessUsage(cpuSeconds: seconds(times.ru_utime) + seconds(times.ru_stime), footprintBytes: Double(info.phys_footprint))
    }
}
