import SmartTubeCore
import SwiftUI

// MARK: - TopShelfSample
//
// A small drawing of the Apple TV's Home Screen beside the settings of the Top Shelf. It follows every
// change at once, also an option that only has focus (`change`). Its cards are smaller than the real
// ones, so that the videos that take turns in the mixed row all fit.

struct TopShelfSample: View {
    /// The row or the mixed row's video that the viewer is on: marked, and in view.
    var current: Part?
    /// What to show differently from the saved settings.
    var change: (inout TopShelfLayout) -> Void = { _ in }
    @Environment(SettingsStore.self) private var store

    enum Part: Hashable {
        case row(HomeRowSource.ID)
        case spot(Int)
    }

    private static let width: CGFloat = 640
    private static let inset: CGFloat = 28
    private static let spacing: CGFloat = 18
    private static let cardWidth: CGFloat = 176
    private static let rowWidth = 2 * cardWidth + spacing

    private var layout: TopShelfLayout {
        var layout = store.settings.tvTopShelf
        change(&layout)
        return layout
    }

    var body: some View {
        let layout = layout
        VStack(spacing: 0) {
            shelf(layout)
                .frame(maxHeight: .infinity)
            apps
        }
        .animation(.smooth, value: layout)
        .frame(width: Self.width, height: 420)
        .sampleFrame()
    }

    // MARK: - Shelf

    @ViewBuilder private func shelf(_ layout: TopShelfLayout) -> some View {
        let rows = layout.sources(in: store.settings.tvHomeLayout)
        if rows.isEmpty {
            Text(verbatim: "SmartTube")  // verbatim: a name
                .font(.system(size: 52, weight: .semibold))
        } else {
            HStack(alignment: .top, spacing: Self.spacing) {
                if layout.isMixed { mixedRow(layout) } else { ForEach(rows) { row($0) } }
            }
            .padding(.horizontal, Self.inset)
            .fixedSize()
            .offset(x: -scrolled(rows))
            .frame(width: Self.width, alignment: .leading)
            .animation(.smooth, value: current)
        }
    }

    /// How far the shelf moves for all of the current row to be in view. The mixed row's videos always are.
    private func scrolled(_ rows: [HomeRowSource]) -> CGFloat {
        guard let index = rows.firstIndex(where: { current == .row($0.id) }) else { return 0 }
        let end = CGFloat(index + 1) * (Self.rowWidth + Self.spacing) - Self.spacing
        return max(0, end + 2 * Self.inset - Self.width)
    }

    private func row(_ source: HomeRowSource) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            name(source)
            HStack(spacing: Self.spacing) {
                ForEach(0..<2, id: \.self) { card(source, index: $0) }
            }
        }
        .frame(width: Self.rowWidth, alignment: .leading)
        .marked(current == .row(source.id), color: mark)
    }

    /// The real row has no names; here they tell where a video comes from.
    private func mixedRow(_ layout: TopShelfLayout) -> some View {
        let spots = layout.spots(in: store.settings.tvHomeLayout)
        return ForEach(0..<2 * spots.count, id: \.self) { index in
            let source = spots[index % spots.count]
            VStack(alignment: .leading, spacing: 10) {
                card(source, index: index / spots.count)
                name(source)
            }
            .frame(width: Self.cardWidth, alignment: .leading)
            .marked(current == .spot(index), color: mark)
        }
    }

    private var mark: Color { store.settings.accentColor.resolved }

    private func name(_ source: HomeRowSource) -> some View {
        store.settings.tvHomeLayout.title(of: source)
            .font(.system(size: 18, weight: .semibold))
            .lineLimit(2)
    }

    /// Every row has pictures of its own, so that a change of rows shows.
    private func card(_ source: HomeRowSource, index: Int) -> some View {
        let position = TopShelfLayout.choices(in: store.settings.tvHomeLayout).firstIndex(of: source) ?? 0
        return SamplePicture(index: position * 2 + index)
            .frame(width: Self.cardWidth, height: Self.cardWidth * 9 / 16)
            .overlay(alignment: .bottom) {
                if source == .builtIn(.continueWatching) {
                    ProgressView(value: 0.6).tint(.white).padding(10)
                }
            }
            .clipShape(.rect(cornerRadius: SampleCard.cornerRadius))
    }

    // MARK: - Apps

    /// The top row of apps, with SmartTube selected.
    private var apps: some View {
        HStack(spacing: Self.spacing) {
            ForEach(0..<5, id: \.self) { index in
                RoundedRectangle(cornerRadius: 12)
                    .fill(index == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.fill.secondary))
                    .aspectRatio(5 / 3, contentMode: .fit)
                    .scaleEffect(index == 0 ? 1.1 : 1)
            }
        }
        .padding(18)
        .background(.fill.tertiary, in: .rect(cornerRadius: 26))
        .padding(16)
    }
}

extension View {
    fileprivate func marked(_ isOn: Bool, color: Color) -> some View {
        background {
            if isOn {
                RoundedRectangle(cornerRadius: TVCornerRadius.thumbnail)
                    .strokeBorder(color, lineWidth: 4)
                    .padding(-9)
            }
        }
    }
}
