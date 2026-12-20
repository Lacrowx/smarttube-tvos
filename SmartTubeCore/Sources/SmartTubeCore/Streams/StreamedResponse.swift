import Foundation

/// A response whose body is passed on while it still arrives.
public struct StreamedResponse: Sendable {
    public let head: HTTPURLResponse
    public let body: AsyncThrowingStream<Data, any Error>

    public init(head: HTTPURLResponse, body: AsyncThrowingStream<Data, any Error>) {
        self.head = head
        self.body = body
    }
}

extension URLSession {
    /// Returns once the headers are there. Cancelling the caller, or who reads the body, ends the download.
    func streamedResponse(for request: URLRequest) async throws -> StreamedResponse {
        let task = dataTask(with: request)
        let download = StreamedDownload(of: task)
        task.delegate = download
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.reportHead(to: continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Passes one task's response on: its headers to who waits for them, then its body piece by piece.
private final class StreamedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var waitingForHead: CheckedContinuation<StreamedResponse, any Error>?
    private var isOver = false
    private let body: AsyncThrowingStream<Data, any Error>
    private let pieces: AsyncThrowingStream<Data, any Error>.Continuation

    init(of task: URLSessionTask) {
        (body, pieces) = AsyncThrowingStream.makeStream()
        super.init()
        pieces.onTermination = { [weak task] _ in task?.cancel() }
    }

    func reportHead(to continuation: CheckedContinuation<StreamedResponse, any Error>) {
        // Cancelled before it started, the download can be over already.
        let isOver = lock.withLock {
            if !self.isOver { waitingForHead = continuation }
            return self.isOver
        }
        if isOver { continuation.resume(throwing: CancellationError()) }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let head = response as? HTTPURLResponse else { return completionHandler(.cancel) }
        takeWaiting()?.resume(returning: StreamedResponse(head: head, body: body))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        pieces.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.withLock { isOver = true }
        takeWaiting()?.resume(throwing: error ?? URLError(.badServerResponse))
        pieces.finish(throwing: error)
    }

    private func takeWaiting() -> CheckedContinuation<StreamedResponse, any Error>? {
        lock.withLock {
            defer { waitingForHead = nil }
            return waitingForHead
        }
    }
}
