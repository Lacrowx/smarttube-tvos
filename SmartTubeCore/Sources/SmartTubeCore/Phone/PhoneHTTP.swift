import Foundation

/// One HTTP/1.1 request of a phone's browser to the app's phone page.
public struct PhoneHTTPRequest: Equatable, Sendable {
    public let method: String
    /// Without the query.
    public let path: String
    public let query: [String: String]
    /// By lowercased name.
    public let headers: [String: String]
    public let body: Data

    public enum ParseResult: Equatable, Sendable {
        /// The header or the body has not ended yet: read more.
        case incomplete
        case request(PhoneHTTPRequest)
        case invalid
    }

    public static let maximumHeaderBytes = 16 * 1024
    /// A backup of the settings, with all their lists of channels, is the largest.
    public static let maximumBodyBytes = 1024 * 1024

    public static func parse(_ data: Data) -> ParseResult {
        // Browsers that try HTTPS first fall back to HTTP once that is refused; without an answer
        // they wait for a timeout.
        if let first = data.first, !(UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(first) { return .invalid }
        guard let headerEnd = data.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maximumHeaderBytes ? .invalid : .incomplete
        }
        guard headerEnd.lowerBound - data.startIndex <= maximumHeaderBytes,
            let text = String(data: data[..<headerEnd.lowerBound], encoding: .utf8)
        else { return .invalid }
        let lines = text.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ")
        guard requestLine.count == 3, requestLine[1].hasPrefix("/"),
            let target = URLComponents(string: String(requestLine[1]))
        else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard let length = Int(headers["content-length"] ?? "0"), (0...maximumBodyBytes).contains(length) else {
            return .invalid
        }
        let body = data[headerEnd.upperBound...]
        guard body.count >= length else { return .incomplete }
        let query = (target.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        return .request(
            PhoneHTTPRequest(
                method: String(requestLine[0]), path: target.path,
                query: Dictionary(query, uniquingKeysWith: { first, _ in first }), headers: headers,
                body: Data(body.prefix(length))))
    }

    /// Whether the browser asked for a private address, not for a name. A web page on the internet
    /// can point its own name at this device, and the browser would then let it read the answers.
    public var isForPrivateAddress: Bool {
        guard let host = headers["host"]?.split(separator: ":").first else { return false }
        return LocalNetworkAddress.isPrivateIPv4(String(host))
    }
}
