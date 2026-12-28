import UILensProtocol

/// What a metric means. `definition` travels in the report; `docs/profiling.md` says the same with
/// more room.
struct Metric {
    let id: MetricId
    let title: String
    let unit: MetricUnit
    /// Shown by Instruments. Signpost names must be literals.
    let signpost: StaticString?
    let definition: String
    /// How good a value is when there is one.
    let quality: Availability

    private init(_ id: MetricId, _ title: String, _ unit: MetricUnit, _ signpost: StaticString? = nil, _ definition: String, _ quality: Availability = .measured) {
        (self.id, self.title, self.unit, self.signpost, self.definition, self.quality) = (id, title, unit, signpost, definition, quality)
    }

    private static let runLoop = Availability.estimated("The run-loop boundary after the layout pass; Core Animation has handed the frame over by then. Not a GPU timestamp")
    private static let display = Availability.estimated("The first display-link refresh at or after the commit; the window server or the GPU may show the frame later. Not a GPU timestamp")

    static let mount: [Metric] = [
        Metric(.mountCreate, "Instance creation", .milliseconds, "mount.create",
               "From asking the host for a story instance until it returns: runs the story body and applies args. Native views are made later, during the mount"),
        Metric(.mountLayout, "Mount to first layout", .milliseconds, "mount.layout",
               "From the call that shows the story to the end of the window's first layout pass with it. Includes making the native views, SwiftUI's first body evaluation, and waiting for the display cycle in which AppKit lays out"),
        Metric(.mountCommit, "Mount to first commit", .milliseconds, "mount.commit",
               "From the call that shows the story to the first run-loop boundary after the window was laid out with it", runLoop),
        Metric(.mountFrame, "Mount to first displayed frame", .milliseconds, "mount.frame",
               "From the call that shows the story to the timestamp of the first display refresh at or after the commit", display),
        Metric(.mountReady, "Mount to ready for interaction", .milliseconds, "mount.ready",
               "From the call that shows the story to the first main-queue turn after the commit",
               .estimated("The earliest moment the main thread could take an input event. Work the story starts later, such as loading in a task, is not waited for")),
        Metric(.mountTeardown, "Teardown", .milliseconds, "mount.teardown",
               "From the call that removes the story until the main thread is back in its run loop: taking the views out, freeing them and the instance. The empty window is drawn later"),
    ]

    static let update: [Metric] = [
        Metric(.updateHandler, "Change handler", .milliseconds, "update.handler",
               "The synchronous part: from setting the arg, or calling the interaction, until that call returns"),
        Metric(.updateLayout, "Change to layout", .milliseconds, "update.layout",
               "From the start of the change to the end of the window's next layout pass. Includes waiting for the display cycle in which AppKit lays out"),
        Metric(.updateCommit, "Change to commit", .milliseconds, "update.commit",
               "From the start of the change to the first run-loop boundary after the window was laid out again", runLoop),
        Metric(.updateFrame, "Change to displayed frame", .milliseconds, "update.frame",
               "From the start of the change to the timestamp of the first display refresh at or after the commit", display),
    ]

    private static let mainOnly = Availability.estimated("Refreshes the main thread was too late for. Animations Core Animation runs in the render server go on without it, and a frame the GPU finishes late is not seen")
    static let frames: [Metric] = [
        Metric(.frameInterval, "Frame interval", .milliseconds,
               "Time between the timestamps of consecutive display-link callbacks on the main thread, one sample per interval"),
        Metric(.frameRate, "Frame rate", .framesPerSecond,
               "Display-link callbacks on the main thread per second of the watched time"),
        Metric(.framesDropped, "Dropped frames", .count,
               "Refreshes between two consecutive callbacks beyond the one that was due; a callback is late when it comes more than half a refresh after the due time", mainOnly),
        Metric(.frameHitch, "Hitch time", .milliseconds,
               "Sum over late callbacks of the time between the refresh that was due and the one that came", mainOnly),
    ]

    static let always: [Metric] = [
        Metric(.mainLongestTurn, "Longest main-thread turn", .milliseconds,
               "The longest stretch of the iteration in which the main thread did not get back to its run loop, the profiler's own work included"),
        Metric(.mainBusy, "Main-thread busy time", .milliseconds,
               "Sum of all stretches of the iteration in which the main thread was not asleep in its run loop, the profiler's own work included. Unlike the mount and change times it has no waiting for the display in it"),
        Metric(.mainStalls, "Main-thread stalls", .count,
               "Turns of the main thread that took \(Int(ProfileRun.stallThreshold * 1000)) ms or longer; each one is also a span of the report"),
        Metric(.processCPU, "CPU time (process)", .milliseconds,
               "User and system time of all threads of the preview host during the iteration (getrusage). Belongs to the process, not to the story"),
        Metric(.processFootprint, "Memory (process)", .bytes,
               "Physical footprint of the preview host at the end of the iteration (task_info, TASK_VM_INFO). Belongs to the process, not to the story"),
        Metric(.processFootprintPeak, "Peak memory (process)", .bytes,
               "Highest physical footprint of the preview host among the samples of the iteration. Belongs to the process, not to the story",
               .estimated("Sampled at every step and display refresh; a shorter peak between two samples is missed")),
        Metric(.processFootprintDelta, "Memory change (process)", .bytes,
               "Physical footprint of the preview host at the end of the iteration minus at its start. Belongs to the process, not to the story; can be negative"),
        Metric(.layoutPasses, "Layout passes", .count,
               "Layout passes of the container the story is mounted in; passes that stay inside a native subview are not among them"),
        Metric(.bodyEvaluations, "SwiftUI body evaluations", .count,
               "Calls of countBody() by the story during the iteration"),
        Metric(.displayPasses, "Display passes", .count,
               "Times the story's content was drawn"),
    ]

    static func of(_ scenario: ProfileScenario) -> [Metric] {
        switch scenario {
        case .mount: mount + always
        case .argChange: update + always
        case .interaction: update + frames + always
        case .observe: frames + always
        }
    }
}

extension Metric {
    /// Metrics without a signpost leave it out.
    private init(_ id: MetricId, _ title: String, _ unit: MetricUnit, _ definition: String, _ quality: Availability = .measured) {
        self.init(id, title, unit, nil, definition, quality)
    }
}
