import DesignSystemStories
import SwiftUI
import UILensPreview

struct DesignSystemPreview: App {
    var body: some Scene { PreviewHostScene("Design System", stories: DesignSystemStories.all) }
}

MainActor.assumeIsolated { DesignSystemPreview.main() }
