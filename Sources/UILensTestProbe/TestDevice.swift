#if os(macOS)
import Foundation
import UILensWatch

/// The simulator tests run on: the given one, or its companion, a simulator of the same model
/// and OS named "<name> (UILens tests)", created on first use and reused afterwards. Goldens are
/// keyed by OS and idiom, so the companion renders what the catalog's simulator would.
actor TestDevice {
    let simulator: String
    let companion: Bool
    private var resolved: String?

    init(simulator: String, companion: Bool) { (self.simulator, self.companion) = (simulator, companion) }

    func udid() async throws -> String {
        if !companion { return simulator }
        if let resolved { return resolved }
        let listed = await Command.run(["xcrun", "simctl", "list", "devices", "--json"])
        guard listed.succeeded, let json = jsonObject(in: listed.output),
              let list = try? JSONDecoder().decode(Self.List.self, from: json) else {
            throw ProbeError("simctl list devices failed: \(listed.output)")
        }
        guard let (runtime, source) = list.devices.lazy.flatMap({ runtime, devices in devices.map { (runtime, $0) } })
            .first(where: { $0.1.udid == simulator || $0.1.name == simulator }) else {
            throw ProbeError("No simulator \(simulator)")
        }
        let name = "\(source.name) (UILens tests)"
        if let existing = list.devices[runtime]?.first(where: { $0.name == name && $0.isAvailable != false }) {
            resolved = existing.udid
            return existing.udid
        }
        guard let type = source.deviceTypeIdentifier else { throw ProbeError("simctl does not say what \(source.name) is") }
        let created = await Command.run(["xcrun", "simctl", "create", name, type, runtime])
        let udid = created.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init) ?? ""
        guard created.succeeded, !udid.isEmpty else { throw ProbeError("simctl create failed: \(created.output)") }
        resolved = udid
        return udid
    }

    struct List: Decodable { var devices: [String: [Device]] }
    struct Device: Decodable { var udid: String; var name: String; var deviceTypeIdentifier: String?; var isAvailable: Bool? }
}

/// `Command` folds stderr into the output, so a tool's JSON is the one object between the
/// first and the last brace.
func jsonObject(in output: String) -> Data? {
    guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}") else { return nil }
    return Data(output[start...end].utf8)
}
#endif
