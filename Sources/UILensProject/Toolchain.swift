#if os(macOS)
import Foundation
import UILensWatch

/// The compiler that builds hosts here.
public struct Toolchain: Hashable, Sendable {
    /// First line of `swift --version`.
    public var swift: String
    /// `swiftc` in use: two Xcodes can report the same compiler version.
    public var compiler: String
    /// `Xcode 27.3 (27C47)`; nil when only the command line tools are selected.
    public var xcode: String?

    /// Part of the build cache key.
    public var identity: String { [swift, compiler, xcode ?? "no Xcode"].joined(separator: "\n") }

    public static func current() async throws(ProjectError) -> Toolchain {
        // Through xcrun everywhere: a `swift` earlier in PATH, such as a version manager's, is one the
        // terminal finds and an application started from Finder does not.
        async let version = Command.run(["xcrun", "swift", "--version"])
        async let path = Command.run(["xcrun", "--find", "swiftc"])
        async let xcodebuild = Command.run(["xcodebuild", "-version"])
        let (swift, compiler, xcode) = await (version, path, xcodebuild)
        guard swift.succeeded, let line = swift.output.split(separator: "\n").first(where: { $0.contains("Swift version") }) else {
            throw ProjectError("No usable Swift compiler. Install Xcode 16 or newer and open it once; xcode-select -p shows which one is selected.\n\(swift.output.suffix(1000))")
        }
        let toolchain = Toolchain(swift: String(line), compiler: compiler.output.trimmingCharacters(in: .whitespacesAndNewlines),
                                  xcode: xcode.succeeded ? xcode.output.split(separator: "\n").joined(separator: ", ") : nil)
        guard let major = toolchain.swiftMajor, major >= 6 else { throw ProjectError("UILens needs Swift 6 or newer; this is \(line)") }
        return toolchain
    }

    var swiftMajor: Int? { swift.firstMatch(of: /Swift version (\d+)/).flatMap { Int($0.1) } }

    func requireXcode() throws(ProjectError) {
        guard xcode == nil else { return }
        throw ProjectError("This needs Xcode, and only the command line tools are selected. Install Xcode, then run: sudo xcode-select -s /Applications/Xcode.app")
    }
}
#endif
