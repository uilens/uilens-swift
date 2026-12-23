import Foundation
import UILensCore

/// Everything the two sides say. Encoded as `{"type": "<name>", "payload": {…}}`; a type this build
/// does not know decodes to ``unknown(_:)`` and is answered with `unsupported`, never a crash.
public enum Message: Hashable, Sendable {
    // Host → desktop
    case hello(Hello)
    case catalog(CatalogPayload)
    case storyStatus(StoryStatus)
    case action(ActionRecord)
    case profileEvent(ProfileEvent)
    case log(String)

    // Desktop → host
    case welcome(Welcome)
    case select(Selection)
    case setArgs(ArgsUpdate)
    case setEnvironment(StoryEnvironment)
    case remount(StoryId)
    case window(WindowPlacement)
    case capture(StoryId)
    case profile(ProfileRequest)
    /// Cancels the request with this envelope id. The cancelled request still gets its own answer.
    case cancel(UInt64)
    case ping
    case shutdown

    // Answers
    case ok
    case argsResult(ArgsResult)
    case image(CapturedImage)
    case failure(WireFailure)

    case unknown(String)
}

/// The catalog as the exact bytes of `index.json` (schema 1) and `apple-index.json`, so the reader
/// that rejects a bad file rejects a bad message in the same way.
public struct CatalogPayload: Hashable, Sendable, Codable {
    public var index: Data
    public var appleIndex: Data
    public var issues: [String]
    public init(index: Data, appleIndex: Data, issues: [String]) { (self.index, self.appleIndex, self.issues) = (index, appleIndex, issues) }
}

/// Shows a story with the state the desktop holds for it. Args are the overrides only; an arg that
/// is not listed takes its default.
public struct Selection: Hashable, Sendable, Codable {
    public var story: StoryId
    public var args: [String: ArgValue]
    public var environment: StoryEnvironment
    public init(story: StoryId, args: [String: ArgValue] = [:], environment: StoryEnvironment = .init()) {
        (self.story, self.args, self.environment) = (story, args, environment)
    }
}

/// Replaces the overrides of a story (Mode A). `revision` grows with every update, so a host can
/// drop an update that a later one has overtaken.
public struct ArgsUpdate: Hashable, Sendable, Codable {
    public var story: StoryId
    public var args: [String: ArgValue]
    public var revision: Int
    public init(story: StoryId, args: [String: ArgValue], revision: Int) { (self.story, self.args, self.revision) = (story, args, revision) }
}

public struct ArgsResult: Hashable, Sendable, Codable {
    public var revision: Int
    /// Arg name → why it was refused; the old value stays.
    public var rejected: [String: String]
    /// Arg change to the next run-loop turn after the commit, in the host. Not a GPU timestamp.
    public var renderMillis: Double?
    public init(revision: Int, rejected: [String: String] = [:], renderMillis: Double? = nil) {
        (self.revision, self.rejected, self.renderMillis) = (revision, rejected, renderMillis)
    }
}

public struct StoryStatus: Hashable, Sendable, Codable {
    public enum Phase: String, Hashable, Sendable, Codable { case mounted, failed, unsupported }
    public var story: StoryId
    public var phase: Phase
    public var message: String?
    /// Laid-out size in points.
    public var width: Double
    public var height: Double
    public init(story: StoryId, phase: Phase, message: String? = nil, width: Double = 0, height: Double = 0) {
        (self.story, self.phase, self.message, self.width, self.height) = (story, phase, message, width, height)
    }
}

/// A callback a story made. Arguments are descriptions, cut to `maxArgument` characters.
public struct ActionRecord: Hashable, Sendable, Codable {
    public static let maxArgument = 4096
    public var story: StoryId
    public var name: String
    public var arguments: [String]
    public var time: Date
    public init(story: StoryId, name: String, arguments: [String], time: Date) {
        (self.story, self.name, self.time) = (story, name, time)
        self.arguments = arguments.map { String($0.prefix(ActionRecord.maxArgument)) }
    }
}

/// Where the host puts its interactive preview window, in global screen points with a top-left
/// origin. A host without `preview-window` ignores it.
public struct WindowPlacement: Hashable, Sendable, Codable {
    public var x: Double, y: Double, width: Double, height: Double
    public var visible: Bool
    /// Bring the window to the front of its level. Does not take keyboard focus from the desktop.
    public var raise: Bool
    public init(x: Double, y: Double, width: Double, height: Double, visible: Bool = true, raise: Bool = false) {
        (self.x, self.y, self.width, self.height, self.visible, self.raise) = (x, y, width, height, visible, raise)
    }
}

/// A still image of the mounted story, as PNG.
public struct CapturedImage: Hashable, Sendable, Codable {
    public var story: StoryId
    public var png: Data
    public var scale: Double
    public init(story: StoryId, png: Data, scale: Double) { (self.story, self.png, self.scale) = (story, png, scale) }
}

extension Message {
    public var type: String {
        switch self {
        case .hello: "hello"
        case .catalog: "catalog"
        case .storyStatus: "story-status"
        case .action: "action"
        case .profileEvent: "profile-event"
        case .log: "log"
        case .welcome: "welcome"
        case .select: "select"
        case .setArgs: "set-args"
        case .setEnvironment: "set-environment"
        case .remount: "remount"
        case .window: "window"
        case .capture: "capture"
        case .profile: "profile"
        case .cancel: "cancel"
        case .ping: "ping"
        case .shutdown: "shutdown"
        case .ok: "ok"
        case .argsResult: "args-result"
        case .image: "image"
        case .failure: "failure"
        case .unknown(let type): type
        }
    }

    /// Whether this answer is the last one to its request. Only a running profile answers in parts.
    public var endsExchange: Bool {
        if case .profileEvent(.progress) = self { return false }
        return true
    }

    /// What must have been negotiated before this message may be sent; nil when nothing is needed.
    public var needs: Capability? {
        switch self {
        case .setArgs, .setEnvironment, .remount: .liveArgs
        case .window: .previewWindow
        case .capture: .capture
        case .profile: .profiling
        default: nil
        }
    }
}

extension Message: Codable {
    private enum CodingKeys: String, CodingKey { case type, payload }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func payload<T: Decodable>(_ type: T.Type = T.self) throws -> T { try c.decode(T.self, forKey: .payload) }
        switch try c.decode(String.self, forKey: .type) {
        case "hello": self = .hello(try payload())
        case "catalog": self = .catalog(try payload())
        case "story-status": self = .storyStatus(try payload())
        case "action": self = .action(try payload())
        case "profile-event": self = .profileEvent(try payload())
        case "log": self = .log(try payload())
        case "welcome": self = .welcome(try payload())
        case "select": self = .select(try payload())
        case "set-args": self = .setArgs(try payload())
        case "set-environment": self = .setEnvironment(try payload())
        case "remount": self = .remount(try payload())
        case "window": self = .window(try payload())
        case "capture": self = .capture(try payload())
        case "profile": self = .profile(try payload())
        case "cancel": self = .cancel(try payload())
        case "ping": self = .ping
        case "shutdown": self = .shutdown
        case "ok": self = .ok
        case "args-result": self = .argsResult(try payload())
        case "image": self = .image(try payload())
        case "failure": self = .failure(try payload())
        case let other: self = .unknown(other)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        switch self {
        case .hello(let v): try c.encode(v, forKey: .payload)
        case .catalog(let v): try c.encode(v, forKey: .payload)
        case .storyStatus(let v): try c.encode(v, forKey: .payload)
        case .action(let v): try c.encode(v, forKey: .payload)
        case .profileEvent(let v): try c.encode(v, forKey: .payload)
        case .log(let v): try c.encode(v, forKey: .payload)
        case .welcome(let v): try c.encode(v, forKey: .payload)
        case .select(let v): try c.encode(v, forKey: .payload)
        case .setArgs(let v): try c.encode(v, forKey: .payload)
        case .setEnvironment(let v): try c.encode(v, forKey: .payload)
        case .remount(let v), .capture(let v): try c.encode(v, forKey: .payload)
        case .window(let v): try c.encode(v, forKey: .payload)
        case .profile(let v): try c.encode(v, forKey: .payload)
        case .cancel(let v): try c.encode(v, forKey: .payload)
        case .argsResult(let v): try c.encode(v, forKey: .payload)
        case .image(let v): try c.encode(v, forKey: .payload)
        case .failure(let v): try c.encode(v, forKey: .payload)
        case .ping, .shutdown, .ok, .unknown: break
        }
    }
}
