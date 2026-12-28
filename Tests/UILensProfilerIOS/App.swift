import SwiftUI

/// Gives the profiler's tests a real window scene. The tests open their own windows in it.
@main
struct ProfilerTestHost: App {
    var body: some Scene { WindowGroup { Text("UILens profiler tests") } }
}
