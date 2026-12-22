import Foundation
import SmartTubeCore

extension MediaHTTP {
    /// Reads the init section and `sidx` index in the first `length` bytes of a DASH file.
    func dashIndex(
        of url: URL, headers: StreamHeaders, over connections: MediaConnections, length: Int = 262_144,
        timeout: TimeInterval = 5
    ) async -> DASHSegmentIndex? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setHeaders(headers)
        request.setValue("bytes=0-\(length - 1)", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await data(for: request, over: connections),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return DASHSegmentIndex.parse(data)
    }
}
