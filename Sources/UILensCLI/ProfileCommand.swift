#if os(macOS)
import Foundation
import UILensProfile
import UILensProject
import UILensProtocol
import UILensTransport
import UILensWatch

/// `uilens profile`: builds and launches the project's host, then hands it to ``ProfileJob``.
func profileCommand(_ arguments: ArraySlice<String>) {
    if arguments.isEmpty || arguments.contains("--help") {
        print(ProfileArguments.usage)
        exit(arguments.isEmpty ? ProfileJob.Exit.usage : 0)
    }
    do {
        let asked = try ProfileArguments(Array(arguments))
        let project = try Project.load(root: absolute(asked.projectDirectory))
        let job = try ProfileJob(asked, warn: { FileHandle.standardError.write(Data("\($0)\n".utf8)) }) { print($0); fflush(stdout) }
        let work = Task {
            exit(await job.run {
                log("Building \(project.config.name) (\(asked.release ? "optimized" : "debug"))")
                let build = await HostBuilder(project: project, simulator: asked.simulator).build(configuration: asked.release ? .optimized : .debug) { log($0) }
                guard let artifact = build.artifact else {
                    throw ProfileFileError("The host did not build. \(build.command)\n\(build.result.output.suffix(4000))")
                }
                async let toolchain = firstLine(["xcrun", "swift", "--version"])
                async let commit = firstLine(["git", "describe", "--always", "--dirty", "--abbrev=12", "--exclude=*"], in: project.root)
                return try await HostLauncher(toolchain: toolchain, commit: commit).launch(artifact)
            })
        }
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let sources = [SIGINT, SIGTERM].map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                // The second one is for a host that does not stop.
                if work.isCancelled { exit(ProfileJob.Exit.cancelled) }
                log("Stopping; press Ctrl-C again to quit without a report")
                work.cancel()
            }
            source.resume()
            return source
        }
        withExtendedLifetime(sources) { while true { RunLoop.main.run() } }
    } catch {
        FileHandle.standardError.write(Data("\(error)\n\nRun uilens profile --help for the options.\n".utf8))
        exit(ProfileJob.Exit.usage)
    }
}

/// What a tool prints first, or nil when it is missing or fails: a project need not be a Git checkout.
private func firstLine(_ command: [String], in directory: URL? = nil) async -> String? {
    let result = await Command.run(command, in: directory)
    guard result.succeeded else { return nil }
    return result.output.split(separator: "\n").first { !$0.hasPrefix("warning:") }.map(String.init)
}
#endif
