import SmartTubeCore
import SwiftUI
import UIKit

/// SponsorBlock colours inside Apple's progress bar, so sponsors, intros and the like are visible
/// before they play. AVKit has no API for drawing on its bar, so the strip is added to the bar's
/// track view, behind the track: the played part and the playhead stay on top, and the strip
/// moves and fades with the bar.
@MainActor
final class TVSegmentMarkerStrip: UIView {
    /// The narrowest a segment is drawn (a highlight is a point), so every one stays visible.
    private static let minimumWidth: CGFloat = 4
    /// AVKit's progress bar view on tvOS 26 and later.
    private static let barClassName = "AVNowPlayingTransportBar"
    /// A view in the bar's track. AVKit hides the bar by fading the track's container, not the
    /// bar, so the strip goes into that container.
    private static let trackClassName = "AVNowPlayingTransportBarInterstitialView"

    var spans: [SegmentMarkerSpan] = [] {
        didSet {
            guard spans != oldValue else { return }
            isHidden = spans.isEmpty
            setNeedsLayout()
        }
    }

    private weak var bar: UIView?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Puts the strip into the progress bar in `playerView`, unless it already is. Returns false
    /// while there is no bar to put it in.
    @discardableResult
    func attach(in playerView: UIView) -> Bool {
        if let bar, bar.window != nil, superview?.isDescendant(of: bar) == true { return true }
        guard let bar = UIView.find(Self.barClassName, in: playerView),
            let track = UIView.find(Self.trackClassName, in: bar)?.superview
        else { return false }
        removeFromSuperview()
        track.insertSubview(self, at: 0)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            topAnchor.constraint(equalTo: bar.topAnchor),
            bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ])
        self.bar = bar
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sublayers = layer.sublayers ?? []
        for extra in sublayers.dropFirst(spans.count) { extra.removeFromSuperlayer() }
        let width = bounds.width
        // Plain layers would animate every change; the strip just redraws.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (index, span) in spans.enumerated() {
            let segment = index < sublayers.count ? sublayers[index] : CALayer()
            if segment.superlayer == nil { layer.addSublayer(segment) }
            let segmentWidth = max((span.end - span.start) * width, Self.minimumWidth)
            let x = min(span.start * width, width - segmentWidth)
            segment.frame = CGRect(x: x, y: 0, width: segmentWidth, height: bounds.height)
            segment.cornerRadius = bounds.height / 2
            segment.backgroundColor = UIColor(span.category.color).cgColor
        }
    }
}

extension UIView {
    /// One of AVKit's own views, by its class name.
    static func find(_ className: String, in view: UIView) -> UIView? {
        if String(describing: type(of: view)) == className { return view }
        for subview in view.subviews {
            if let match = find(className, in: subview) { return match }
        }
        return nil
    }
}
