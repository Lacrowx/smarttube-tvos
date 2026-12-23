import AVFoundation
import AVKit
import CoreMedia
import SmartTubeCore
import SwiftUI
import UIKit
import os

private let displayLog = Logger(subsystem: appSubsystem, category: "Player")

// MARK: - AVKit / UIKit views
//
// The bare AVPlayerLayer view (Shorts) and the display-mode matching.

// MARK: - AVPlayerLayerView

/// A bare AVPlayerLayer: unlike AVPlayerViewController it leaves the SwiftUI overlays reachable.
///
/// It asks for no display mode. A short takes seconds, and the TV would go black for up to a few of
/// them before each one with another frame rate or dynamic range.
struct PlayerAVLayerView: UIViewRepresentable {
    let player: AVPlayer?
    var videoGravity: AVLayerVideoGravity = .resizeAspect

    func makeUIView(context: Context) -> _PlayerUIView {
        let view = _PlayerUIView()
        view.backgroundColor = .black
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: _PlayerUIView, context: Context) {
        uiView.playerLayer.player = player
        uiView.playerLayer.videoGravity = videoGravity
    }

    final class _PlayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

// MARK: - PlayerDisplayMatcher (tvOS)

/// Match Content for the tvOS app. AVPlayerViewController could ask tvOS for the display mode of
/// what it plays (`appliesPreferredDisplayCriteriaAutomatically`), but only for the video's own. This
/// does it for the window, following Settings → Display Mode (`AppSettings.TVDisplayMode`):
/// - Match each video: the item's own preferred criteria (VIDEO-RANGE, FRAME-RATE); none in
///   menus, so the TV returns to its default.
/// - HDR10 modes: HDR10 in menus and for HDR videos, SDR or HDR10 for SDR videos, at the
///   video's frame rate (menus keep the last one's).
///
/// One owner for all player views: SwiftUI can rebuild the player's view while a video plays.
/// When each view owned the criteria, the outgoing view cleared what the incoming one had just
/// set, and the TV switched modes and back. Here the request changes only with the item or the setting,
/// and the player counts as closed only after no player view has been left for `releaseGrace`.
///
/// Each switch leaves the TV black for seconds. So a player that is still loading its video asks for
/// nothing, and neither does an app that isn't active yet: it may be opening a video.
@MainActor
final class PlayerDisplayMatcher {
    static let shared = PlayerDisplayMatcher()

    /// Covers a view being torn down before its replacement attaches (~10 ms on an Apple TV).
    private static let releaseGrace: Duration = .milliseconds(750)

    private let appWindow: @MainActor () -> UIWindow?
    private let send: @MainActor (AVDisplayCriteria?, UIWindow) -> Void
    private var hasBeenActive = false
    private var mode: AppSettings.TVDisplayMode = .matchVideo
    private var activeViews = Set<ObjectIdentifier>()
    private weak var playerWindow: UIWindow?
    /// The item the player views show; `nil` while no video plays.
    private(set) var asset: AVAsset?
    private var request = DisplaySwitch.Request.unchanged
    /// Last request sent, so an identical one is not sent again (even the same criteria can
    /// trigger a mode switch).
    private var appliedKey: String?
    /// The video in `appliedKey`. Kept, or a later one could get its memory address and pass for it.
    private var appliedAsset: AVAsset?
    /// The last request's frame rate. The screen only tells its own as a whole number, and asking for
    /// 24 Hz after a 23.976 fps video would switch the TV once more.
    private var appliedRate: Float?
    private(set) var applyTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?

    init(
        appWindow: @escaping @MainActor () -> UIWindow? = PlayerDisplayMatcher.appWindow,
        send: @escaping @MainActor (AVDisplayCriteria?, UIWindow) -> Void = {
            $1.avDisplayManager.preferredDisplayCriteria = $0
        }
    ) {
        self.appWindow = appWindow
        self.send = send
    }

    /// Settings → Display Mode changed (or the app started).
    func setMode(_ newMode: AppSettings.TVDisplayMode) {
        guard newMode != mode else { return }
        mode = newMode
        apply()
    }

    /// The app was started, or is in the foreground again; tvOS restored its own mode while it was away.
    func sceneBecameActive() {
        hasBeenActive = true
        appliedKey = nil
        appliedRate = nil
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

    /// Whether the TV has yet to show the mode for `asset`. False without a player view, which is what
    /// asks for the mode, and while Match Content is off in the Apple TV's settings.
    func isSwitchPending(for asset: AVAsset?) -> Bool {
        guard let asset, !activeViews.isEmpty, let manager = playerWindow?.avDisplayManager,
            manager.isDisplayCriteriaMatchingEnabled
        else { return false }
        guard asset === self.asset else { return true }
        return request.isPending(tvIsSwitching: manager.isDisplayModeSwitchInProgress, now: .now)
    }

    private func apply() {
        request = .beingWorkedOut
        applyTask?.cancel()
        guard hasBeenActive, asset != nil || activeViews.isEmpty else { return }
        let asset = asset
        let mode = mode
        applyTask = Task { [weak self] in
            let info: (isHDR: Bool, frameRate: Float?)?
            if let asset { info = await Self.videoInfo(of: asset) } else { info = nil }
            guard !Task.isCancelled, let self,
                let window = self.playerWindow ?? self.appWindow()
            else { return }
            let criteria: AVDisplayCriteria?
            let key: String
            let rate = info?.frameRate ?? self.appliedRate ?? Float(window.screen.maximumFramesPerSecond)
            let wanted = mode.request(videoIsHDR: info?.isHDR)
            switch wanted {
            case .systemDefault:
                criteria = nil
                key = "default"
            case .videoOwn:
                guard let asset else { return }
                criteria = try? await asset.load(.preferredDisplayCriteria)
                key = "video \(ObjectIdentifier(asset))"
            case .sdr:
                criteria = Self.criteria(hdr: false, refreshRate: rate)
                key = "SDR @\(rate)"
            case .hdr10:
                criteria = Self.criteria(hdr: true, refreshRate: rate)
                key = "HDR10 @\(rate)"
            }
            guard !Task.isCancelled else { return }
            guard key != self.appliedKey else {
                self.request = .unchanged
                return
            }
            self.send(criteria, window)
            self.appliedKey = key
            self.appliedAsset = wanted == .videoOwn ? asset : nil
            self.appliedRate = wanted == .sdr || wanted == .hdr10 ? rate : nil
            self.request = .sent(at: .now)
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

    static func appWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }
}
