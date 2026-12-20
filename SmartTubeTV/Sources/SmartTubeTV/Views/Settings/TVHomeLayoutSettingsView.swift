import SmartTubeCore
import SwiftUI

// MARK: - TVHomeLayoutSettingsView
//
// Settings › Home Layout: how tvOS Home looks, and its rows in the viewer's order. Select picks
// a row up: it follows Up and Down until Select or Back puts it down, as tvOS has no drag and drop.
// A long press turns a row off or on.

struct TVHomeLayoutSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.settingsCategory) private var category
    /// The row that follows Up and Down.
    @State private var movingRow: HomeRowSource?
    @FocusState private var focusedRow: HomeRowSource.ID?

    var body: some View {
        SettingsPageLayout(category: category) {
            Text("Home Layout")
        } content: {
            Form {
                lookSection.disabled(movingRow != nil).opacity(movingRow == nil ? 1 : HomeLayoutRowLabel.waitingOpacity)
                rowsSection
                addSection.disabled(movingRow != nil).opacity(movingRow == nil ? 1 : HomeLayoutRowLabel.waitingOpacity)
            }
            .unclippedFocusedRows()
            // Not on the row: its cell has focus, so the row never gets the remote's commands.
            .onMoveCommand(perform: movingRow.map { row in { move(row, $0) } })
            .onExitCommand(perform: movingRow == nil ? nil : { movingRow = nil })
            .onLongPressGesture(perform: switchFocusedRow)
            // An arrow pressed right after Select moves focus before the other rows are disabled.
            .onChange(of: focusedRow) { _, focused in
                if let movingRow, focused != nil, focused != movingRow.id { focusedRow = movingRow.id }
            }
        }
    }

    // MARK: - Look

    private var lookSection: some View {
        @Bindable var store = store
        return Section {
            Toggle("Featured Videos", isOn: $store.settings.tvShowFeatured)
                .accessibilityIdentifier(AccessibilityID.settingsShowFeatured)
            SettingsPicker(
                "Card Size", selection: $store.settings.tvHomeCardSize, options: HomeCardSize.allCases
            ) { Text($0.title) }
            .accessibilityIdentifier(AccessibilityID.settingsHomeCardSize)
            SettingsPicker(
                "See All Card", selection: $store.settings.tvHomeSeeAll, options: HomeSeeAllPosition.allCases
            ) { Text($0.title) }
            .accessibilityIdentifier(AccessibilityID.settingsHomeSeeAllPosition)
            SettingsPicker(
                "Videos per Line", selection: $store.settings.tvHomeGridColumns,
                options: AppSettings.homeGridColumnOptions
            ) { Text($0, format: .number) }
            .accessibilityIdentifier(AccessibilityID.settingsHomeGridColumns)
        } footer: {
            Text("Videos per Line is for Recommended for You, which is an endless grid while it is the last row.")
        }
    }

    // MARK: - Rows

    /// Hide Shorts takes the Shorts row off Home, so it isn't here either.
    private var shownRows: [HomeLayout.Row] {
        store.settings.tvHomeLayout.rows.filter {
            !(store.settings.hideShorts && $0.source == .builtIn(.shorts))
        }
    }

    private var rowsSection: some View {
        Section {
            ForEach(shownRows) { row in
                rowButton(row)
            }
        } header: {
            Text("Rows")
        } footer: {
            Text(
                movingRow == nil
                    ? "Select a row to move it. Press and hold to turn it off."
                    : "Press up or down to move the row, then select to put it down.")
        }
    }

    private func rowButton(_ row: HomeLayout.Row) -> some View {
        let isMoving = movingRow == row.source
        return Button {
            movingRow = isMoving ? nil : row.source
        } label: {
            HomeLayoutRowLabel(row: row, state: isMoving ? .pickedUp : movingRow == nil ? .resting : .waiting)
        }
        .focused($focusedRow, equals: row.id)
        .disabled(movingRow != nil && !isMoving)
        .accessibilityAction(named: row.isOn ? Text("Turn Off") : Text("Turn On")) { switchRow(row) }
        .accessibilityIdentifier(AccessibilityID.settingsHomeRow(row.id))
    }

    private func switchFocusedRow() {
        guard movingRow == nil, let row = shownRows.first(where: { $0.id == focusedRow }) else { return }
        switchRow(row)
    }

    private func switchRow(_ row: HomeLayout.Row) {
        store.settings.tvHomeLayout.setOn(!row.isOn, for: row.source)
    }

    private func move(_ source: HomeRowSource, _ direction: MoveCommandDirection) {
        let rows = shownRows.map(\.source)
        guard let index = rows.firstIndex(of: source) else { return }
        let target: Int
        switch direction {
        case .up: target = index - 1
        case .down: target = index + 1
        default: return
        }
        guard rows.indices.contains(target) else { return }
        withAnimation { store.settings.tvHomeLayout.move(source, toPlaceOf: rows[target]) }
    }

    // MARK: - Add

    private var addSection: some View {
        Section("Add or Remove Rows") {
            NavigationLink("Channel", value: SettingsRoute.addHomeRow(.channel))
                .accessibilityIdentifier(AccessibilityID.settingsAddHomeChannel)
            NavigationLink("Playlist", value: SettingsRoute.addHomeRow(.playlist))
                .accessibilityIdentifier(AccessibilityID.settingsAddHomePlaylist)
            NavigationLink("Topic", value: SettingsRoute.addHomeRow(.topic))
                .accessibilityIdentifier(AccessibilityID.settingsAddHomeTopic)
        }
    }
}

// MARK: - HomeLayoutRowLabel

/// A row of the page. On, off, picked up, and waiting while another row is picked up each look
/// different from across the room, with and without focus.
private struct HomeLayoutRowLabel: View {
    enum State { case resting, pickedUp, waiting }

    static let waitingOpacity = 0.3

    let row: HomeLayout.Row
    let state: State
    @Environment(SettingsStore.self) private var store

    private var isPickedUp: Bool { state == .pickedUp }

    private var opacity: Double {
        switch state {
        case .resting: return row.isOn ? 1 : 0.5
        case .pickedUp: return 1
        case .waiting: return Self.waitingOpacity
        }
    }

    var body: some View {
        HStack(spacing: 24) {
            Image(systemName: row.source.symbol)
                .frame(width: 48)
                .accessibilityHidden(true)
            row.source.title
                .fontWeight(isPickedUp ? .bold : nil)
                .lineLimit(1)
            Spacer()
            if isPickedUp {
                Label("Move", systemImage: AppSymbol.moveRow)
                    .fontWeight(.bold)
            } else {
                Text(row.isOn ? "On" : "Off")
                Image(systemName: row.isOn ? AppSymbol.checkPassed : AppSymbol.hidden)
                    .frame(width: 48)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(isPickedUp ? AnyShapeStyle(.white) : AnyShapeStyle(.foreground))
        .background {
            // Leaves a rim of the white shape the system draws around the focused row.
            if isPickedUp {
                Capsule().fill(store.settings.accentColor.resolved)
                    .padding(.horizontal, -14)
                    .padding(.vertical, -10)
                    // Otherwise the focused row blends the colour with its white: pink, not red.
                    .environment(\.backgroundMaterial, nil)
            }
        }
        .platterLabelColor()
        .opacity(opacity)
    }
}
