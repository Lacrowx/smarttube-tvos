import AVKit
import SmartTubeCore
import UIKit
import os

private let chapterLog = AppLogger(category: "NativePlayer")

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

// MARK: - Remote shortcuts

/// A remote button the app handles in Apple's player while the transport bar is hidden: Up jumps
/// to the next chapter (Settings › Up Button Skips to Next Chapter), Select skips a segment. It
/// only takes presses that start while the bar is hidden, so the button keeps working in AVKit's
/// own controls and panels.
@MainActor
final class TVNativePressShortcut: NSObject, UIGestureRecognizerDelegate {
    var isEnabled: Bool {
        get { recognizer.isEnabled }
        set { recognizer.isEnabled = newValue }
    }
    /// Kept up to date from AVPlayerViewController's delegate.
    var transportBarVisible = false
    /// Replaces the rule that the press is this shortcut's while the transport bar is hidden.
    var receivesPress: (() -> Bool)?

    private let recognizer = UITapGestureRecognizer()
    private let action: () -> Void

    init(_ press: UIPress.PressType, on view: UIView, action: @escaping () -> Void) {
        self.action = action
        super.init()
        recognizer.addTarget(self, action: #selector(pressed))
        recognizer.allowedPressTypes = [NSNumber(value: press.rawValue)]
        recognizer.isEnabled = false
        recognizer.delegate = self
        view.addGestureRecognizer(recognizer)
    }

    @objc private func pressed() {
        action()
    }

    /// Decided when the press starts: AVKit shows the transport bar during the press itself.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        receivesPress?() ?? !transportBarVisible
    }

    /// AVKit's own handling of the press (it shows the transport bar) waits until the tap fails.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
