import Testing

@testable import SmartTubeCore

@Suite("LocalNetworkAddress")
struct LocalNetworkAddressTests {

    @Test func privateIPv4Addresses() {
        #expect(LocalNetworkAddress.isPrivateIPv4("10.1.2.3"))
        #expect(LocalNetworkAddress.isPrivateIPv4("172.20.0.1"))
        #expect(LocalNetworkAddress.isPrivateIPv4("192.168.0.5"))
        #expect(!LocalNetworkAddress.isPrivateIPv4("172.32.0.1"))
        #expect(!LocalNetworkAddress.isPrivateIPv4("example.com"))
        #expect(!LocalNetworkAddress.isPrivateIPv4("192.168.0.5.evil.com"))
    }
}
