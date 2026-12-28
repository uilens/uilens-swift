/// What a story declares for the profiler. Nothing in it runs while no profile runs.
@MainActor
public final class StoryInstrumentation {
    public struct Interaction {
        public let name: String
        /// How long the profiler goes on watching frames after the interaction, for the animation it starts.
        public let watch: Duration
        public let perform: @MainActor () throws -> Void
    }
    public fileprivate(set) var interactions: [Interaction] = []
    /// Nil until the story counts for the first time, so "does not count" never reads as zero.
    public fileprivate(set) var bodyEvaluations: Int?

    init() {}
}

extension StoryScope {
    /// Something a person does with this story, by name, so that a profile can repeat it:
    ///
    ///     s.interaction("expand", watch: .milliseconds(400)) { model.isExpanded.toggle() }
    ///
    /// `perform` runs on the main thread and must leave the story ready to be asked again.
    public func interaction(_ name: String, watch: Duration = .zero, _ perform: @escaping @MainActor () throws -> Void) {
        if name.isEmpty || instrumentation.interactions.contains(where: { $0.name == name }) {
            problems.append(name.isEmpty ? "declares an interaction without a name" : "declares the interaction \"\(name)\" twice")
            return
        }
        instrumentation.interactions.append(.init(name: name, watch: max(watch, .zero), perform: perform))
    }

    /// Counts one evaluation of the SwiftUI body that calls it. SwiftUI tells nobody how often it
    /// evaluates a body, so a story that wants the number says so in its own closure:
    ///
    ///     swiftUI { let _ = s.countBody(); Badge(title.value) }
    public func countBody() { instrumentation.bodyEvaluations = (instrumentation.bodyEvaluations ?? 0) + 1 }
}
