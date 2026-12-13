import Foundation
import SwiftUI
import Testing
import UILensCore
import UILensRuntime
#if os(macOS)
import AppKit
import PixelDiff
import PixelDiffXCTest
import UILensGoldens
#else
import UIKit
#endif

/// Golden snapshots of registered stories for Swift Testing.
///
/// A story is rendered offscreen with the catalog's own host and a pinned environment: appearance,
/// locale, Dynamic Type, reduced motion and the story clock come from `StoryEnvironment`; the
/// scale is fixed rather than read from the attached display. On macOS the image is compared in the
/// test with pixel-diff. On iOS it is captured for the probe, which compares it on the Mac.
@MainActor
public struct StorySnapshots {
    public enum Appearance: String, Sendable, CaseIterable { case light, dark }

    public let registry: StoryRegistry
    public let goldens: URL
    let projectRoot: URL

    /// `goldens` is the root that `GoldenKey.relativePath` is resolved against. Artifacts and
    /// captures default to `.uilens/` next to the project that holds `file`.
    public init(registry: StoryRegistry, goldens: URL, file: StaticString = #filePath) {
        self.registry = registry
        self.goldens = goldens
        projectRoot = Self.projectRoot(of: URL(fileURLWithPath: "\(file)"))
    }

    /// Renders `id` and checks it against its golden. A missing golden cancels the test, which the
    /// Tests panel shows as skipped: a platform without goldens is not a regression.
    public func verify(_ id: String, appearance: Appearance = .light, sourceLocation: SourceLocation = #_sourceLocation) throws {
        guard let storyId = try? StoryId(id), let story = registry.story(storyId) else {
            Issue.record("No story \(id) in the registry", sourceLocation: sourceLocation)
            return
        }
        var environment = StoryEnvironment()
        environment.appearance = appearance == .dark ? .dark : .light
        let instance = StoryInstance(story, log: ActionLog(), telemetry: RenderTelemetry(), environment: environment)
        let test = Test.current.map { TestId.stable($0.id.description) } ?? TestId("unknown")
        let (image, scale) = try render(instance, appearance: appearance)
        let key = GoldenKey(platform: Self.platform, osMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                            idiom: Self.idiom, renderer: story.apple.source, appearance: appearance.rawValue,
                            viewport: story.entry.viewport, scale: scale, story: storyId)
        try check(image, key: key, test: test, sourceLocation: sourceLocation)
    }

    private func folder(_ key: String, default name: String) -> URL {
        if let custom = ProcessInfo.processInfo.environment[key], custom.hasPrefix("/") { return URL(fileURLWithPath: custom) }
        return projectRoot.appendingPathComponent(".uilens").appendingPathComponent(name)
    }

    /// The nearest folder above the test file with a package, an Xcode project or a Git checkout:
    /// Xcode runs tests in an unrelated working directory.
    static func projectRoot(of file: URL) -> URL {
        let fm = FileManager.default
        var dir = file.deletingLastPathComponent()
        while dir.path != "/" {
            let entries = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            if entries.contains(where: { $0 == "Package.swift" || $0 == ".git" || $0.hasSuffix(".xcodeproj") }) { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return file.deletingLastPathComponent()
    }

    #if os(macOS)
    static let platform = "macos"
    static let idiom = "mac"
    static let scale = 2

    private func render(_ instance: StoryInstance, appearance: Appearance) throws -> (CGImage, Int) {
        let viewport = instance.registered.entry.viewport
        let content = StoryHostView(instance: instance)
            .modifier(SnapshotFrame(viewport: viewport))
            .background(Color(nsColor: .windowBackgroundColor))
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        window.contentView = host
        Self.settle()
        host.frame = CGRect(origin: .zero, size: viewport.map { CGSize(width: $0.width, height: $0.height) } ?? host.fittingSize)
        Self.settle()
        let image = try SnapshotRenderer.image(of: host, appearance: appearance == .dark ? .dark : .light, scale: CGFloat(Self.scale))
        return (image, Self.scale)
    }

    private func check(_ image: CGImage, key: GoldenKey, test: TestId, sourceLocation: SourceLocation) throws {
        let artifacts = folder(SnapshotSettings.artifactsKey, default: "artifacts").appendingPathComponent(SnapshotSettings.artifactFolder(for: test))
        let outcome = try GoldenComparator.compare(actual: PixelImage(cgImage: image), key: key, goldens: goldens, artifacts: artifacts,
                                                   record: SnapshotSettings.isRecording(), test: test.value)
        switch outcome {
        case .matched: break
        case .recorded(let golden):
            Issue.record("Recorded golden \(golden)", severity: .warning, sourceLocation: sourceLocation)
        case .missing(let message):
            try Test.cancel(Comment(rawValue: message), sourceLocation: sourceLocation)
        case .failed(let message, let files):
            for file in files {
                if let data = FileManager.default.contents(atPath: file.path) {
                    Attachment.record(data, named: "\(key.artifactName).\(file.role.rawValue.lowercased()).png", sourceLocation: sourceLocation)
                }
            }
            Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation)
        }
    }
    #else
    static let platform = "ios"
    static var idiom: String { UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone" }
    static let scale = 3

    private func render(_ instance: StoryInstance, appearance: Appearance) throws -> (CGImage, Int) {
        let viewport = instance.registered.entry.viewport
        let content = StoryHostView(instance: instance)
            .modifier(SnapshotFrame(viewport: viewport))
            .background(Color(uiColor: .systemBackground))
        let controller = UIHostingController(rootView: content)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 1366))
        window.overrideUserInterfaceStyle = appearance == .dark ? .dark : .light
        window.rootViewController = controller
        window.isHidden = false
        Self.settle()
        let size = viewport.map { CGSize(width: $0.width, height: $0.height) }
            ?? controller.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.view.layoutIfNeeded()
        Self.settle()
        let format = UIGraphicsImageRendererFormat()
        format.scale = CGFloat(Self.scale)
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        window.isHidden = true
        guard let cg = image.cgImage else { throw SnapshotError("Rendering \(instance.id) produced no image") }
        return (cg, Self.scale)
    }

    /// pixel-diff runs on the Mac only, so the capture is written where the probe finds it.
    private func check(_ image: CGImage, key: GoldenKey, test: TestId, sourceLocation: SourceLocation) throws {
        guard let png = UIImage(cgImage: image).pngData() else { throw SnapshotError("Could not encode \(key.story) as PNG") }
        let root = folder(SnapshotSettings.capturesKey, default: "captures")
        let file = root.appendingPathComponent(SnapshotSettings.artifactFolder(for: test)).appendingPathComponent(key.relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: file, options: .atomic)
        Attachment.record(png, named: "\(key.artifactName).actual.png", sourceLocation: sourceLocation)
        let line = try JSONEncoder().encode(SnapshotCapture(test: test, key: key, actual: file.path, goldens: goldens.path)) + Data("\n".utf8)
        let manifest = root.appendingPathComponent(SnapshotSettings.capturesManifest)
        if let handle = try? FileHandle(forWritingTo: manifest) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: manifest)
        }
    }
    #endif

    /// Native hosts and SwiftUI commit on the next run-loop turns; a capture before then shows the
    /// placeholder or a half-laid-out view.
    static func settle() {
        for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    }
}

struct SnapshotError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// A viewport story is laid out at its logical size; any other at its ideal size, as on the canvas.
private struct SnapshotFrame: ViewModifier {
    let viewport: Viewport?
    func body(content: Content) -> some View {
        if let viewport {
            content.frame(width: CGFloat(viewport.width), height: CGFloat(viewport.height))
        } else {
            content.fixedSize()
        }
    }
}
