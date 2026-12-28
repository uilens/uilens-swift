// Profiles fixtures in a real application, for overhead measurements and for comparing the report
// with a signpost trace. Prints ProfileReport JSON, or CSV for `overhead`.
//
//   swift run -c release UILensProfilerHarness profile <story id> <scenario> [iterations] [warmup]
//     scenario: mount | arg:<name>:<text a>:<text b> | interaction:<name> | observe:<ms>
//   swift run -c release UILensProfilerHarness overhead [iterations]
#if os(macOS)
import AppKit
import QuartzCore
import UILensCore
import UILensProfilerFixtures
import UILensProfiler
import UILensProtocol
import UILensRuntime

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(64)
}

@MainActor
func scenario(_ text: String) -> ProfileScenario {
    let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    switch (parts[0], parts.count) {
    case ("mount", 1): return .mount
    case ("arg", 4): return .argChange(arg: parts[1], values: [.text(parts[2]), .text(parts[3])])
    case ("interaction", 2): return .interaction(name: parts[1])
    case ("observe", 2): if let millis = Int(parts[1]) { return .observe(durationMillis: millis) }
    default: break
    }
    fail("Unknown scenario \(text)")
}

@MainActor
func profile(_ request: ProfileRequest, on surface: FixtureSurface) async throws -> ProfileReport {
    try await StoryProfiler(surface: surface, context: ProfileContext(process: .current(title: "Profiler harness"))).run(request) { _, _ in }
}

@MainActor
func run(_ arguments: [String]) async throws {
    let surface = FixtureSurface()
    let window = await openFixtureWindow(showing: surface.container)
    defer { window.close() }
    switch arguments.first {
    case "profile" where arguments.count >= 3:
        let request = ProfileRequest(selection: Selection(story: try StoryId(arguments[1])), scenario: scenario(arguments[2]),
                                     warmup: arguments.count > 4 ? Int(arguments[4]) ?? 3 : 3, iterations: arguments.count > 3 ? Int(arguments[3]) ?? 20 : 20)
        print(String(decoding: try WireFormat.encoder(pretty: true).encode(try await profile(request, on: surface)), as: UTF8.self))
    case "overhead":
        try await overhead(iterations: arguments.count > 1 ? Int(arguments[1]) ?? 50 : 50, on: surface)
    default: fail("Usage: UILensProfilerHarness profile <story id> <scenario> [iterations] [warmup] | overhead [iterations]")
    }
}

NSApplication.shared.setActivationPolicy(.accessory)
Task { @MainActor in
    do { try await run(Array(CommandLine.arguments.dropFirst())) } catch { fail("\(error)") }
    exit(0)
}
NSApplication.shared.run()
#else
print("The harness runs on macOS")
#endif
