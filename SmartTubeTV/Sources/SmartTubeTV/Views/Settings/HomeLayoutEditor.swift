import SmartTubeCore
import SwiftUI

// MARK: - HomeLayoutEditor
//
// Home's rows in the viewer's order, in Settings › Home Layout and in Add to Home. Select picks a row
// up: it follows Up and Down until Select or Back puts it down, as tvOS has no drag and drop. A long
// press turns a row off or on.

struct HomeLayoutEditor<Above: View, Below: View>: View {
    @Binding var layout: HomeLayout
    /// A row to find a place for: picked up from the start, and putting it down ends the edit.
    private let placing: HomeRowSource?
    private let onPlaced: () -> Void
    /// The row with focus, for whoever shows it elsewhere too.
    @Binding private var shownRow: HomeRowSource.ID?
    private let above: Above
    private let below: Below

    @Environment(SettingsStore.self) private var store
    /// The row that follows Up and Down.
    @State private var movingRow: HomeRowSource?
    @FocusState private var focusedRow: HomeRowSource.ID?

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                above.disabled(movingRow != nil).opacity(movingRow == nil ? 1 : HomeLayoutRowLabel.waitingOpacity)
                rowsSection
                below.disabled(movingRow != nil).opacity(movingRow == nil ? 1 : HomeLayoutRowLabel.waitingOpacity)
            }
            .unclippedFocusedRows()
            // Not on the row: its cell has focus, so the row never gets the remote's commands.
            .onMoveCommand(perform: movingRow.map { row in { move(row, $0) } })
            .onExitCommand(perform: movingRow == nil || placing != nil ? nil : { movingRow = nil })
            .onLongPressGesture(perform: switchFocusedRow)
            // An arrow pressed right after Select moves focus before the other rows are disabled.
            .onChange(of: focusedRow) { _, focused in
                if let movingRow, focused != nil, focused != movingRow.id { focusedRow = movingRow.id }
                shownRow = focused
            }
            // A row below the visible ones can't get focus.
            .onAppear {
                guard let placing else { return }
                proxy.scrollTo(placing.id, anchor: .center)
                movingRow = placing
                focusedRow = placing.id
            }
        }
    }

    // MARK: - Rows

    /// Hide Shorts takes the Shorts row off Home, so it isn't here either.
    private var shownRows: [HomeLayout.Row] {
        layout.rows.filter {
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
            if isMoving, placing != nil { return onPlaced() }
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
        layout.setOn(!row.isOn, for: row.source)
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
        withAnimation { layout.move(source, toPlaceOf: rows[target]) }
    }
}

extension HomeLayoutEditor {
    init(
        layout: Binding<HomeLayout>, focusedRow: Binding<HomeRowSource.ID?>,
        @ViewBuilder above: () -> Above, @ViewBuilder below: () -> Below
    ) {
        _layout = layout
        _shownRow = focusedRow
        placing = nil
        onPlaced = {}
        self.above = above()
        self.below = below()
    }
}

extension HomeLayoutEditor where Above == EmptyView, Below == EmptyView {
    /// Only asks where `row`, already in `layout`, goes.
    init(layout: Binding<HomeLayout>, placing row: HomeRowSource, onPlaced: @escaping () -> Void) {
        _layout = layout
        placing = row
        _shownRow = .constant(nil)
        self.onPlaced = onPlaced
        above = EmptyView()
        below = EmptyView()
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
        .foregroundStyle(isPickedUp ? AnyShapeStyle(store.settings.accentColor.labelColor) : AnyShapeStyle(.foreground))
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
        // A sheet's glass draws text and symbols at full strength again unless they are one layer.
        .compositingGroup()
        .opacity(opacity)
    }
}
