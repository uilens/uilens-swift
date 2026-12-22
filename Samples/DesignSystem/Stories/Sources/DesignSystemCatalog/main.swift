#if os(macOS)
import DesignSystemStories
import SwiftUI
import UILensDesktop

struct DesignSystemCatalog: App {
    var body: some Scene { CatalogScene("Design System Catalog", stories: DesignSystemStories.all) }
}

MainActor.assumeIsolated { DesignSystemCatalog.main() }
#else
print("The macOS catalog runs on macOS; use the iOS host app on iOS.")
#endif
