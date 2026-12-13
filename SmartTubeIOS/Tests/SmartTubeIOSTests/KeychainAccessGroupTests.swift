import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Keychain access group")
struct KeychainAccessGroupTests {

    /// A provisioning profile is a signed (CMS) envelope around an XML property list.
    private func profile(entitlements: [String: Any]) throws -> Data {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["Name": "Test", "Entitlements": entitlements], format: .xml, options: 0)
        return Data([0x30, 0x82, 0x3C, 0x3F, 0x00]) + plist + Data([0x00, 0xA0, 0x82, 0x3C])
    }

    @Test("The group is the profile's application identifier")
    func appIdentifier() throws {
        let data = try profile(entitlements: [
            "application-identifier": "TEAM123456.com.example.app",
            "keychain-access-groups": ["TEAM123456.*"],
        ])
        #expect(KeychainAccessGroup.appIdentifier(inProfile: data) == "TEAM123456.com.example.app")
    }

    @Test("No group without a profile or an application identifier", arguments: [Data(), Data("not a profile".utf8)])
    func noGroup(data: Data) {
        #expect(KeychainAccessGroup.appIdentifier(inProfile: data) == nil)
    }

    @Test("No group when the profile names no application identifier")
    func missingIdentifier() throws {
        let data = try profile(entitlements: ["keychain-access-groups": ["TEAM123456.*"]])
        #expect(KeychainAccessGroup.appIdentifier(inProfile: data) == nil)
    }
}
