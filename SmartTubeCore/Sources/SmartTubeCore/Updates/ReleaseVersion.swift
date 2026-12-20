import Foundation

/// Which releases the app updates to.
public enum UpdateChannel: String, CaseIterable, Sendable {
    case stable
    /// Betas as well: GitHub pre-releases, tagged like v6.1-beta.2.
    case beta
}

/// A release's version: "6.1", "6.1.2", or a beta of one, "6.1-beta.2". A version's betas come
/// before it, so 6.1 is newer than every 6.1 beta.
public struct ReleaseVersion: Comparable, Sendable, CustomStringConvertible {
    public let description: String
    /// Without trailing zeros: 6.1.0 is 6.1.
    private let numbers: [Int]
    private let beta: Int?

    /// From a tag or a version: "v6.1-beta.2", "6.1". Nil for anything else.
    public init?(_ text: String) {
        let version = text.hasPrefix("v") ? String(text.dropFirst()) : text
        var release = Substring(version)
        var beta: Int?
        if let marker = version.range(of: "-beta.") {
            guard let number = Int(version[marker.upperBound...]), number >= 0 else { return nil }
            beta = number
            release = version[..<marker.lowerBound]
        }
        let parts = release.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        var numbers = parts.compactMap { $0 }
        while numbers.last == 0 { numbers.removeLast() }
        self.numbers = numbers
        self.beta = beta
        description = version
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.numbers == rhs.numbers && lhs.beta == rhs.beta
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        guard lhs.numbers == rhs.numbers else { return lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
        switch (lhs.beta, rhs.beta) {
        case let (lhsBeta?, rhsBeta?): return lhsBeta < rhsBeta
        case (.some, nil): return true
        default: return false
        }
    }
}
