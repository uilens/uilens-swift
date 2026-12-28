import Foundation
import UILensCore

/// Pulls compiler and Interface Builder errors out of `swift build` and `xcodebuild` output.
public enum DiagnosticParser {
    // swiftc and the legacy build system: `/path/File.swift:12:5: error: message`; ibtool may omit
    // the column.
    nonisolated(unsafe) private static let located = /^(\/[^:\n]+):(\d+):(?:(\d+):)? (?:fatal )?error: (.+)$/.anchorsMatchLineEndings()
    // SwiftPM's new build system: `error: /path/File.swift:12:5 message`.
    nonisolated(unsafe) private static let prefixed = /^error: (\/[^:\n]+):(\d+):(?:(\d+):?)? (.+)$/.anchorsMatchLineEndings()

    /// Swift 6.4 colors compiler messages even when it writes to a pipe.
    public static func plain(_ output: String) -> String {
        output.contains("\u{1B}") ? output.replacing(/\u{1B}\[[0-9;]*[A-Za-z]/, with: "") : output
    }

    public static func errors(in output: String) -> [ReloadStatus.Diagnostic] {
        let output = plain(output)
        var seen = Set<String>()
        var result: [ReloadStatus.Diagnostic] = []
        let matches = output.matches(of: located).map { ($0.range, $0.1, $0.2, $0.3, $0.4) }
            + output.matches(of: prefixed).map { ($0.range, $0.1, $0.2, $0.3, $0.4) }
        for match in matches.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            let d = ReloadStatus.Diagnostic(file: String(match.1), line: Int(match.2) ?? 0,
                                            column: match.3.flatMap { Int($0) } ?? 0, message: String(match.4))
            // SwiftPM repeats each diagnostic once per compile job that reports it.
            if seen.insert("\(d.file):\(d.line):\(d.column):\(d.message)").inserted { result.append(d) }
        }
        return result
    }

    /// The tail of the log for failures without a located error (linker, missing scheme).
    public static func summary(of output: String, lines: Int = 12) -> String {
        let output = plain(output)
        let relevant = output.split(separator: "\n", omittingEmptySubsequences: true)
            .filter { $0.contains("error") || $0.contains("Error") || $0.contains("failed") }
        let chosen = relevant.isEmpty ? Array(output.split(separator: "\n").suffix(lines)) : Array(relevant.suffix(lines))
        return chosen.joined(separator: "\n")
    }
}
