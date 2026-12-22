import Foundation
import UILensProtocol

/// Raw samples as RFC 4180 CSV: a header, then one row per sample. A metric without samples has no
/// row; its reason is in the JSON report.
public enum ReportCSV {
    public static let header = ["story", "scenario", "label", "metric", "title", "unit", "availability", "iteration", "temperature", "warmup", "value"]

    public static func data(_ report: ProfileReport) -> Data {
        var out = line(header)
        let run = [report.request.selection.story.value, report.request.scenario.name, report.request.label].map(text)
        for series in report.series {
            let state = switch series.availability { case .measured: "measured"; case .estimated: "estimated"; case .unsupported: "unsupported"; case .unavailable: "unavailable" }
            let metric = run + [text(series.metric.rawValue), text(series.title), series.unit.rawValue, state]
            for sample in series.samples {
                // `description` of a Double reads back as the same Double.
                out += line(metric + [String(sample.iteration), sample.temperature.rawValue, String(sample.warmup), sample.value.description])
            }
        }
        return Data(out.utf8)
    }

    /// Text a project chose. A spreadsheet would run a cell that starts like a formula, so such a
    /// cell starts with an apostrophe, which spreadsheets take as "this is text".
    static func text(_ value: String) -> String {
        let trimmed = value.unicodeScalars.drop { CharacterSet.whitespacesAndNewlines.contains($0) }
        guard let first = trimmed.first, "=+-@\u{FF1D}\u{FF0B}\u{FF0D}\u{FF20}".unicodeScalars.contains(first) else { return value }
        return "'" + value
    }

    private static func line(_ fields: [String]) -> String { fields.map(quoted).joined(separator: ",") + "\r\n" }

    /// Scalars, not characters: `\r\n` is one character and would be missed.
    private static func quoted(_ field: String) -> String {
        guard field.unicodeScalars.contains(where: { "\",\r\n".unicodeScalars.contains($0) }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
