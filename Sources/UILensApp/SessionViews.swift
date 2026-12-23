#if os(macOS)
import SwiftUI
import UILensCore
import UILensManager
import UILensProtocol
import UILensRuntime

/// A project: its catalog once there is one, before that its first build.
struct SessionView: View {
    let session: ProjectSession

    var body: some View {
        if let manager = session.manager {
            ManagerView(state: manager, reload: session.shownStatus) { FindTestsView(session: session) }
        } else {
            FirstBuildView(session: session)
        }
    }
}

/// Stands on the canvas for a story of the host: its last still image, or why there is none.
struct RemoteStoryView: View {
    weak var session: ProjectSession?
    let story: StoryId

    var body: some View {
        if let session {
            switch session.statuses[story] {
            case let status? where status.phase == .failed:
                StoryMessageView(symbol: "exclamationmark.triangle", title: "The story failed", detail: String((status.message ?? "").prefix(2000)), isError: true)
            case let status? where status.phase == .unsupported:
                StoryMessageView(symbol: "nosign", title: "Not available here", detail: String((status.message ?? "").prefix(2000)))
            default:
                if let still = session.stills[story] {
                    Image(still.image, scale: still.scale, label: Text("Still image of \(story.value)"))
                } else if session.hostPhase == .lost {
                    StoryMessageView(symbol: "bolt.slash", title: "The preview host is not running", detail: session.problem ?? "")
                } else {
                    ProgressView().controlSize(.small).padding()
                }
            }
        }
    }
}

/// Says that the canvas shows an image, leads to the live story, and reports trouble with the host.
struct PreviewBar: View {
    let session: ProjectSession?

    var body: some View {
        if let session {
            HStack(spacing: 8) {
                Label(caption(session), systemImage: "photo").foregroundStyle(ManagerColors.textSecondary).lineLimit(1)
                    .accessibilityIdentifier("uilens.still.caption")
                if let problem = session.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(ManagerColors.statusError)
                        .lineLimit(2).textSelection(.enabled).help(problem)
                        .accessibilityIdentifier("uilens.host.problem")
                }
                Spacer(minLength: 8)
                if session.isBuilding {
                    ProgressView().controlSize(.mini)
                    Button("Cancel Build") { session.cancelBuild() }.accessibilityIdentifier("uilens.build.cancel")
                } else if let packages = session.missingPackages {
                    Label("Packages have to be downloaded", systemImage: "arrow.down.circle").foregroundStyle(ManagerColors.textSecondary).help(packages)
                    DownloadButton(session: session)
                } else if session.isCancelled {
                    Text("Build cancelled").foregroundStyle(ManagerColors.textSecondary)
                    Button("Build Again") { session.rebuild() }.accessibilityIdentifier("uilens.build.again")
                } else if session.hostPhase == .starting { ProgressView().controlSize(.mini) }
                if session.hostPhase == .lost || session.problem != nil {
                    Button("Restart Host") { Task { await session.dropAndRestart() } }.accessibilityIdentifier("uilens.host.restart")
                }
                if session.hasPreviewWindow {
                    Button("Interact in Preview Window", systemImage: "cursorarrow.rays") { session.openPreviewWindow() }
                        .help("Show the live story in a window of the preview host")
                        .accessibilityIdentifier("uilens.host.interact")
                }
            }
            .font(ManagerType.caption).controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 5)
        }
    }

    private func caption(_ session: ProjectSession) -> String {
        guard let host = session.channel?.hello.process else { return "Still image from before the preview host stopped" }
        return (host.platform == .macOS ? "Still image" : "Still image; the live story is in the simulator") + (host.configuration == .optimized ? " · optimized build" : "")
    }
}

private struct DownloadButton: View {
    let session: ProjectSession
    var body: some View {
        Button("Download Packages") { session.downloadAndBuild() }
            .help("Downloads \(session.missingPackages ?? "them") and builds the preview host")
            .accessibilityIdentifier("uilens.build.download")
    }
}

/// Shown until the first host is connected.
struct FirstBuildView: View {
    let session: ProjectSession

    var body: some View {
        let status = session.reload.status
        VStack(spacing: 14) {
            if session.isCancelled {
                Label("Build cancelled", systemImage: "stop.circle").font(ManagerType.heading)
                Text("\(session.project.config.name) is built again when you save a file.").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                Button("Build Again") { session.rebuild() }.accessibilityIdentifier("uilens.build.again")
            } else if let packages = session.missingPackages {
                Label("Packages have to be downloaded", systemImage: "arrow.down.circle").font(ManagerType.heading)
                ScrollView { Text(packages).font(ManagerType.code).textSelection(.enabled) }.frame(maxWidth: 640, maxHeight: 200).fixedSize(horizontal: false, vertical: true)
                DownloadButton(session: session)
            } else if !session.isBuilding, status?.phase == .failed || session.problem != nil {
                Label("The preview host of \(session.project.config.name) is not running", systemImage: "exclamationmark.triangle.fill")
                    .font(ManagerType.heading)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array((status?.diagnostics ?? []).prefix(20).enumerated()), id: \.offset) { _, d in
                            Text("\((d.file as NSString).lastPathComponent):\(d.line):\(d.column): \(d.message)")
                        }
                        if status?.diagnostics.isEmpty != false { Text(status?.message.isEmpty == false ? status!.message : session.problem ?? "") }
                    }
                    .font(ManagerType.code).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 720, maxHeight: 280).fixedSize(horizontal: false, vertical: true)
                Text("It is built again when you save a file.").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary)
                Button("Build Again") { session.rebuild() }.accessibilityIdentifier("uilens.build.again")
            } else {
                ProgressView()
                Text(session.hostPhase == .starting ? "Starting the preview host…" : "Building the preview host of \(session.project.config.name)…").font(ManagerType.heading)
                Text(session.buildOutput.last ?? " ").font(ManagerType.code).foregroundStyle(ManagerColors.textSecondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 640)
                if session.isBuilding { Button("Cancel Build") { session.cancelBuild() }.accessibilityIdentifier("uilens.build.cancel") }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("uilens.firstbuild")
    }
}

/// Finding tests compiles them, so it happens only when asked for.
struct FindTestsView: View {
    let session: ProjectSession

    var body: some View {
        ContentUnavailableView {
            Label(session.isTesting ? "Finding tests…" : "Tests", systemImage: "checklist")
        } description: {
            Text(session.isTesting ? "The tests are being built." : session.missingTestPackages ?? "Finding the tests of this project builds them. Nothing runs until you choose it.")
        } actions: {
            if session.isTesting { ProgressView().controlSize(.small) }
            else if session.missingTestPackages != nil {
                Button("Download Packages") { session.findTests(downloading: true) }.accessibilityIdentifier("uilens.tests.download")
            }
            else { Button("Find Tests") { session.findTests() }.accessibilityIdentifier("uilens.tests.find") }
        }
    }
}
#endif
