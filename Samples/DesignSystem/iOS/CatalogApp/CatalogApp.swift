import DesignSystemStories
import SwiftUI
import UILensMobile

/// Development-only catalog for iPhone and iPad. The shipping app links DesignSystemKit and
/// DesignSystemUIKit alone; this target is the only place stories and UILens meet the kit.
@main
struct CatalogApp: App {
    var body: some Scene {
        MobileCatalogScene("Design System", stories: DesignSystemStories.all + UIKitStories.all)
    }
}
