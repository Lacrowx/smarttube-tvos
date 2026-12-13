import AVFoundation
import AVKit
import CoreMedia
import SmartTubeCore
import SwiftUI
import UIKit
import os

private let displayLog = Logger(subsystem: "com.void.smarttube.app", category: "Player")

// MARK: - Platform-specific AVKit / UIKit views
//
// Extracted from PlayerView.swift to keep that file under 1 000 lines.

// MARK: - FullScreenPlayerLayerView (iOS)

// MARK: - AVPlayerLayerView

/// Lightweight UIViewRepresentable wrapping an `AVPlayerLayer` directly.
/// Unlike `VideoPlayer` / `AVPlayerViewController`, it does not interfere
/// with the UIKit accessibility tree so SwiftUI overlays remain reachable.
/// On tvOS, `AVPlayerViewController` would provide system transport controls
/// but `AVPlayerLayer` is used here for layout consistency with iOS.
/// Named `PlayerAVLayerView` to avoid a module-level name clash with
/// `ShortsPlayerView`, which uses this type via `videoGravity: .resizeAspectFill`.
struct PlayerAVLayerView: UIViewRepresentable {
    let player: AVPlayer?
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var onLayerReady: ((AVPlayerLayer) -> Void)? = nil

    func makeUIView(context: Context) -> _PlayerUIView {
        let view = _PlayerUIView()
        view.backgroundColor = .black
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        view.onLayerReady = onLayerReady
        return view
    }

    func updateUIView(_ uiView: _PlayerUIView, context: Context) {
        uiView.playerLayer.player = player
        uiView.playerLayer.videoGravity = videoGravity
        uiView.matchDisplay(to: player)
    }

    /// SwiftUI is done with this view (the player closed, or it rebuilt the view).
    static func dismantleUIView(_ uiView: _PlayerUIView, coordinator: ()) {
        PlayerDisplayMatcher.shared.release(ObjectIdentifier(uiView))
    }

    final class _PlayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var onLayerReady: ((AVPlayerLayer) -> Void)?
        private var didFireCallback = false

        // Match Content: reports what this view shows to `PlayerDisplayMatcher`, which
        // owns the window's display criteria.
        private weak var observedPlayer: AVPlayer?
        private var currentItemObservation: NSKeyValueObservation?

        func matchDisplay(to player: AVPlayer?) {
            guard player !== observedPlayer else { return }
            observedPlayer = player
            currentItemObservation = player?.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.reportShownItem() }
            }
        }

        private func reportShownItem() {
            // Off screen: report again from didMoveToWindow.
            guard let window else { return }
            PlayerDisplayMatcher.shared.show(
                observedPlayer?.currentItem?.asset, in: window, from: ObjectIdentifier(self))
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { reportShownItem() }
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            guard newWindow != nil, !didFireCallback else { return }
            didFireCallback = true
            // Defer to next run-loop tick so the layer has a non-zero frame.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onLayerReady?(self.playerLayer)
            }
        }
    }
}

// MARK: - PlayerDisplayMatcher (tvOS)

/// Match Content for the tvOS app. AVPlayerViewController asks tvOS for the display mode of
/// what it plays (`appliesPreferredDisplayCriteriaAutomatically`); the bare AVPlayerLayer used
/// here does not, so this does it for the window, following Settings → Display Mode
/// (`AppSettings.TVDisplayMode`):
/// - Match each video: the item's own preferred criteria (VIDEO-RANGE, FRAME-RATE); none in
///   menus, so the TV returns to its default.
/// - HDR10 modes: HDR10 in menus and for HDR videos, SDR or HDR10 for SDR videos, at the
///   video's frame rate (the screen's current rate in menus).
///
/// One owner for all player views: SwiftUI rebuilds the player's layer view whenever the
/// player's focusability changes (opening the More menu or another overlay). When each view
/// owned the criteria, the outgoing view cleared what the incoming one had just set, and the
/// TV switched modes and back. Here the request changes only with the item or the setting,
/// and the player counts as closed only after no player view has been left for `releaseGrace`.
@MainActor
final class PlayerDisplayMatcher {
    static let shared = PlayerDisplayMatcher()

    /// Covers a view being torn down before its replacement attaches (~10 ms on an Apple TV).
    private static let releaseGrace: Duration = .milliseconds(750)

    private var mode: AppSettings.TVDisplayMode = .matchVideo
    private var activeViews = Set<ObjectIdentifier>()
    private weak var playerWindow: UIWindow?
    /// The item the player views show; `nil` while no video plays.
    private var asset: AVAsset?
    /// Last request sent, so an identical one is not sent again (even the same criteria can
    /// trigger a mode switch).
    private var appliedKey: String?
    private var applyTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?

    /// Settings → Display Mode changed (or the app started).
    func setMode(_ newMode: AppSettings.TVDisplayMode) {
        guard newMode != mode else { return }
        mode = newMode
        apply()
    }

    /// The app is in the foreground again; tvOS restored its own mode while it was away.
    func sceneBecameActive() {
        appliedKey = nil
        apply()
    }

    /// A player view in `window` shows `asset` (`nil`: no item).
    func show(_ asset: AVAsset?, in window: UIWindow, from view: ObjectIdentifier) {
        activeViews.insert(view)
        releaseTask?.cancel()
        releaseTask = nil
        playerWindow = window
        guard asset !== self.asset else { return }
        self.asset = asset
        apply()
    }

    /// A player view was dismantled. Once none is left, the player is closed.
    func release(_ view: ObjectIdentifier) {
        activeViews.remove(view)
        guard activeViews.isEmpty else { return }
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: Self.releaseGrace)
            guard !Task.isCancelled, let self, self.activeViews.isEmpty else { return }
            self.asset = nil
            self.apply()
        }
    }

    private func apply() {
        let asset = asset
        let mode = mode
        applyTask?.cancel()
        applyTask = Task { [weak self] in
            let info: (isHDR: Bool, frameRate: Float?)?
            if let asset { info = await Self.videoInfo(of: asset) } else { info = nil }
            guard !Task.isCancelled, let self,
                let window = self.playerWindow ?? Self.appWindow()
            else { return }
            let criteria: AVDisplayCriteria?
            let key: String
            switch mode.request(videoIsHDR: info?.isHDR) {
            case .systemDefault:
                criteria = nil
                key = "default"
            case .videoOwn:
                guard let asset else { return }
                criteria = try? await asset.load(.preferredDisplayCriteria)
                key = "video \(ObjectIdentifier(asset))"
            case .sdr:
                let rate = info?.frameRate ?? Float(window.screen.maximumFramesPerSecond)
                criteria = Self.criteria(hdr: false, refreshRate: rate)
                key = "SDR @\(rate)"
            case .hdr10:
                let rate = info?.frameRate ?? Float(window.screen.maximumFramesPerSecond)
                criteria = Self.criteria(hdr: true, refreshRate: rate)
                key = "HDR10 @\(rate)"
            }
            guard !Task.isCancelled, key != self.appliedKey else { return }
            window.avDisplayManager.preferredDisplayCriteria = criteria
            self.appliedKey = key
            displayLog.notice("[display] mode=\(mode.rawValue) request=\(key)")
        }
    }

    /// Dynamic range and frame rate from the item's HLS variants (VIDEO-RANGE, FRAME-RATE).
    /// HDR if any variant is PQ or HLG.
    private static func videoInfo(of asset: AVAsset) async -> (isHDR: Bool, frameRate: Float?) {
        guard let urlAsset = asset as? AVURLAsset,
            let variants = try? await urlAsset.load(.variants)
        else { return (false, nil) }
        let video = variants.compactMap(\.videoAttributes)
        let isHDR = video.contains { $0.videoRange == .pq || $0.videoRange == .hlg }
        return (isHDR, video.compactMap(\.nominalFrameRate).max().map(Float.init))
    }

    /// HDR10 (PQ, BT.2020) or SDR (BT.709) display criteria at `refreshRate`.
    private static func criteria(hdr: Bool, refreshRate: Float) -> AVDisplayCriteria? {
        let extensions: [CFString: CFString] =
            hdr
            ? [
                kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
                kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
            ]
            : [
                kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
            ]
        var description: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, codecType: kCMVideoCodecType_HEVC, width: 3840, height: 2160,
            extensions: extensions as CFDictionary, formatDescriptionOut: &description)
        guard status == noErr, let description else { return nil }
        return AVDisplayCriteria(refreshRate: refreshRate, formatDescription: description)
    }

    private static func appWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }
}

// MARK: - PiPDelegate

/// AVPictureInPictureControllerDelegate that notifies a SwiftUI closure when
/// PiP starts or stops, and implements the restore callback required for a
/// smooth transition back to full-screen without rebuffering.
final class PiPDelegate: NSObject, AVPictureInPictureControllerDelegate {
    private let onActiveChange: (Bool) -> Void
    private let onDidStart: (() -> Void)?

    init(onActiveChange: @escaping (Bool) -> Void, onDidStart: (() -> Void)? = nil) {
        self.onActiveChange = onActiveChange
        self.onDidStart = onDidStart
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        onDidStart?()
        onActiveChange(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onActiveChange(false)
    }

    /// Called when the user taps the PiP window to return to the app.
    /// Must call completionHandler(true) once the UI is ready to show the video
    /// again — without this iOS cannot complete the restore animation and the
    /// player rebuffers/stutters.
    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // The AVPlayerLayer is always present and visible in PlayerView, so the
        // UI is immediately ready. Calling completionHandler(true) right away
        // lets AVKit animate the video seamlessly back into the layer.
        completionHandler(true)
    }
}

// MARK: - HoldSpeedBadge

// MARK: - SwipeGestureOverlay (horizontal)

// MARK: - PlayerNSLayerView (macOS)
