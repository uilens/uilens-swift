#if os(macOS)
import SwiftUI

/// Connects a project that has no `uilens.json` yet. The guided version is T9.2's; until it is
/// merged this one says what to run.
struct NewProjectView: View {
    /// Gets the project's folder once it has a `uilens.json`.
    var onDone: (URL) -> Void
    @State private var isChoosing = false

    init(onDone: @escaping (URL) -> Void) { self.onDone = onDone }

    var body: some View {
        ContentUnavailableView {
            Label("Connect a Project", systemImage: "folder.badge.plus")
        } description: {
            Text("Run uilens init in the project's folder, then choose that folder.")
        } actions: {
            Button("Choose Folder…") { isChoosing = true }
        }
        .frame(minWidth: 480, minHeight: 300)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { onDone(url) }
        }
    }
}
#endif
