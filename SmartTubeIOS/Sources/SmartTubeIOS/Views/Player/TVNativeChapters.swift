#if os(tvOS)
import AVKit
import SmartTubeIOSCore
import UIKit
import os

private let chapterLog = CrashlyticsLogger(category: "NativePlayer")

// MARK: - Chapter markers

/// The video's chapters as AVKit navigation markers: marks on the scrubber and the Chapters tab.
@MainActor
enum TVNativeChapterMarkers {
    static func apply(_ chapters: [Chapter], to item: AVPlayerItem?) {
        guard let item else { return }
        let duration = item.duration.isNumeric ? item.duration.seconds : nil
        let sorted = chapters.sorted { $0.startTime < $1.startTime }
        let markers: [AVTimedMetadataGroup] = sorted.enumerated().map { index, chapter in
            let end = index + 1 < sorted.count ? sorted[index + 1].startTime : (duration ?? chapter.startTime + 1)
            let title = AVMutableMetadataItem()
            title.identifier = .commonIdentifierTitle
            title.value = chapter.title as NSString
            title.extendedLanguageTag = "und"
            let range = CMTimeRange(
                start: CMTime(seconds: chapter.startTime, preferredTimescale: 600),
                end: CMTime(seconds: max(end, chapter.startTime + 1), preferredTimescale: 600))
            return AVTimedMetadataGroup(items: [title], timeRange: range)
        }
        item.navigationMarkerGroups =
            markers.isEmpty ? [] : [AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: markers)]
        chapterLog.notice("[native] chapters=\(markers.count)")
    }
}

// MARK: - Up → next chapter

/// Settings › Up Button Skips to Next Chapter: Up on the remote jumps to the next chapter in
/// Apple's player. It only takes presses that start while the transport bar is hidden, so Up
/// keeps moving focus in AVKit's own controls and panels.
@MainActor
final class TVNativeChapterShortcut: NSObject, @preconcurrency UIGestureRecognizerDelegate {
    var isEnabled: Bool {
        get { upPress.isEnabled }
        set { upPress.isEnabled = newValue }
    }
    /// Kept up to date from AVPlayerViewController's delegate.
    var transportBarVisible = false

    private let upPress = UITapGestureRecognizer()
    private let skip: () -> Void

    init(on view: UIView, skip: @escaping () -> Void) {
        self.skip = skip
        super.init()
        upPress.addTarget(self, action: #selector(upPressed))
        upPress.allowedPressTypes = [NSNumber(value: UIPress.PressType.upArrow.rawValue)]
        upPress.isEnabled = false
        upPress.delegate = self
        view.addGestureRecognizer(upPress)
    }

    @objc private func upPressed() {
        chapterLog.notice("[native] Up → next chapter")
        skip()
    }

    /// Decided when the press starts: AVKit shows the transport bar during the press itself.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        !transportBarVisible
    }

    /// AVKit's own Up handling (it shows the transport bar) waits until the chapter tap fails.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
#endif
