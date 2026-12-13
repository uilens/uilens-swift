#if os(macOS)
import Foundation
import PixelDiff
import UILensCore

/// What comparing one capture with its golden came to.
public enum GoldenOutcome: Equatable, Sendable {
    case matched
    case recorded(golden: String)
    /// No golden for this key yet: a skip, never a regression.
    case missing(message: String)
    case failed(message: String, artifacts: [TestArtifact])
}

/// Compares captures with goldens through pixel-diff. Goldens are written only when `record` is
/// set; a missing one is reported as such and never recorded on the side.
public enum GoldenComparator {
    public static func compare(actual: PixelImage, key: GoldenKey, goldens: URL, artifacts: URL, record: Bool,
                               test: String) throws -> GoldenOutcome {
        let golden = goldens.appendingPathComponent(key.relativePath)
        let location = SnapshotVerifier.Location(baseline: golden,
                                                 artifactDirectory: artifacts.appendingPathComponent(key.artifactName),
                                                 summaryRoot: artifacts)
        let context = ComparisonContext(name: test, baselinePath: key.relativePath,
                                        rerunCommand: "uilens test --only '\(test)'",
                                        updateBaselineCommand: "uilens test --record --only '\(test)'",
                                        appearance: key.appearance, scale: Double(key.scale))
        // An empty environment keeps PIXELDIFF_RECORD and CI from changing what UILens decided.
        let outcome = try SnapshotVerifier.verify(actual: actual, location: location, options: CompareOptions(), format: .png,
                                                  context: context, baselinePolicy: record ? .automatic : .readOnly,
                                                  environment: record ? [SnapshotEnvironment.recordKey: "1"] : [:])
        switch outcome {
        case .matched: return .matched
        case .recorded(let baseline, _): return .recorded(golden: baseline.path)
        case .blocked:
            return .missing(message: "No golden \(key.relativePath) for this platform yet; record it with UILENS_RECORD=1 (uilens test --record)")
        case .failed(let message, let paths):
            var files = [TestArtifact]()
            if let expected = paths.expected { files.append(TestArtifact(role: .expected, path: expected.path, name: "\(key.artifactName) expected")) }
            files.append(TestArtifact(role: .actual, path: paths.actual.path, name: "\(key.artifactName) actual"))
            if let diff = paths.diffPNG { files.append(TestArtifact(role: .diff, path: diff.path, name: "\(key.artifactName) diff")) }
            return .failed(message: message, artifacts: files)
        }
    }

    public static func compare(capture: SnapshotCapture, goldens: URL, artifactsRoot: URL, record: Bool) throws -> GoldenOutcome {
        let image = try PixelImage.load(contentsOf: URL(fileURLWithPath: capture.actual))
        let folder = artifactsRoot.appendingPathComponent(SnapshotSettings.artifactFolder(for: capture.test))
        return try compare(actual: image, key: capture.key, goldens: goldens, artifacts: folder, record: record, test: capture.test.value)
    }
}
#endif
