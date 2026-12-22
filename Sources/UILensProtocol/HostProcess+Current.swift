import Foundation
import UILensCore

extension HostProcess {
    /// The process this code runs in.
    public static func current(title: String) -> HostProcess {
        let info = ProcessInfo.processInfo
        let os = info.operatingSystemVersion
        #if os(macOS)
        let platform = ApplePlatform.macOS, device = sysctl("hw.model")
        #else
        let platform = ApplePlatform.iOS
        // A simulator reports the Mac's hardware; the simulated model is only in its environment.
        let device = info.environment["SIMULATOR_MODEL_IDENTIFIER"].map { "\($0) (simulator)" } ?? sysctl("hw.machine")
        #endif
        #if DEBUG
        let configuration = Configuration.debug
        #else
        let configuration = Configuration.optimized
        #endif
        return HostProcess(pid: info.processIdentifier, title: title, executable: Bundle.main.executablePath ?? info.processName, platform: platform,
                           osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", device: device, configuration: configuration)
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "unknown" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
