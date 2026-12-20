import SmartTubeCore
import SwiftUI

// MARK: - RowLayoutEditor
//
// Home's rows or the sidebar's entries in the viewer's order, in Settings and in Add to Home or Add
// to Sidebar. Select picks a row up: it follows Up and Down until Select or Back puts it down, as tvOS
// has no drag and drop. A long press turns a row off or on.

struct RowLayoutEditor<Source: EditableRowSource, Above: View, Below: View>: View {
    @Binding var layout: RowLayout<Source>
    /// A row to find a place for: picked up from the start, and putting it down ends the edit.
    private let placing: Source?
    private let onPlaced: () -> Void
    /// The row with focus, for whoever shows it elsewhere too.
    @Binding private var shownRow: Source.ID?
    private let above: Above
    private let below: Below

    @Environment(SettingsStore.self) private var store
    /// The row that follows Up and Down.
    @State private var movingRow: Source?
    @FocusState private var focusedRow: Source.ID?

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                above.disabled(movingRow != nil).opacity(movingRow == nil ? 1 : RowLayoutRowState.waitingOpacity)
                rowsSections
                below.disabled(movingRow != nil).opacity(movingRow == nil ? 1 : RowLayoutRowState.waitingOpacity)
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

    private var shownRows: [RowLayout<Source>.Row] {
        layout.rows.filter { $0.source.isListed(in: store.settings) }
    }

    /// The rows `row` moves among: all, or its group's while the viewer's own are a group of their own.
    private func rowsMoving(with row: Source) -> [Source] {
        let rows = shownRows.map(\.source)
        guard Source.ownRowsHeading(in: store.settings) != nil else { return rows }
        return rows.filter { $0.isBuiltIn == row.isBuiltIn }
    }

    @ViewBuilder private var rowsSections: some View {
        let ownRows = shownRows.filter { !$0.source.isBuiltIn }
        if let ownRowsHeading = Source.ownRowsHeading(in: store.settings), !ownRows.isEmpty {
            rowsSection(shownRows.filter(\.source.isBuiltIn), heading: Source.texts.rows, hasHint: false)
            rowsSection(ownRows, heading: ownRowsHeading, hasHint: true)
        } else {
            rowsSection(shownRows, heading: Source.texts.rows, hasHint: true)
        }
    }

    private func rowsSection(
        _ rows: [RowLayout<Source>.Row], heading: LocalizedStringKey, hasHint: Bool
    ) -> some View {
        Section {
            ForEach(rows) { row in
                rowButton(row)
            }
        } header: {
            Text(heading)
        } footer: {
            if hasHint { Text(movingRow == nil ? Source.texts.restingHint : Source.texts.movingHint) }
        }
    }

    private func rowButton(_ row: RowLayout<Source>.Row) -> some View {
        let isMoving = movingRow == row.source
        return Button {
            if isMoving, placing != nil { return onPlaced() }
            movingRow = isMoving ? nil : row.source
        } label: {
            RowLayoutRowLabel(row: row, state: isMoving ? .pickedUp : movingRow == nil ? .resting : .waiting)
        }
        .focused($focusedRow, equals: row.id)
        .disabled(movingRow != nil && !isMoving)
        .accessibilityAction(named: row.isOn ? Text("Turn Off") : Text("Turn On")) { switchRow(row) }
        .accessibilityIdentifier(Source.editorRowID(row.id))
    }

    private func switchFocusedRow() {
        guard movingRow == nil, let row = shownRows.first(where: { $0.id == focusedRow }) else { return }
        switchRow(row)
    }

    private func switchRow(_ row: RowLayout<Source>.Row) {
        layout.setOn(!row.isOn, for: row.source)
    }

    private func move(_ source: Source, _ direction: MoveCommandDirection) {
        let rows = rowsMoving(with: source)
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

extension RowLayoutEditor {
    init(
        layout: Binding<RowLayout<Source>>, focusedRow: Binding<Source.ID?>,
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

extension RowLayoutEditor where Above == EmptyView, Below == EmptyView {
    /// Only asks where `row`, already in `layout`, goes.
    init(layout: Binding<RowLayout<Source>>, placing row: Source, onPlaced: @escaping () -> Void) {
        _layout = layout
        placing = row
        _shownRow = .constant(nil)
        self.onPlaced = onPlaced
        above = EmptyView()
        below = EmptyView()
    }
}

// MARK: - RowLayoutRowLabel

private enum RowLayoutRowState {
    case resting, pickedUp, waiting

    static let waitingOpacity = 0.3
}

/// A row of the page. On, off, picked up, and waiting while another row is picked up each look
/// different from across the room, with and without focus.
private struct RowLayoutRowLabel<Source: EditableRowSource>: View {
    let row: RowLayout<Source>.Row
    let state: RowLayoutRowState
    @Environment(SettingsStore.self) private var store

    private var isPickedUp: Bool { state == .pickedUp }

    private var opacity: Double {
        switch state {
        case .resting: return row.isOn ? 1 : 0.5
        case .pickedUp: return 1
        case .waiting: return RowLayoutRowState.waitingOpacity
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
