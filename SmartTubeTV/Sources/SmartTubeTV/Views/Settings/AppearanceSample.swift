import SmartTubeCore
import SwiftUI

// MARK: - AppearanceSample
//
// A small drawing of a page with filters and videos beside the Interface settings: the theme, the accent
// colour and the thumbnails. It follows every change at once, also an option that only has focus.

struct AppearanceSample: View {
    /// What to show differently from the saved settings.
    var change: (inout AppSettings) -> Void = { _ in }
    @Environment(SettingsStore.self) private var store

    private static let width: CGFloat = 640
    private static let inset: CGFloat = 32

    private var settings: AppSettings {
        var settings = store.settings
        change(&settings)
        return settings
    }

    var body: some View {
        let settings = settings
        let accent = settings.accentColor
        let scheme = settings.themeName.colorScheme ?? Self.systemScheme
        VStack(alignment: .leading, spacing: 24) {
            filters(accent: accent.resolved)
            grid(CardDensity(settings), isSharp: settings.highResThumbnails, accent: accent)
            Spacer(minLength: 0)
        }
        .padding(Self.inset)
        .frame(width: Self.width, height: 480, alignment: .topLeading)
        .background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.92))
        .environment(\.colorScheme, scheme)
        .animation(.smooth, value: settings.themeName)
        .animation(.smooth, value: settings.accentColor)
        .animation(.smooth, value: settings.compactThumbnails)
        .sampleFrame()
    }

    /// The Apple TV's own choice. The environment has the app's, which the Theme setting overrides.
    private static var systemScheme: ColorScheme {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        return scene?.traitCollection.userInterfaceStyle == .light ? .light : .dark
    }

    /// The accent colour is on the chosen filter, as on the channel and search pages.
    private func filters(accent: Color) -> some View {
        HStack(spacing: 16) {
            ForEach([70, 100, 84], id: \.self) { width in
                let isChosen = width == 70
                Capsule()
                    .fill(isChosen ? AnyShapeStyle(accent) : AnyShapeStyle(.fill.secondary))
                    .frame(width: CGFloat(width), height: 40)
                    .overlay {
                        Capsule().fill(isChosen ? Color.white : Color.primary)
                            .frame(width: CGFloat(width) - 40, height: 8)
                    }
            }
        }
    }

    /// The first card has the outline of a focused one, the second is partly watched.
    private func grid(
        _ density: CardDensity, isSharp: Bool, accent: AppSettings.AccentColorChoice
    ) -> some View {
        let columns = density.columns(3)
        let spacing = density.spacing * 0.6
        let width = (Self.width - 2 * Self.inset - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return VStack(spacing: spacing) {
            ForEach(0..<(density == .compact ? 4 : 2), id: \.self) { line in
                HStack(spacing: spacing) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = line * columns + column
                        SampleCard(
                            index: index, width: width, isSharp: isSharp,
                            outline: index == 0 ? accent.color ?? .primary : nil,
                            progress: index == 1 ? accent.resolved : nil)
                    }
                }
            }
        }
    }
}

// MARK: - Pieces

struct SampleCard: View {
    static let cornerRadius: CGFloat = 6

    let index: Int
    let width: CGFloat
    var isPortrait = false
    var isSharp = true
    /// The outline of a focused card.
    var outline: Color?
    /// The bar of a partly watched video.
    var progress: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SamplePicture(index: index, isSharp: isSharp)
                .frame(width: width, height: isPortrait ? width * 16 / 9 : width * 9 / 16)
                .overlay(alignment: .bottomLeading) {
                    if let progress { progress.frame(width: width * 0.6, height: 6) }
                }
                .clipShape(.rect(cornerRadius: Self.cornerRadius))
                .overlay {
                    if let outline {
                        RoundedRectangle(cornerRadius: Self.cornerRadius + 4).strokeBorder(outline, lineWidth: 5)
                            .padding(-4)
                    }
                }
            SampleText(widths: [width * 0.85, width * 0.5], height: 5)
        }
    }
}

/// Stands for a video's title and channel.
struct SampleText: View {
    let widths: [CGFloat]
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: height * 0.8) {
            Capsule().fill(.primary).frame(width: widths[0], height: height)
            Capsule().fill(.secondary).frame(width: widths[1], height: height)
        }
    }
}

/// Stands for a thumbnail: hills under a sun, in another colour for every `index`.
struct SamplePicture: View {
    let index: Int
    /// Thumbnails in high resolution are sharper, not larger.
    var isSharp = true

    /// Steps around the colour circle so that neighbours differ.
    private var hue: Double { (Double(index) * 0.38 + 0.55).truncatingRemainder(dividingBy: 1) }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                LinearGradient(
                    colors: [
                        Color(hue: hue, saturation: 0.55, brightness: 0.85),
                        Color(hue: hue, saturation: 0.35, brightness: 0.95),
                    ], startPoint: .top, endPoint: .bottom)
                Circle().fill(.white.opacity(0.9))
                    .frame(width: min(size.width, size.height) * 0.28)
                    .position(x: size.width * 0.72, y: size.height * 0.3)
                hill(in: size, peak: 0.3, height: 0.6).fill(Color(hue: hue, saturation: 0.6, brightness: 0.5))
                hill(in: size, peak: 0.7, height: 0.4).fill(Color(hue: hue, saturation: 0.65, brightness: 0.35))
            }
            .blur(radius: isSharp ? 0 : 1.5)
        }
        .clipped()
    }

    private func hill(in size: CGSize, peak: CGFloat, height: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: size.width * (peak - 0.6), y: size.height))
            path.addLine(to: CGPoint(x: size.width * peak, y: size.height * (1 - height)))
            path.addLine(to: CGPoint(x: size.width * (peak + 0.6), y: size.height))
        }
    }
}

extension View {
    /// The edge around a sample. It is only a picture: nothing in it takes focus or is read out.
    func sampleFrame() -> some View {
        background(.fill.quaternary)
            .clipShape(.rect(cornerRadius: TVCornerRadius.row))
            .overlay { RoundedRectangle(cornerRadius: TVCornerRadius.row).strokeBorder(.fill.secondary, lineWidth: 2) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
