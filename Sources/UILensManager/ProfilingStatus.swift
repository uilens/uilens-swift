import SwiftUI
import UILensProtocol

/// One state of the host or of a run, in words. Every state has its own title and symbol, so none
/// is told by colour alone.
struct ProfilingStatus: Hashable {
    enum Tone { case neutral, busy, good, bad }
    var title: String
    var detail: String
    var symbol: String
    var tone: Tone

    var color: Color {
        switch tone {
        case .neutral: ManagerColors.textSecondary
        case .busy: ManagerColors.statusBusy
        case .good: ManagerColors.statusOK
        case .bad: ManagerColors.statusError
        }
    }

    /// Why no run can start now; nil when one can.
    static func host(_ readiness: ProfilingReadiness?) -> ProfilingStatus? {
        switch readiness {
        case .ready: nil
        case nil: .init(title: "Looking for a preview host", detail: "", symbol: "ellipsis.circle", tone: .neutral)
        case .noHost:
            .init(title: "No preview host", detail: "Stories are measured in the project's preview host. Open a project and wait until its host has started.",
                  symbol: "bolt.horizontal.circle", tone: .neutral)
        case .unsupported(let reason): .init(title: "This host cannot profile", detail: reason, symbol: "nosign", tone: .bad)
        }
    }

    /// Where the last run stands; nil before the first.
    static func run(_ phase: ProfilingModel.Phase) -> ProfilingStatus? {
        switch phase {
        case .idle: nil
        case .running(let done, let total): .init(title: "Running", detail: "\(done) of \(total) iterations", symbol: "stopwatch", tone: .busy)
        case .stopping(let done, let total):
            .init(title: "Stopping", detail: "\(done) of \(total) iterations; waiting for what the host measured", symbol: "hourglass", tone: .busy)
        case .ended(.completed, let note): .init(title: "Completed", detail: note ?? "", symbol: "checkmark.circle", tone: .good)
        case .ended(.cancelled, let note):
            .init(title: "Cancelled", detail: note ?? "The numbers cover only the iterations before the cancel.", symbol: "stop.circle", tone: .neutral)
        case .ended(.timedOut, let note):
            .init(title: "Timed out", detail: note ?? "The numbers cover only the iterations before the timeout.", symbol: "clock.badge.exclamationmark", tone: .bad)
        case .ended(.failed, let note): .init(title: "Run failed", detail: note ?? "The host gave no reason.", symbol: "xmark.octagon", tone: .bad)
        case .crashed(let note): .init(title: "The preview host stopped during the run", detail: note, symbol: "exclamationmark.triangle", tone: .bad)
        }
    }
}

#if os(macOS)
import AppKit

/// Instruments cannot be driven through public API; UILens only opens it and says what to look for.
@MainActor
enum Instruments {
    static let subsystem = "UILens", track = "Points of Interest"
    static var application: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Instruments") }

    static func open(_ url: URL) async -> String? {
        do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()); return nil } catch {
            return "Cannot open Instruments: \(error.localizedDescription)"
        }
    }
}
#endif
