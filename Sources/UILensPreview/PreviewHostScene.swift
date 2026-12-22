import SwiftUI
import UILensRuntime

/// The whole user interface of a project's development-only preview host:
///
///     @main struct KitPreview: App {
///         var body: some Scene { PreviewHostScene("My Kit", stories: [ButtonStories.self]) }
///     }
public struct PreviewHostScene: Scene {
    let title: String
    let stories: [any UILensStoriesType.Type]
    public init(_ title: String, stories: [any UILensStoriesType.Type]) { (self.title, self.stories) = (title, stories) }

    public var body: some Scene {
        WindowGroup { Text("Open this project in UILens Desktop") }
    }
}
