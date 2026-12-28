#if os(macOS)
import Foundation
import UILensCore

/// Mode B: turns saved files into rebuilds and relaunches, and reports each step to the host
/// through `status.json`. Restart only: new code reaches the host by relaunching it.
public actor ReloadWatcher {
    let filter: PathFilter
    let builder: any HostBuilder
    let host: any PreviewHost
    let log: @Sendable (String) -> Void
    private var coalescer: ChangeCoalescer
    private var queue = RebuildQueue()
    private var status = ReloadStatus(phase: .idle)
    private var control = ReloadControl()
    private var directory: URL?
    private var flushTask: Task<Void, Never>?
    private var buildTask: Task<Void, Never>?
    private var controlTask: Task<Void, Never>?
    private var compile: Task<CommandResult, Never>?
    private var isCancelled = false
    private var isStopped = false

    public init(filter: PathFilter, builder: any HostBuilder, host: any PreviewHost, debounce: TimeInterval = 0.3,
                log: @escaping @Sendable (String) -> Void = { print($0) }) {
        (self.filter, self.builder, self.host, self.log) = (filter, builder, host, log)
        coalescer = ChangeCoalescer(debounce: debounce)
    }

    public var currentStatus: ReloadStatus { status }

    /// The first build and launch. The host is started even if the build fails, when an earlier
    /// build left an executable, so there is a last good preview to show the error over.
    public func start() async {
        // Learns the counter an earlier session left, so that a request made from here on counts.
        await pollControl()
        // Saves during the first build wait behind it like behind any other.
        _ = queue.submit(ChangeBatch(paths: [], firstChangeAt: Date()))
        status.phase = .building
        await publish()
        if let result = await runBuilder() {
            let millis = result.millis
            status.firstBuildMillis = millis
            await appendTiming(ReloadTiming(kind: .firstBuild, millis: millis))
            log("First build \(result.succeeded ? "succeeded" : "failed") in \(millis) ms")
            await finishBuild(result, millis: millis, batch: nil)
        } else {
            await buildWasCancelled()
        }
        // Stopped during the first build: nobody would end what starts here.
        guard !isStopped else { return }
        if let waiting = queue.finish() { buildTask = Task { await rebuildAll(from: waiting) } }
        controlTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                await self?.pollControl()
            }
        }
    }

    public func stop() async {
        isStopped = true
        controlTask?.cancel()
        flushTask?.cancel()
        buildTask?.cancel()
        queue.dropWaiting()
        compile?.cancel()
        await host.stop()
        await hostChanged(pid: nil)
    }

    /// The host came or went without a build: it crashed, or its owner started it again.
    public func hostChanged(pid: Int32?) async {
        status.hostPID = pid
        await publish()
    }

    /// Stops the compiler and what waits behind it. The host stays, and the next change or request
    /// builds again. False when nothing was being compiled.
    @discardableResult
    public func cancelBuild() -> Bool {
        guard let compile else { return false }
        isCancelled = true
        queue.dropWaiting()
        compile.cancel()
        return true
    }

    /// Nil when the build was stopped on request, which is not a failure of the code.
    private func runBuilder() async -> CommandResult? {
        isCancelled = false
        let task = Task { await builder.build() }
        compile = task
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        compile = nil
        return isCancelled && !result.succeeded ? nil : result
    }

    private func buildWasCancelled() async {
        log("Build cancelled")
        // A build asked for since then starts at once and says so itself.
        guard queue.waiting == nil else { return }
        (status.phase, status.message, status.changed, status.diagnostics) = (.idle, "Build cancelled", [], [])
        await publish()
    }

    /// Called with raw file-system paths; anything outside the allowlist is dropped here.
    public func filesChanged(_ paths: [String], at date: Date = Date()) {
        let accepted = paths.filter(filter.accepts)
        guard !accepted.isEmpty else { return }
        coalescer.record(accepted, at: date)
        scheduleFlush()
    }

    /// The manual Reload button: rebuild now even if no file changed.
    public func reloadRequested(at date: Date = Date()) async {
        await submit(ChangeBatch(paths: [], firstChangeAt: date, manual: true))
    }

    private func scheduleFlush() {
        flushTask?.cancel()
        guard let due = coalescer.dueAt else { return }
        flushTask = Task { [weak self] in
            let wait = max(due.timeIntervalSinceNow, 0)
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000) + 1))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    private func flush() async {
        // Watch opt-out: keep collecting, build once resumed.
        guard !control.paused, let batch = coalescer.take(at: Date()) else { return }
        // Behind a running build this only queues.
        guard queue.running == nil else { return await submit(batch) }
        // Not in the timer's task: the next save cancels that one, and a cancelled task kills its compiler.
        buildTask = Task { await submit(batch) }
    }

    private func submit(_ batch: ChangeBatch) async {
        guard let next = queue.submit(batch) else {
            log("Queued \(batch.paths.count) change(s) behind the running build")
            return
        }
        await rebuildAll(from: next)
    }

    private func rebuildAll(from batch: ChangeBatch) async {
        var next = batch
        while true {
            await rebuild(next)
            guard let waiting = queue.finish() else { break }
            next = waiting
        }
    }

    private func rebuild(_ batch: ChangeBatch) async {
        status.phase = .building
        status.changed = batch.paths
        await publish()
        log(batch.manual ? "Manual reload" : "Rebuilding for \(batch.paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))")
        guard let result = await runBuilder() else { return await buildWasCancelled() }
        await appendTiming(ReloadTiming(kind: .build, millis: result.millis))
        await finishBuild(result, millis: result.millis, batch: batch)
    }

    private func finishBuild(_ result: CommandResult, millis: Int, batch: ChangeBatch?) async {
        status.generation += 1
        status.buildMillis = millis
        if result.succeeded {
            status.diagnostics = []
            status.message = "Built in \(millis) ms"
            do {
                status.hostPID = try await host.relaunch(reloadStartedAt: batch?.firstChangeAt)
                // `simctl install` moves the app's data container to a new folder on every install.
                directory = nil
                status.phase = .succeeded
                log("Relaunched the host (pid \(status.hostPID.map(String.init) ?? "?"))")
            } catch {
                status.phase = .failed
                status.message = "Built, but the host did not start: \(error)"
                log(status.message)
            }
        } else {
            // The running host keeps its last good render; it only learns about the failure.
            status.phase = .failed
            status.diagnostics = DiagnosticParser.errors(in: result.output)
            status.message = DiagnosticParser.summary(of: result.output)
            log("Build failed with \(status.diagnostics.count) error(s)")
            for d in status.diagnostics.prefix(10) { log("  \(d.file):\(d.line):\(d.column): \(d.message)") }
            if batch == nil, (try? await host.relaunch(reloadStartedAt: nil)) != nil {
                directory = nil
                log("Started the host from the previous build")
            }
        }
        await publish()
    }

    private func pollControl() async {
        guard let url = try? await stateDirectory().appendingPathComponent(ReloadFiles.control) else { return }
        // The first look only learns the counter left by an earlier session; it is not a request.
        defer { controlSeen = true }
        guard let data = try? Data(contentsOf: url), let new = try? JSONDecoder().decode(ReloadControl.self, from: data) else { return }
        let old = control
        control = new
        if new.paused != old.paused {
            status.paused = new.paused
            log(new.paused ? "Paused: changes wait until watching resumes" : "Resumed watching")
            await publish()
            if !new.paused { scheduleFlush() }
        }
        if controlSeen, new.reloadRequests > old.reloadRequests { await reloadRequested() }
    }
    private var controlSeen = false

    /// The host's state directory as last resolved, for the test server next to the watcher.
    public func currentStateDirectory() async -> URL? { try? await stateDirectory() }

    /// Finished builds so far: test results from an older generation are stale.
    public var generation: Int { status.generation }

    private func stateDirectory() async throws -> URL {
        if let directory { return directory }
        let url = try await host.stateDirectory()
        directory = url
        return url
    }

    private func publish() async {
        guard let directory = try? await stateDirectory(), let data = try? status.encoded() else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(ReloadFiles.status), options: .atomic)
    }

    private func appendTiming(_ timing: ReloadTiming) async {
        guard let directory = try? await stateDirectory() else { return }
        timing.append(to: directory.appendingPathComponent(ReloadFiles.timings))
    }
}

#endif
