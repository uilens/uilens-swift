#if os(macOS)
import SwiftUI

@main
struct UILensApp: App {
    var body: some Scene {
        Window("UILens", id: "main") { Text("No project is open") }
    }
}
#else
@main enum UILensApp { static func main() { print("UILens Desktop runs on macOS") } }
#endif
