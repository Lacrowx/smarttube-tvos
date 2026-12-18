import AVFoundation
import Foundation
import SmartTubeCore

/// Lets AVPlayer fetch the scrub-preview segments of one video in turn (`ScrubPreviews`), by
/// answering each request with a redirect to the segment once its turn comes.
final class PreviewSegmentRedirector: @unchecked Sendable {
    private let lock = NSLock()
    private var pacer = RequestPacer<ObjectIdentifier>(interval: ScrubPreviews.segmentInterval)
    private var waiting: [ObjectIdentifier: (request: AVAssetResourceLoadingRequest, url: URL)] = [:]
    private var redirecting: Task<Void, Never>?

    func redirect(_ loadingRequest: AVAssetResourceLoadingRequest, to segment: URL) {
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock {
            waiting[key] = (loadingRequest, segment)
            pacer.add(key)
            if redirecting == nil {
                redirecting = Task { [self] in await redirectInTurn() }
            }
        }
    }

    func cancel(_ loadingRequest: AVAssetResourceLoadingRequest) {
        let key = ObjectIdentifier(loadingRequest)
        lock.withLock {
            waiting.removeValue(forKey: key)
            pacer.remove(key)
        }
    }

    private func redirectInTurn() async {
        while true {
            let (turn, next) = lock.withLock {
                let turn = pacer.next(now: Date())
                switch turn {
                case .start(let key): return (turn, waiting.removeValue(forKey: key))
                case .idle: redirecting = nil
                case .wait: break
                }
                return (turn, nil)
            }
            switch turn {
            case .idle: return
            case .wait(let seconds): try? await Task.sleep(for: .seconds(seconds))
            case .start:
                guard let next, !next.request.isCancelled else { continue }
                next.request.redirect = URLRequest(url: next.url)
                next.request.response = HTTPURLResponse(
                    url: next.url, statusCode: 302, httpVersion: nil,
                    headerFields: ["Location": next.url.absoluteString])
                next.request.finishLoading()
            }
        }
    }
}
