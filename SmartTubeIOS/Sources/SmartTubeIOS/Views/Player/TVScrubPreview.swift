#if os(tvOS)
import AVFoundation
import SmartTubeIOSCore
import UIKit

/// The picture for the exact spot in Apple's preview box while scrubbing. The box itself only
/// changes every 4-7 seconds of video (`ScrubPreviews`), so a small copy of the video is seeked
/// on top of it; Apple's picture stays visible until the copy has one.
@MainActor
final class TVScrubPreview: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    /// AVKit's progress bar and the player view in its preview box on tvOS 26 and later.
    private static let barClassName = "AVNowPlayingTransportBar"
    private static let pictureClassName = "AVPlayerLayerThumbnailView"
    /// The bar's property with the time under the cursor.
    private static let timeKey = "currentTimeInterval"
    /// Beyond this, Apple's picture is closer to the cursor than the one on screen here.
    private static let maximumLag: TimeInterval = 5

    private let preview = AVPlayer()
    private weak var mainPlayer: AVPlayer?
    private weak var bar: UIView?
    private weak var source: AVPlayerItem?
    private var updates: CADisplayLink?
    private var target: TimeInterval = -1
    private var isSeeking = false

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        preview.isMuted = true
        preview.allowsExternalPlayback = false
        preview.preventsDisplaySleepDuringVideoPlayback = false
        (layer as? AVPlayerLayer)?.player = preview
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Puts the view into the preview box in `playerView`, unless it already is.
    func attach(in playerView: UIView, player: AVPlayer?) {
        mainPlayer = player
        if let bar, bar.window != nil, isDescendant(of: bar) { return }
        guard let bar = TVSegmentMarkerStrip.find(Self.barClassName, in: playerView),
            bar.responds(to: NSSelectorFromString(Self.timeKey)),
            let picture = TVSegmentMarkerStrip.find(Self.pictureClassName, in: bar), let box = picture.superview
        else { return }
        removeFromSuperview()
        self.bar = bar
        frame = box.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clipsToBounds = true
        layer.cornerRadius = picture.layer.cornerRadius
        layer.cornerCurve = picture.layer.cornerCurve
        box.addSubview(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updates?.invalidate()
        updates = nil
        guard window != nil else { return }
        // The bar has no notification for scrubbing, so look.
        updates = CADisplayLink(target: self, selector: #selector(update))
        updates?.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        updates?.add(to: .main, forMode: .common)
    }

    @objc private func update() {
        guard let bar, isOnScreen, let time = bar.value(forKey: Self.timeKey) as? Double else { return }
        if source !== mainPlayer?.currentItem {
            source = mainPlayer?.currentItem
            target = -1
            preview.replaceCurrentItem(with: source?.scrubPreviewAsset.map(AVPlayerItem.init(asset:)))
        }
        guard preview.currentItem?.status == .readyToPlay else { return }
        isHidden = abs(preview.currentTime().seconds - time) > Self.maximumLag
        guard !isSeeking, abs(time - target) > 0.01 else { return }
        target = time
        isSeeking = true
        preview.seek(
            to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
        ) { [weak self] _ in
            Task { @MainActor in self?.isSeeking = false }
        }
    }

    /// Whether the preview box is showing. AVKit shrinks or fades it away.
    private var isOnScreen: Bool {
        guard bounds.width > 0, bounds.height > 0 else { return false }
        var view = superview
        while let current = view, current !== bar {
            if current.isHidden || current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }
}

extension AVPlayerItem {
    /// The small variant `ScrubPreviews` picked for this stream, when it has one.
    fileprivate var scrubPreviewAsset: AVURLAsset? {
        guard let asset = asset as? AVURLAsset, let loader = asset.resourceLoader.delegate as? YTHLSProxyLoader,
            let url = loader.lastMultivariantManifest.flatMap(ScrubPreviews.variant(inMultivariant:))
        else { return nil }
        let preview = AVURLAsset(url: url)
        preview.resourceLoader.setDelegate(loader, queue: .global(qos: .userInitiated))
        return preview
    }
}
#endif
