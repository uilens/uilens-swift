import Foundation
import UILensProtocol

/// A report, budget or argument that cannot be used, in words a person can act on.
public struct ProfileFileError: Error, Hashable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// Reports on disk: the report as the host sent it, in the same JSON as on the wire.
public enum ReportFile {
    /// A report crosses the wire in one 16 MiB frame; indented it takes a few times that.
    public static let maxBytes = 128 * 1024 * 1024

    public static func json(_ report: ProfileReport) throws -> Data { try WireFormat.encoder(pretty: true).encode(report) + Data("\n".utf8) }

    public static func load(_ url: URL) throws(ProfileFileError) -> ProfileReport {
        try decode(try read(url, limit: maxBytes), name: url.lastPathComponent)
    }

    public static func decode(_ data: Data, name: String = "The report") throws(ProfileFileError) -> ProfileReport {
        try requireSchema(ProfileReport.schemaVersion, data, name: name, what: "profile report")
        let report: ProfileReport
        do { report = try WireFormat.decoder().decode(ProfileReport.self, from: data) } catch {
            throw ProfileFileError("\(name) is not a readable profile report: \(explain(error))")
        }
        var seen: Set<MetricId> = []
        if let twice = report.series.first(where: { !seen.insert($0.metric).inserted }) {
            throw ProfileFileError("\(name) has the metric \"\(twice.metric)\" twice, so it is unclear which one counts")
        }
        return report
    }

    /// The size is checked before the bytes are read, so a wrong pick cannot fill the memory.
    static func read(_ url: URL, limit: Int) throws(ProfileFileError) -> Data {
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { throw ProfileFileError("\(url.path) is not a file") }
            guard let size = values.fileSize, size <= limit else {
                throw ProfileFileError("\(url.lastPathComponent) is larger than the \(limit / 1_048_576) MB this UILens reads")
            }
            return try Data(contentsOf: url)
        } catch let error as ProfileFileError { throw error } catch {
            throw ProfileFileError("Cannot read \(url.path): \(error.localizedDescription)")
        }
    }

    /// Read on its own first, so a file of another version is named as one instead of failing on
    /// whatever changed in it.
    static func requireSchema(_ expected: Int, _ data: Data, name: String, what: String) throws(ProfileFileError) {
        struct Version: Decodable { let schemaVersion: Int }
        guard let found = try? JSONDecoder().decode(Version.self, from: data) else {
            throw ProfileFileError("\(name) is not a UILens \(what): it is not JSON with a schemaVersion")
        }
        guard found.schemaVersion == expected else {
            throw ProfileFileError("\(name) has schemaVersion \(found.schemaVersion); this UILens reads \(expected)")
        }
    }

    static func explain(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return "\(error)" }
        let context: DecodingError.Context = switch error {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c): c
        @unknown default: .init(codingPath: [], debugDescription: "\(error)")
        }
        let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
        return path.isEmpty ? context.debugDescription : "\(path.drop { $0 == "." }): \(context.debugDescription)"
    }
}
