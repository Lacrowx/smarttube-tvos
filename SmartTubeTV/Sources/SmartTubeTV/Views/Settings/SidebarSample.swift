import SmartTubeCore
import SwiftUI

// MARK: - SidebarSample
//
// A small drawing of the open sidebar beside the settings that arrange it, over a dimmed page. It
// follows every change at once: the order, the entries turned off, and the pinned entries' heading.

struct SidebarSample: View {
    /// The entry the viewer is on: marked, and scrolled to.
    var currentEntry: SidebarEntry.ID?
    @Environment(SettingsStore.self) private var store

    private static let width: CGFloat = 560
    private static let height: CGFloat = 700
    private static let panelWidth: CGFloat = 330
    private static let rowInset: CGFloat = 16

    var body: some View {
        let settings = store.settings
        let shown = SidebarEntry.shown(in: settings)
        ZStack(alignment: .leading) {
            page
            panel(shown.entries, pinned: shown.pinned, mark: settings.accentColor.resolved)
        }
        .animation(.smooth, value: shown.entries)
        .animation(.smooth, value: shown.pinned)
        .frame(width: Self.width, height: Self.height)
        .sampleFrame()
    }

    /// The page behind the open sidebar, dimmed as the system dims it.
    private var page: some View {
        VStack(alignment: .leading, spacing: 24) {
            SamplePicture(index: 0).frame(height: 380)
            HStack(spacing: 16) {
                ForEach(1..<4, id: \.self) { SampleCard(index: $0, width: 170) }
            }
            .padding(.leading, 24)
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .overlay(.black.opacity(0.55))
    }

    private func panel(_ entries: [SidebarEntry], pinned: [SidebarEntry], mark: Color) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(entries) { line($0, mark: mark) }
                        if !pinned.isEmpty {
                            Text("Pinned")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, Self.rowInset)
                                .padding(.top, 14)
                            ForEach(pinned) { line($0, mark: mark) }
                        }
                        // Settings is in a section of its own, always last.
                        label(.settings).padding(.top, 10)
                    }
                    .padding(.vertical, 10)
                }
                .scrollDisabled(true)
                .onAppear { proxy.scrollTo(currentEntry, anchor: .center) }
                .onChange(of: [currentEntry] + entries.map(\.id) + pinned.map(\.id)) {
                    withAnimation { proxy.scrollTo(currentEntry, anchor: .center) }
                }
            }
            account
        }
        .padding(10)
        .frame(width: Self.panelWidth)
        .frame(maxHeight: .infinity)
        .background(.regularMaterial, in: .rect(cornerRadius: 30))
        .overlay { RoundedRectangle(cornerRadius: 30).strokeBorder(.fill.tertiary, lineWidth: 1.5) }
        .padding(14)
    }

    private func line(_ entry: SidebarEntry, mark: Color) -> some View {
        label(AppSection(entry))
            .background {
                if entry.id == currentEntry { Capsule().strokeBorder(mark, lineWidth: 4) }
            }
            .id(entry.id)
    }

    private func label(_ section: AppSection) -> some View {
        HStack(spacing: 14) {
            Image(systemName: section.icon)
                .frame(width: 28)
            Text(verbatim: section.title)  // verbatim: localized already, or a name
                .lineLimit(1)
        }
        .font(.system(size: 21))
        .padding(.horizontal, Self.rowInset)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
    }

    /// Stands for the account at the bottom.
    private var account: some View {
        HStack(spacing: 14) {
            Image(systemName: AppSymbol.personCircle)
                .font(.system(size: 26))
                .frame(width: 28)
            Capsule().fill(.secondary).frame(width: 100, height: 9)
        }
        .padding(.horizontal, Self.rowInset)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
    }
}
