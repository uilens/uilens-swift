import Testing
import UILensProtocol

/// Replaced by the transport tests of T9.1.
@Test func protocolVersionIsOne() { #expect(ProtocolVersion.current == ProtocolVersion(1, 0)) }
