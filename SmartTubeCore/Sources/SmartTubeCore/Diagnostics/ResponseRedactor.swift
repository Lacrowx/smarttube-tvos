import Foundation

/// Takes out of an answer what identifies the device or the account, before it is written:
/// session IDs, account names, e-mail and IP addresses, and the signed parts of stream and
/// tracking URLs. What was watched stays: the journal is for finding out why a feed broke.
enum ResponseRedactor {
    static let removed = "removed"

    static func redact(_ body: Data) -> Data {
        if let json = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed),
            let redacted = try? JSONSerialization.data(withJSONObject: redact(json), options: .fragmentsAllowed)
        {
            return redacted
        }
        // Latin-1 reads any bytes.
        let text = String(bytes: body, encoding: .utf8) ?? String(bytes: body, encoding: .isoLatin1) ?? ""
        return Data(redact(text).utf8)
    }

    /// Lowercase and without underscores. Every string below such a key goes.
    private static let privateKeys: Set<String> = [
        "email", "channelhandle", "guideaccountentryrenderer", "accountitem", "remotehost", "supportedtokens",
    ]
    /// Private in any key that contains them: YouTube has `datasyncId` and `datasyncIdToken`.
    private static let privateKeyParts = [
        "visitordata", "datasyncid", "gaiaid", "sessionid", "pageid", "cachekey",
        "rollouttoken", "signintoken", "accesstoken", "refreshtoken",
        "accountname", "accountbyline", "accountphoto", "accountemail", "accountheaderrenderer",
    ]

    private static func isPrivate(_ key: String) -> Bool {
        let name = key.replacingOccurrences(of: "_", with: "").lowercased()
        return privateKeys.contains(name) || privateKeyParts.contains(where: name.contains)
    }

    private static func redact(_ value: Any) -> Any {
        switch value {
        case let dictionary as [String: Any]:
            // `serviceTrackingParams` lists its values as `{key: "visitor_data", value: "…"}`.
            let namesPrivateValue = (dictionary["key"] as? String).map(isPrivate) ?? false
            return Dictionary(
                uniqueKeysWithValues: dictionary.map { key, value in
                    (key, isPrivate(key) || (namesPrivateValue && key == "value") ? emptied(value) : redact(value))
                })
        case let array as [Any]: return array.map(redact)
        case let string as String: return redact(string)
        default: return value
        }
    }

    private static func emptied(_ value: Any) -> Any {
        switch value {
        case let dictionary as [String: Any]: dictionary.mapValues(emptied)
        case let array as [Any]: array.map(emptied)
        case is String: removed
        default: value
        }
    }

    // MARK: - Strings

    /// `name=value` in a query, also percent-encoded inside another URL, and `/name/value` in an
    /// HLS path. Single-letter and short names only count in a query.
    private static let patterns: [(NSRegularExpression, String)] = {
        let value = #"(?:[^&/?#%\s"]|%(?!26|2F|3F)[0-9A-Fa-f]{2})*"#
        return [
            (
                #"((?:^|[?&]|%3F|%26)(?:ip|sig|signature|lsig|s|pot|spc|ei|vm|of|vd|pageid|uga)(?:=|%3D))"# + value,
                "$1" + removed
            ),
            (#"(/(?:ip|sig|lsig|pot|spc|ei|vm)/)"# + value, "$1" + removed),
            // Starts only where a name can start: a try at every letter of a long token takes minutes.
            (#"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"#, removed),
            (#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, removed),
            (ipv6, removed),
        ].map { pattern, template in
            // The patterns are literals: one that doesn't compile fails every test.
            // swiftlint:disable:next force_try
            (try! NSRegularExpression(pattern: pattern), template)
        }
    }()

    /// All eight groups, or fewer with one `::`. A time such as `1:02:03` has neither.
    private static let ipv6: String = {
        let group = "[0-9A-Fa-f]{1,4}"
        let all = "\(group)(?::\(group)){7}"
        let shortened = "\(group)(?::\(group)){0,6}::(?:\(group)(?::\(group)){0,6})?"
        return #"(?<![\w:])(?:"# + all + "|" + shortened + #")(?![\w:])"#
    }()

    static func redact(_ string: String) -> String {
        guard string.contains(where: { "=%/@.:".contains($0) }) else { return string }
        return patterns.reduce(string) { text, rule in
            rule.0.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
        }
    }
}
