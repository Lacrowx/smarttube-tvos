import SmartTubeCore
import SwiftUI

// MARK: - HomeLayoutSample
//
// A small drawing of Home beside the settings that arrange it. It follows every change at once, also an
// option that only has focus (`change`). Drawn at Home's own sizes, scaled down, without real videos.

struct HomeLayoutSample: View {
    /// The row the viewer is on: marked, and scrolled to.
    var currentRow: HomeRowSource.ID?
    /// What to show differently from the saved settings.
    var change: (inout AppSettings) -> Void = { _ in }
    @Environment(SettingsStore.self) private var store

    private static let width: CGFloat = 560
    private static let height: CGFloat = 700
    private static let scale = width / 1920
    private static let inset = TVHomeRowView.horizontalInset * scale
    /// The room for cards on a line, at Home's own size.
    private static let lineWidth = 1920 - 2 * TVHomeRowView.horizontalInset

    private var settings: AppSettings {
        var settings = store.settings
        change(&settings)
        return settings
    }

    var body: some View {
        let settings = settings
        let rows = settings.tvHomeLayout.rows.filter {
            $0.isOn && !(settings.hideShorts && $0.source == .builtIn(.shorts))
        }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if settings.tvShowFeatured { featured }
                    ForEach(rows) { row in
                        line(row, isLast: row.id == rows.last?.id, settings)
                            .modifier(
                                CurrentRowMark(isOn: row.id == currentRow, color: settings.accentColor.resolved))
                    }
                }
                .padding(.top, settings.tvShowFeatured ? 0 : 24)
                .padding(.bottom, 24)
            }
            .scrollDisabled(true)
            .onAppear { proxy.scrollTo(currentRow) }
            .onChange(of: [currentRow] + rows.map(\.id)) { withAnimation { proxy.scrollTo(currentRow) } }
        }
        .animation(.smooth, value: rows)
        .animation(.smooth, value: settings.tvShowFeatured)
        .animation(.smooth, value: settings.tvHomeCardSize)
        .animation(.smooth, value: settings.tvHomeSeeAll)
        .animation(.smooth, value: settings.tvHomeGridColumns)
        .frame(width: Self.width, height: Self.height)
        .sampleFrame()
    }

    private var featured: some View {
        SamplePicture(index: 0)
            .frame(height: 130)
            .overlay(alignment: .bottomLeading) {
                SampleText(widths: [190, 120], height: 10).padding(Self.inset)
            }
    }

    // MARK: - Rows

    private func line(_ row: HomeLayout.Row, isLast: Bool, _ settings: AppSettings) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            row.source.title
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
            if isLast, row.source == .builtIn(.recommended) {
                grid(
                    columns: CardDensity(settings).columns(settings.tvHomeGridColumns),
                    spacing: CardDensity(settings).spacing)
            } else {
                strip(row.source, settings)
            }
        }
        .padding(.horizontal, Self.inset)
        .frame(width: Self.width, alignment: .leading)
        .id(row.id)
    }

    private func strip(_ source: HomeRowSource, _ settings: AppSettings) -> some View {
        let isShorts = source == .builtIn(.shorts)
        let density = CardDensity(settings)
        let cardSize = settings.tvHomeCardSize
        let width = (isShorts ? cardSize.shortsWidth : cardSize.videoWidth) * density.scale
        let fitting = Int((Self.lineWidth + density.spacing) / (width + density.spacing))
        let seeAll = settings.tvHomeSeeAll
        return HStack(alignment: .top, spacing: density.spacing * Self.scale) {
            if seeAll == .start { seeAllCard(isPortrait: isShorts, width: width) }
            // At the end, See All is in view only when the cards before it fit.
            ForEach(0..<(seeAll == .end ? fitting - 1 : fitting + 1), id: \.self) { index in
                SampleCard(index: index + source.id.count, width: width * Self.scale, isPortrait: isShorts)
            }
            if seeAll == .end { seeAllCard(isPortrait: isShorts, width: width) }
        }
        .fixedSize()
    }

    private func seeAllCard(isPortrait: Bool, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: SampleCard.cornerRadius)
            .fill(.fill.secondary)
            .aspectRatio(isPortrait ? 9 / 16 : 16 / 9, contentMode: .fit)
            .overlay { Image(systemName: AppSymbol.seeAll).font(.system(size: 22)) }
            .frame(width: width * Self.scale)
    }

    private func grid(columns: Int, spacing: CGFloat) -> some View {
        let gaps = spacing * CGFloat(columns - 1)
        let width = (Self.lineWidth - gaps) / CGFloat(columns) * Self.scale
        return VStack(spacing: spacing * Self.scale) {
            ForEach(0..<4, id: \.self) { line in
                HStack(spacing: spacing * Self.scale) {
                    ForEach(0..<columns, id: \.self) {
                        SampleCard(index: line * columns + $0, width: width)
                    }
                }
            }
        }
    }
}

private struct CurrentRowMark: ViewModifier {
    let isOn: Bool
    let color: Color

    func body(content: Content) -> some View {
        content.background {
            if isOn {
                RoundedRectangle(cornerRadius: TVCornerRadius.thumbnail)
                    .strokeBorder(color, lineWidth: 4)
                    .padding(.horizontal, 8)
                    .padding(.vertical, -7)
            }
        }
    }
}
