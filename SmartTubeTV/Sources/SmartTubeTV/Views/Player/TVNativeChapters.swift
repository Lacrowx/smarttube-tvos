import AVKit
import SmartTubeCore
import UIKit
import os

private let chapterLog = AppLogger(category: "NativePlayer")

// MARK: - Chapter markers

/// The video's chapters as AVKit navigation markers: marks on the scrubber and the Chapters tab,
/// with the image YouTube has for each.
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
            let items = [title] + (chapter.thumbnailURL.map { [artwork($0)] } ?? [])
            return AVTimedMetadataGroup(items: items, timeRange: range)
        }
        item.navigationMarkerGroups =
            markers.isEmpty ? [] : [AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: markers)]
        chapterLog.notice("[native] chapters=\(markers.count)")
    }

    /// Downloaded only once AVKit shows the chapter: long videos have dozens.
    private static func artwork(_ url: URL) -> AVMetadataItem {
        let properties = AVMutableMetadataItem()
        properties.identifier = .commonIdentifierArtwork
        properties.dataType = kCMMetadataBaseDataType_JPEG as String
        properties.extendedLanguageTag = "und"
        return AVMetadataItem(propertiesOf: properties) { request in
            // Not Sendable, but handed over once and only answered from the task.
            nonisolated(unsafe) let request = request
            Task {
                if let data = await ThumbnailLoader.shared.imageData(url) {
                    request.respond(value: data as NSData)
                } else {
                    request.respond(error: URLError(.resourceUnavailable))
                }
            }
        }
    }
}

// MARK: - Remote shortcuts

/// A remote button the app handles in Apple's player while the transport bar is hidden: Up jumps
/// to the next chapter (Settings › Up Button Skips to Next Chapter), Select skips a segment. It
/// only takes presses that start while the bar is hidden, so the button keeps working in AVKit's
/// own controls and panels. A swipe on the touch surface can be one too, for a remote used by
/// touch rather than by clicks.
@MainActor
final class TVNativePressShortcut: NSObject, UIGestureRecognizerDelegate {
    var isEnabled: Bool {
        get { recognizer.isEnabled }
        set { recognizer.isEnabled = newValue }
    }
    /// Kept up to date from AVPlayerViewController's delegate.
    var transportBarVisible = false
    /// Replaces the rule that the press (or swipe) is this shortcut's while the transport bar is
    /// hidden.
    var receivesPress: (() -> Bool)?

    private let recognizer: UIGestureRecognizer
    private let action: () -> Void

    convenience init(_ press: UIPress.PressType, on view: UIView, action: @escaping () -> Void) {
        let tap = UITapGestureRecognizer()
        tap.allowedPressTypes = [NSNumber(value: press.rawValue)]
        self.init(recognizer: tap, on: view, action: action)
    }

    convenience init(swipe direction: UISwipeGestureRecognizer.Direction, on view: UIView, action: @escaping () -> Void)
    {
        let swipe = UISwipeGestureRecognizer()
        swipe.direction = direction
        self.init(recognizer: swipe, on: view, action: action)
    }

    private init(recognizer: UIGestureRecognizer, on view: UIView, action: @escaping () -> Void) {
        self.recognizer = recognizer
        self.action = action
        super.init()
        recognizer.addTarget(self, action: #selector(pressed))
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        receivesPress?() ?? !transportBarVisible
    }

    /// AVKit's own handling of the press (it shows the transport bar) waits until the tap fails.
    /// Other shortcuts don't: a thumb resting on the remote keeps a swipe undecided, and a click
    /// that waited for it did nothing.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        !(otherGestureRecognizer.delegate is TVNativePressShortcut)
    }
}
