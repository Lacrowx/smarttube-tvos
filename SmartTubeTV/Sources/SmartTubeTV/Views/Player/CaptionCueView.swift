import MediaAccessibility
import SwiftUI

// MARK: - CaptionCueView

/// The app's own captions (for videos without subtitle renditions for AVKit), drawn in the
/// caption style chosen in Settings › Accessibility › Subtitles and Captioning, like AVKit's.
public struct CaptionCueView: View {
    public let text: String

    /// The text size at the style's standard size.
    private static let fontSize: CGFloat = 36

    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        let style = SystemCaptionStyle.current
        Text(text)
            .font(.system(size: Self.fontSize * style.relativeSize, weight: .semibold))
            .foregroundStyle(style.foreground)
            .shadow(color: style.dropsShadow ? .black.opacity(0.6) : .clear, radius: 2, x: 0, y: 1)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(style.background, in: .rect(cornerRadius: style.windowCornerRadius))
            .background(style.window, in: .rect(cornerRadius: style.windowCornerRadius))
            .padding(.horizontal, 80)
            .accessibilityIdentifier("player.captionCue")
    }
}

// MARK: - SystemCaptionStyle

/// The viewer's caption style, as MediaAccessibility reports it (the system's default style
/// when they haven't chosen one).
struct SystemCaptionStyle {
    let foreground: Color
    /// Behind the text.
    let background: Color
    /// Behind the whole caption.
    let window: Color
    let windowCornerRadius: CGFloat
    /// The text size relative to the standard size (1).
    let relativeSize: CGFloat
    let dropsShadow: Bool

    static var current: SystemCaptionStyle {
        let domain = MACaptionAppearanceDomain.user
        func color(_ copy: Unmanaged<CGColor>, opacity: CGFloat) -> Color {
            Color(cgColor: copy.takeRetainedValue()).opacity(opacity)
        }
        let edge = MACaptionAppearanceGetTextEdgeStyle(domain, nil)
        return SystemCaptionStyle(
            foreground: color(
                MACaptionAppearanceCopyForegroundColor(domain, nil),
                opacity: MACaptionAppearanceGetForegroundOpacity(domain, nil)),
            background: color(
                MACaptionAppearanceCopyBackgroundColor(domain, nil),
                opacity: MACaptionAppearanceGetBackgroundOpacity(domain, nil)),
            window: color(
                MACaptionAppearanceCopyWindowColor(domain, nil),
                opacity: MACaptionAppearanceGetWindowOpacity(domain, nil)),
            windowCornerRadius: MACaptionAppearanceGetWindowRoundedCornerRadius(domain, nil),
            relativeSize: MACaptionAppearanceGetRelativeCharacterSize(domain, nil),
            dropsShadow: edge == .dropShadow || edge == .raised)
    }
}
