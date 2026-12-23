#if os(macOS)
import Foundation

/// `init`, `open`, `build` and `doctor`: the commands that read or create `uilens.json`.
func projectCommand(_ name: String, _ arguments: ArraySlice<String>) {
    FileHandle.standardError.write(Data("uilens \(name) is not implemented yet (T9.2)\n".utf8))
    exit(70)
}
#endif
