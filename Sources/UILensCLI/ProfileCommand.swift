#if os(macOS)
import Foundation

func profileCommand(_ arguments: ArraySlice<String>) {
    FileHandle.standardError.write(Data("uilens profile is not implemented yet (T10.2)\n".utf8))
    exit(70)
}
#endif
