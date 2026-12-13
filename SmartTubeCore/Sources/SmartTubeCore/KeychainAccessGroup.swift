import Foundation

// MARK: - KeychainAccessGroup
//
// The keychain group the sign-in is kept in. Left to the default, the group depends on how the
// app was signed: Xcode signs it without a keychain group, so it uses its application identifier,
// while atvloadly copies the profile's `TEAMID.*` keychain group and saves elsewhere. Moving
// between the two then lost the sign-in. Both can use the application identifier, so the items
// are kept there explicitly.

enum KeychainAccessGroup {
    /// The running app's application identifier (`TEAMID.bundle-id`), read from its embedded
    /// provisioning profile; nil where there is none (the simulator, tests).
    static let current: String? = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap(appIdentifier(inProfile:))

    /// The application identifier in a provisioning profile: a signed envelope around an XML
    /// property list, whose `Entitlements` name it.
    static func appIdentifier(inProfile data: Data) -> String? {
        guard let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
            let plist = try? PropertyListSerialization.propertyList(
                from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any]
        else { return nil }
        return entitlements["application-identifier"] as? String
    }
}
