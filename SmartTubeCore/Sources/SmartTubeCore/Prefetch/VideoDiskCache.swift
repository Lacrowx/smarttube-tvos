import Foundation

// MARK: - VideoDiskCache
//
// Serial-queue disk cache, accessed only from VideoPreloadCache methods, which provide isolation.
//
// What is stored: nextInfo, endCards, sponsorSegments, deArrowBranding.
// What is NOT stored: playerInfo (CDN URLs are IP-bound) or trackingURLs (auth-sensitive).
//
// Files live at: <Caches>/st-video-cache/<sanitisedVideoId>-<dataType>.json
// LRU eviction fires when directory size exceeds 20 MB.

final class VideoDiskCache: @unchecked Sendable {

    // MARK: - Configuration

    static let maxBytes: Int = 20 * 1024 * 1024  // 20 MB; internal for tests
    /// What an eviction trims down to. Trimming only to `maxBytes` left the estimate just under
    /// the scan threshold, so every later write scanned the whole directory again.
    static let evictionTarget = maxBytes * 7 / 10  // internal for tests
    private let queue = DispatchQueue(label: "st.disk-cache", qos: .utility)
    let cacheDir: URL  // internal for tests

    // MARK: - In-memory byte estimate
    // Running size estimate: a full directory scan per write was a CPU hot-spot; scan and evict only when it
    // nears the cap.
    private var estimatedBytes: Int = 0

    // MARK: - Init

    init(cacheDir: URL? = nil) {
        if let dir = cacheDir {
            self.cacheDir = dir
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            self.cacheDir = base.appendingPathComponent("st-video-cache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDir, withIntermediateDirectories: true)
        // The estimate starts from what earlier launches left, so the cap holds across
        // launches. One scan, on the queue, before any write.
        queue.async { [weak self] in
            guard let self else { return }
            self.estimatedBytes = self.directorySize()
            self.evictIfNeeded()
        }
    }

    /// The current byte estimate, after every queued write and the launch scan. For tests.
    func currentEstimate() -> Int { queue.sync { estimatedBytes } }

    private func directorySize() -> Int {
        let files =
            (try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]))
            ?? []
        return files.compactMap { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize }.reduce(0, +)
    }

    // MARK: - Write (fire-and-forget)

    func store<T: Encodable>(_ value: T, videoId: String, dataType: String) {
        let url = fileURL(videoId: videoId, dataType: dataType)
        guard let data = try? JSONEncoder().encode(value) else { return }
        let writtenBytes = data.count
        queue.async { [weak self] in
            guard let self else { return }
            try? data.write(to: url, options: .atomic)
            self.estimatedBytes += writtenBytes
            self.evictIfNeeded()
        }
    }

    // MARK: - Read (synchronous, called from consume() cold path on actor context)

    func load<T: Decodable>(_ type: T.Type, videoId: String, dataType: String) -> T? {
        let url = fileURL(videoId: videoId, dataType: dataType)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: - Eviction (LRU by modification date)

    func evictIfNeeded() {
        // Skip the expensive filesystem scan unless the in-memory estimate suggests
        // we might be over budget. Add 10% headroom so a single large write doesn't
        // trigger an unnecessary scan when the cache is nearly full but not yet over.
        guard estimatedBytes > Self.maxBytes - Self.maxBytes / 10 else { return }
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: keys) else { return }
        var totalSize = files.compactMap {
            (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        }.reduce(0, +)
        estimatedBytes = totalSize
        defer { estimatedBytes = totalSize }
        guard totalSize > Self.maxBytes else { return }
        let sorted = files.sorted {
            let d1 =
                (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            let d2 =
                (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            return d1 < d2  // oldest first
        }
        for file in sorted {
            guard totalSize > Self.evictionTarget else { break }
            if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                totalSize -= size
            }
            try? fm.removeItem(at: file)
        }
    }

    // MARK: - Auth eviction (BUG-013 fix)

    /// Called on sign-out so cached nextInfo (likeStatus) is gone; `queue.sync` finishes deletion before returning.
    func removeAll() {
        queue.sync {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: self.cacheDir, includingPropertiesForKeys: nil) else {
                return
            }
            for file in files {
                try? fm.removeItem(at: file)
            }
            self.estimatedBytes = 0
        }
    }

    // MARK: - Helpers

    func fileURL(videoId: String, dataType: String) -> URL {
        // Sanitise to prevent path traversal: replace '/' and '..' with '_'
        let safeId =
            videoId
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        return cacheDir.appendingPathComponent("\(safeId)-\(dataType).json")
    }
}
