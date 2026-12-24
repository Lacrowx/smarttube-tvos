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
    /// Returns once the headers are there. The download waits while the body isn't read: a file can be
    /// far larger than the memory. Cancelling the caller, or letting go of the body, ends it.
    public func streamedResponse(for request: URLRequest) async throws -> StreamedResponse {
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
    private var unread = UnreadBytes()
    private weak let task: URLSessionTask?
    private let arrived: AsyncThrowingStream<Data, any Error>
    private let pieces: AsyncThrowingStream<Data, any Error>.Continuation

    init(of task: URLSessionTask) {
        self.task = task
        (arrived, pieces) = AsyncThrowingStream.makeStream()
        super.init()
        pieces.onTermination = { [weak task] _ in task?.cancel() }
    }

    fileprivate func nextPiece() async throws -> Data? {
        var unread = arrived.makeAsyncIterator()
        let piece = try await unread.next()
        count(-(piece?.count ?? 0))
        return piece
    }

    private func count(_ bytes: Int) {
        lock.withLock {
            switch unread.add(bytes) {
            case true: task?.suspend()
            case false: task?.resume()
            case nil: break
            }
        }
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
        let reader = StreamedBody(of: self, from: dataTask)
        let body = AsyncThrowingStream { try await reader.download.nextPiece() }
        takeWaiting()?.resume(returning: StreamedResponse(head: head, body: body))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        count(data.count)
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

/// How far a download gets ahead of who reads it.
struct UnreadBytes {
    static let limit = 4 << 20
    private var count = 0
    private var isFull = false

    /// Counts bytes that arrived, or with a negative number those read. Returns true when the
    /// download has to wait from now on, false when it may go on again, nil when that stays.
    mutating func add(_ bytes: Int) -> Bool? {
        count += bytes
        let isFull = count >= Self.limit
        guard isFull != self.isFull else { return nil }
        self.isFull = isFull
        return isFull
    }
}

/// The reading end of a download, which ends with it.
private final class StreamedBody: Sendable {
    let download: StreamedDownload
    private let task: URLSessionTask

    init(of download: StreamedDownload, from task: URLSessionTask) {
        self.download = download
        self.task = task
    }

    deinit { task.cancel() }
}
