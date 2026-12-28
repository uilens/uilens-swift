#if os(macOS)
import Foundation
import UILensCore
import UILensGoldens
import UILensWatch

/// The test action of an Xcode scheme on one simulator or this Mac. Tests are found with `-enumerate-tests`,
/// run with `-only-testing`, followed live through the console and settled from the result
/// bundle. Snapshots the tests captured are compared with goldens here, on the Mac.
public struct XcodeTests: TestSource {
    public let project: URL
    public let scheme: String
    public let derivedData: URL
    /// More `xcodebuild` options, such as one that forbids resolving packages again.
    public var options: [String] = []
    private let known = KnownTests()
    /// Nil on the Mac.
    private let device: TestDevice?

    public var name: String { "xcodebuild" }

    /// - Parameter companion: run on a simulator of the same model and OS instead of `simulator`
    ///   itself. `xcodebuild test` reinstalls and relaunches the test host app, which would close
    ///   a catalog running on that simulator and move its data container.
    public init(project: URL, scheme: String, simulator: String, derivedData: URL, companion: Bool = false) {
        (self.project, self.scheme, self.derivedData) = (project, scheme, derivedData)
        device = TestDevice(simulator: simulator, companion: companion)
    }

    /// The tests of a macOS scheme.
    public init(macProject project: URL, scheme: String, derivedData: URL) {
        (self.project, self.scheme, self.derivedData) = (project, scheme, derivedData)
        device = nil
    }

    private func common() async throws -> [String] {
        let destination: XcodeDestination = if let device { .simulator(udid: try await device.udid()) } else { .mac }
        return ["xcodebuild"] + xcodeContainerArguments(project) + ["-scheme", scheme, "-destination", destination.argument,
                                                                    "-derivedDataPath", derivedData.path] + options
    }

    public func discover() async throws -> [TestNode] {
        let common = try await common()
        let built = await Command.run(["xcrun"] + common + ["build-for-testing"])
        guard built.succeeded else { throw ProbeError("build-for-testing failed:\n\(DiagnosticParser.summary(of: built.output))") }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-enum-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }
        let listed = await Command.run(["xcrun"] + common + ["test-without-building", "-enumerate-tests", "-test-enumeration-format", "json",
                                                              "-test-enumeration-style", "hierarchical", "-test-enumeration-output-path", output.path])
        guard let data = try? Data(contentsOf: output) else { throw ProbeError("-enumerate-tests wrote nothing:\n\(DiagnosticParser.summary(of: listed.output))") }
        let nodes = try Self.nodes(enumeration: data, sources: project.deletingLastPathComponent())
        known.set(nodes)
        return nodes
    }

    struct Enumerated: Decodable {
        var errors: [String]?
        var values: [Item]
        struct Item: Decodable {
            var kind: String
            var name: String
            var children: [Item]?
        }
    }

    static func nodes(enumeration data: Data, sources: URL) throws -> [TestNode] {
        let decoded = try JSONDecoder().decode(Enumerated.self, from: data)
        if let errors = decoded.errors, !errors.isEmpty, decoded.values.allSatisfy({ ($0.children ?? []).allSatisfy { ($0.children ?? []).isEmpty } }) {
            throw ProbeError("Finding tests failed:\n" + errors.joined(separator: "\n"))
        }
        let scanner = SourceStories(root: sources)
        var tests: [TestNode] = []
        var groupStories: [TestId: [StoryId]] = [:]
        for plan in decoded.values {
            for target in plan.children ?? [] where target.kind == "target" {
                for type in target.children ?? [] {
                    groupStories[TestId("\(target.name)/\(type.name)")] = scanner.stories(ofType: type.name)
                    for test in type.children ?? [] where test.kind == "test" {
                        tests.append(TestNode(id: TestId("\(target.name)/\(type.name)/\(test.name)"), name: test.name, isTest: true,
                                              stories: scanner.stories(ofFunction: test.name, inType: type.name)))
                    }
                }
            }
        }
        return TestTreeBuilder.nodes(tests: tests, groupStories: groupStories)
    }

    public func run(_ ids: [TestId], options: RunOptions, emit: @escaping @Sendable (TestEvent) -> Void) async {
        let fm = FileManager.default
        let bundle = fm.temporaryDirectory.appendingPathComponent("uilens-\(UUID().uuidString).xcresult")
        let captures = options.artifacts.deletingLastPathComponent().appendingPathComponent("captures")
        defer { try? fm.removeItem(at: bundle) }
        try? fm.removeItem(at: captures)
        SwiftPMTests.clearArtifacts(of: ids, in: options.artifacts)
        let planned = ids.isEmpty ? known.tests : ids
        let common: [String]
        do { common = try await self.common() } catch {
            emit(.runFailed(message: "\(error)"))
            emit(.done)
            return
        }
        var arguments = ["xcrun"] + common + ["test", "-resultBundlePath", bundle.path]
        arguments += ids.map { "-only-testing:\($0.value)" }
        // TEST_RUNNER_ reaches the test process; the simulator shares the Mac's file system.
        var environment = ["TEST_RUNNER_\(SnapshotSettings.capturesKey)": captures.path]
        if device == nil {
            // On the Mac the tests compare with goldens themselves, as under `swift test`.
            environment["TEST_RUNNER_\(SnapshotSettings.artifactsKey)"] = options.artifacts.path
            if options.record { environment["TEST_RUNNER_\(SnapshotSettings.recordKey)"] = "1" }
        }
        let console = XcodeConsole(planned: planned)
        let result = await Command.run(arguments, environment: environment) { line in
            options.log?(line)
            for id in console.started(line) { emit(.started(id: id)) }
        }
        if Task.isCancelled { emit(.done); return }
        var results = (try? await Self.results(bundle: bundle)) ?? [:]
        let manifest = captures.appendingPathComponent(SnapshotSettings.capturesManifest)
        for line in ((try? String(contentsOf: manifest, encoding: .utf8)) ?? "").split(separator: "\n") {
            guard var capture = try? JSONDecoder().decode(SnapshotCapture.self, from: Data(line.utf8)) else { continue }
            capture.test = Self.xcodeId(capture.test)
            guard var settled = results[capture.test] else { continue }
            settled = Self.apply(capture: capture, to: settled, goldens: options.goldens, artifacts: options.artifacts, record: options.record)
            results[capture.test] = settled
        }
        for (id, settled) in results.sorted(by: { $0.key < $1.key }) {
            var settled = settled
            if device == nil { settled.artifacts += ArtifactFinder.artifacts(of: Self.processId(id), in: options.artifacts) }
            emit(.finished(id: id, result: settled))
        }
        if results.isEmpty, !result.succeeded {
            emit(.runFailed(message: "xcodebuild exited with \(result.status):\n\(DiagnosticParser.summary(of: result.output))"))
        }
        emit(.done)
    }

    /// Inside the test process Swift Testing names a test `Module.Type/name()`; xcodebuild and
    /// `-only-testing` name it `Target/Type/name()`.
    static func xcodeId(_ id: TestId) -> TestId {
        var parts = id.value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first, let dot = first.firstIndex(of: ".") else { return id }
        parts[0] = String(first[..<dot]) + "/" + String(first[first.index(after: dot)...])
        return TestId(parts.joined(separator: "/"))
    }

    /// The reverse of ``xcodeId(_:)``.
    static func processId(_ id: TestId) -> TestId {
        guard let slash = id.value.firstIndex(of: "/") else { return id }
        return TestId(id.value.replacingCharacters(in: slash...slash, with: "."))
    }

    /// A capture can only make a test worse: a missing golden turns a pass into a skip, a
    /// difference into a failure.
    static func apply(capture: SnapshotCapture, to result: TestResult, goldens: URL?, artifacts: URL, record: Bool) -> TestResult {
        var result = result
        guard result.status != .failed || record else { return result }
        guard let goldens = capture.goldens.map({ URL(fileURLWithPath: $0) }) ?? goldens else { return result }
        do {
            switch try GoldenComparator.compare(capture: capture, goldens: goldens, artifactsRoot: artifacts, record: record) {
            case .matched: break
            case .recorded(let golden):
                result.message = [result.message, "Recorded golden \(golden)"].compactMap { $0 }.joined(separator: "\n")
            case .missing(let message):
                if result.status == .passed { result.status = .skipped }
                result.message = [result.message, message].compactMap { $0 }.joined(separator: "\n")
                result.artifacts.append(TestArtifact(role: .actual, path: capture.actual, name: "\(capture.key.artifactName) actual"))
            case .failed(let message, let files):
                result.status = .failed
                result.message = [result.message, message].compactMap { $0 }.joined(separator: "\n\n")
                result.artifacts += files
            }
        } catch {
            result.status = .failed
            result.message = [result.message, "Comparing \(capture.key.relativePath) failed: \(error)"].compactMap { $0 }.joined(separator: "\n")
        }
        return result
    }

    struct ResultNode: Decodable {
        var name: String
        var nodeType: String
        var nodeIdentifierURL: String?
        var result: String?
        var durationInSeconds: Double?
        var children: [ResultNode]?
    }

    struct ResultTree: Decodable { var testNodes: [ResultNode] }

    static func results(bundle: URL) async throws -> [TestId: TestResult] {
        let output = await Command.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle.path, "--compact"]).output
        guard let json = jsonObject(in: output) else { throw ProbeError("No test results in \(bundle.path)") }
        return try results(json: json)
    }

    static func results(json: Data) throws -> [TestId: TestResult] {
        let tree = try JSONDecoder().decode(ResultTree.self, from: json)
        var found: [TestId: TestResult] = [:]
        func visit(_ node: ResultNode) {
            if node.nodeType == "Test Case", let url = node.nodeIdentifierURL {
                // test://com.apple.xcode/<Plan>/<Target>/<Type>/<test>
                let parts = url.split(separator: "/").suffix(3)
                let id = TestId(parts.joined(separator: "/"))
                let status: TestStatus = switch node.result {
                case "Passed", "Expected Failure": .passed
                case "Skipped": .skipped
                default: .failed
                }
                let messages = (node.children ?? []).filter { $0.nodeType == "Failure Message" || $0.nodeType == "Skip Message" }.map(\.name)
                found[id] = EventStreamReader.result(status, millis: Int(((node.durationInSeconds ?? 0) * 1000).rounded()),
                                                     message: messages.isEmpty ? nil : messages.joined(separator: "\n"))
                return
            }
            node.children?.forEach(visit)
        }
        tree.testNodes.forEach(visit)
        return found
    }
}

/// The tests found last, for runs of "every test".
final class KnownTests: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [TestId] = []
    func set(_ nodes: [TestNode]) { lock.lock(); ids = nodes.filter(\.isTest).map(\.id); lock.unlock() }
    var tests: [TestId] { lock.lock(); defer { lock.unlock() }; return ids }
}

/// Which planned test a console line says has started. Swift Testing prints bare function names,
/// so a name is matched only when exactly one planned test has it.
final class XcodeConsole: @unchecked Sendable {
    private let byName: [String: TestId]
    private let xctest = try! NSRegularExpression(pattern: #"^Test Case '-\[([\w]+)\.([\w]+) (\w+)\]' started"#)

    init(planned: [TestId]) {
        var names: [String: [TestId]] = [:]
        for id in planned { names[String(id.value.split(separator: "/").last ?? ""), default: []].append(id) }
        byName = names.compactMapValues { $0.count == 1 ? $0[0] : nil }
    }

    func started(_ line: String) -> [TestId] {
        if line.hasPrefix("◇ Test "), line.hasSuffix(" started.") {
            let name = String(line.dropFirst("◇ Test ".count).dropLast(" started.".count))
            return byName[name].map { [$0] } ?? []
        }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = xctest.firstMatch(in: line, range: range) else { return [] }
        let parts = (1...3).compactMap { Range(m.range(at: $0), in: line).map { String(line[$0]) } }
        return parts.count == 3 ? [TestId(parts.joined(separator: "/"))] : []
    }
}

/// `.stories(...)` for tests known by name only: the enumeration has no source locations, so the
/// attribute is found above `func name(` (or the type declaration) in the project's Swift files.
struct SourceStories {
    private let files: [[Substring]]

    init(root: URL) {
        let fm = FileManager.default
        var files: [[Substring]] = []
        let skipped: Set<String> = [".build", "DerivedData", ".uilens", ".git", "build"]
        if let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in walker {
                if skipped.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
                guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8), text.contains(".stories(") else { continue }
                files.append(text.split(separator: "\n", omittingEmptySubsequences: false))
            }
        }
        self.files = files
    }

    func stories(ofFunction name: String, inType type: String) -> [StoryId] {
        let bare = name.hasSuffix("()") ? String(name.dropLast(2)) : name
        return find(#"\bfunc\s+\#(NSRegularExpression.escapedPattern(for: bare))\s*\("#)
    }

    func stories(ofType type: String) -> [StoryId] {
        find(#"\b(struct|class|actor|enum)\s+\#(NSRegularExpression.escapedPattern(for: type))\b"#)
    }

    private func find(_ pattern: String) -> [StoryId] {
        for lines in files {
            for (index, line) in lines.enumerated() where line.range(of: pattern, options: .regularExpression) != nil {
                // The attribute starts on one of the lines above the declaration.
                for start in stride(from: index, through: max(0, index - 12), by: -1) {
                    let text = lines[start]
                    if text.contains("@Test") || text.contains("@Suite") {
                        return StoriesScanner.stories(in: StoriesScanner.attribute(from: lines[start...index]))
                    }
                    if start < index, text.contains("}") { break }
                }
                return []
            }
        }
        return []
    }
}

#endif
