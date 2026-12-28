import SwiftUI
import UILensCore
import UILensProtocol
import UILensRuntime
import UILensTransport

/// The whole user interface of a project's development-only preview host:
///
///     @main struct KitPreview: App {
///         var body: some Scene { PreviewHostScene("My Kit", stories: [ButtonStories.self]) }
///     }
///
/// Started by UILens Desktop it shows the story the desktop selects, in a real window. Started by
/// hand it only says how to open the project. `--write-index <dir>` writes the story index and quits.
public struct PreviewHostScene: Scene {
    @State private var host: PreviewHost?
    private let title: String

    @MainActor
    public init(_ title: String, stories: [any UILensStoriesType.Type]) {
        self.title = title
        // The body of an `App` may be evaluated again; the connection exists once.
        _host = State(initialValue: PreviewHost.start(title, stories: stories))
    }

    public var body: some Scene {
        #if os(macOS)
        // An app needs a scene, and every scene with a window opens it at launch (`Settings` too when
        // it is the only one). The host shows its window only when the desktop asks for it, and makes
        // the one for a start by hand itself, so this is a menu bar item that is never inserted.
        MenuBarExtra(title, isInserted: .constant(false)) { EmptyView() }
        #else
        WindowGroup {
            if let host { PreviewScreen(host: host) } else { OpenInDesktopView(title: title) }
        }
        #endif
    }
}

struct OpenInDesktopView: View {
    let title: String
    var body: some View {
        StoryMessageView(symbol: "macwindow.on.rectangle", title: "\(title) is a preview host",
                         detail: "It shows stories when UILens Desktop starts it. Open the folder with uilens.json in UILens Desktop, or run: uilens open <project>")
            .padding()
    }
}
