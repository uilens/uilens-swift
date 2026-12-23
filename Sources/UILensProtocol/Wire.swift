import Foundation

/// Why a request was refused or a connection ended. Codes are stable; messages are for people.
public struct WireFailure: Error, Hashable, Sendable, Codable, CustomStringConvertible {
    public enum Code: String, Hashable, Sendable, Codable {
        case unauthorized
        case incompatibleVersion = "incompatible-version"
        /// A frame that is empty, too large or not a message.
        case malformed
        /// A message this side does not know or did not negotiate.
        case unsupported
        case unknownStory = "unknown-story"
        case storyFailed = "story-failed"
        case busy
        case cancelled
        case timedOut = "timed-out"
        case disconnected
        case internalError = "internal"
    }
    public var code: Code
    public var message: String
    public init(_ code: Code, _ message: String) { (self.code, self.message) = (code, message) }
    public var description: String { message }
}

/// One message with its correlation: `id` is unique per sender and connection, and an answer names
/// the `id` it answers in `replyTo`. Events carry no `replyTo`.
public struct Envelope: Hashable, Sendable, Codable {
    public var id: UInt64
    public var replyTo: UInt64?
    public var message: Message
    public init(id: UInt64, replyTo: UInt64? = nil, message: Message) { (self.id, self.replyTo, self.message) = (id, replyTo, message) }
}

/// Frames are a 4-byte big-endian length and that many bytes of UTF-8 JSON.
public enum WireFormat {
    /// Large enough for a Retina capture, small enough that a broken peer cannot exhaust memory.
    public static let maxFrame = 16 * 1024 * 1024

    public static func encode(_ envelope: Envelope) throws(WireFailure) -> Data {
        let body: Data
        do { body = try encoder().encode(envelope) } catch { throw WireFailure(.malformed, "Cannot encode \(envelope.message.type): \(error)") }
        guard body.count <= maxFrame else { throw WireFailure(.malformed, "\(envelope.message.type) is \(body.count) bytes; a frame holds \(maxFrame)") }
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }

    public static func decode(_ body: Data) throws(WireFailure) -> Envelope {
        do { return try decoder().decode(Envelope.self, from: body) } catch { throw WireFailure(.malformed, "Not a UILens message: \(error)") }
    }

    /// Dates are milliseconds since 1970 everywhere on the wire and in exported reports.
    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

/// Cuts a byte stream into frames. After an error the stream has no known boundary any more, so
/// the connection must be closed.
public struct FrameReader: Sendable {
    private var buffer = Data()
    private let limit: Int
    public init(limit: Int = WireFormat.maxFrame) { self.limit = limit }

    public mutating func append(_ data: Data) { buffer.append(data) }

    public mutating func next() throws(WireFailure) -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, length <= limit else { throw WireFailure(.malformed, "A frame of \(length) bytes is not allowed (1 to \(limit))") }
        guard buffer.count >= 4 + length else { return nil }
        let body = Data(buffer.dropFirst(4).prefix(length))
        buffer = Data(buffer.dropFirst(4 + length))
        return body
    }
}
