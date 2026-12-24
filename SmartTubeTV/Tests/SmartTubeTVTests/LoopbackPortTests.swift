import Foundation
import Network
import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

// Here and not with the other tests of the listener: macOS never hands a taken port out, tvOS does.

@Suite("Ports of the servers on this device", .timeLimit(.minutes(1)))
struct LoopbackPortTests {
    /// Listens on 127.0.0.1 alone, as other programs do.
    private final class OtherProgram {
        let port: UInt16
        private let descriptor: Int32

        init() throws {
            descriptor = socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let descriptor = descriptor
            let isListening = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, length) == 0 && listen(descriptor, 5) == 0
                        && getsockname(descriptor, $0, &length) == 0
                }
            }
            port = UInt16(bigEndian: address.sin_port)
            try #require(isListening && port != 0)
        }

        deinit { close(descriptor) }
    }

    @Test("A port another program answers on isn't taken")
    func takenPort() async throws {
        let other = try OtherProgram()
        let port = try #require(NWEndpoint.Port(rawValue: other.port))
        let listener = try #require(NWListener.loopback(on: port))
        defer { listener.cancel() }
        listener.newConnectionHandler = { $0.cancel() }
        #expect(await listener.startListening { _ in }.value == nil)
        withExtendedLifetime(other) {}
    }

    @Test("A stopped server has no address and doesn't come back")
    func stopped() async {
        let server = LoopbackHTTPServer { _, _ in }
        #expect(await server.start())
        #expect(server.address != nil)
        server.stop()
        #expect(server.address == nil)
        #expect(await !server.start())
        #expect(server.address == nil)
    }
}
