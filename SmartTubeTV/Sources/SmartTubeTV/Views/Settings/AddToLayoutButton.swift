import SmartTubeCore
import SwiftUI

// MARK: - AddToLayoutButton

/// On a channel's or a playlist's page: puts it on Home as a row or in the sidebar, or takes it off.
struct AddToLayoutButton<Source: EditableRowSource>: View {
    let source: Source
    var iconOnly = false
    @Environment(SettingsStore.self) private var store
    @State private var isChoosingPlace = false

    var body: some View {
        let isShown = store.settings.isShown(source)
        let texts = Source.texts
        Button {
            if isShown { store.settings.setShown(false, source) } else { isChoosingPlace = true }
        } label: {
            let label = Label(
                isShown ? texts.added : texts.add, systemImage: isShown ? texts.addedSymbol : texts.addSymbol)
            Group {
                if iconOnly { label.labelStyle(.iconOnly) } else { label }
            }
            .font(.headline)
            // Long in some languages, and the channel page's other buttons share the line.
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .secondaryActionButtonStyle()
        .accessibilityHint(isShown ? texts.removeHint : texts.addHint)
        .accessibilityIdentifier(texts.addButtonID)
        .sheet(isPresented: $isChoosingPlace) {
            AddToLayoutSheet(source: source, layout: store.settings[keyPath: Source.layout])
        }
    }
}

/// Where the new row goes among the layout's rows. Back leaves the layout as it was.
struct AddToLayoutSheet<Source: EditableRowSource>: View {
    let source: Source
    @Environment(SettingsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var layout: RowLayout<Source>

    init(source: Source, layout: RowLayout<Source>) {
        self.source = source
        var layout = layout
        layout.show(source)
        _layout = State(initialValue: layout)
    }

    var body: some View {
        VStack(spacing: 40) {
            Text(Source.texts.add)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            RowLayoutEditor(layout: $layout, placing: source) {
                store.settings[keyPath: Source.layout] = layout
                dismiss()
            }
        }
        .padding(50)
        // The sheet fits its content, and a Form has no size of its own.
        .frame(width: 1000, height: 860)
    }
}
