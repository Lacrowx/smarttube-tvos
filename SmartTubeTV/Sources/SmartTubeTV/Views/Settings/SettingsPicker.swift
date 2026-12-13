import SwiftUI

// MARK: - SettingsPicker
//
// A Settings picker over a fixed list of options. On tvOS it is a row like the toggles (name on
// the left, current value on the right) that opens its options full screen. The system picker
// can't be used there: its options page, pushed onto the Settings stack, comes up blank on an
// Apple TV, and the menu style draws its own pill inside the row and drops the name.
// Elsewhere it is a plain `Picker`.

struct SettingsPicker<SelectionValue: Hashable, Title: View, OptionLabel: View>: View {
    @Binding private var selection: SelectionValue
    private let options: [SelectionValue]
    private let optionLabel: (SelectionValue) -> OptionLabel
    private let title: Title
    #if os(tvOS)
    @State private var isChoosing = false
    #endif

    init(
        selection: Binding<SelectionValue>,
        options: [SelectionValue],
        @ViewBuilder optionLabel: @escaping (SelectionValue) -> OptionLabel,
        @ViewBuilder label: () -> Title
    ) {
        _selection = selection
        self.options = options
        self.optionLabel = optionLabel
        title = label()
    }

    var body: some View {
        #if os(tvOS)
        Button {
            isChoosing = true
        } label: {
            LabeledContent {
                optionLabel(selection)
            } label: {
                title.modifier(SettingsRowText())
            }
        }
        // Not a sheet: on tvOS 26 that is a small glass card whose rows have no insets and whose
        // focused row keeps white text on the white focus platter.
        .fullScreenCover(isPresented: $isChoosing) {
            SettingsChoiceList(title: title, selection: $selection, options: options, optionLabel: optionLabel)
        }
        #else
        Picker(selection: $selection) {
            ForEach(options, id: \.self) { option in
                optionLabel(option).tag(option)
            }
        } label: {
            title
        }
        #endif
    }
}

extension SettingsPicker where Title == Text {
    init(
        _ titleKey: LocalizedStringKey,
        selection: Binding<SelectionValue>,
        options: [SelectionValue],
        @ViewBuilder optionLabel: @escaping (SelectionValue) -> OptionLabel
    ) {
        self.init(selection: selection, options: options, optionLabel: optionLabel) { Text(titleKey) }
    }
}

// MARK: - SettingsChoiceList (tvOS)

#if os(tvOS)
/// A `SettingsPicker`'s options on a page of their own, laid out like the Settings category
/// pages: the setting's name on the left, its options on the right. The current option is
/// ticked and focused first. Choosing one (even the current one) closes the page; Back closes
/// it without a change.
private struct SettingsChoiceList<SelectionValue: Hashable, Title: View, OptionLabel: View>: View {
    let title: Title
    @Binding var selection: SelectionValue
    let options: [SelectionValue]
    let optionLabel: (SelectionValue) -> OptionLabel

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedOption: SelectionValue?

    // Explicit: the private properties would make the memberwise initializer private.
    init(
        title: Title,
        selection: Binding<SelectionValue>,
        options: [SelectionValue],
        optionLabel: @escaping (SelectionValue) -> OptionLabel
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.optionLabel = optionLabel
    }

    var body: some View {
        HStack(spacing: 80) {
            title
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Form {
                ForEach(options, id: \.self) { option in
                    Button {
                        selection = option
                        dismiss()
                    } label: {
                        HStack {
                            optionLabel(option)
                            Spacer()
                            if option == selection {
                                Image(systemName: AppSymbol.checkmark)
                            }
                        }
                        .modifier(SettingsRowText())
                    }
                    .focused($focusedOption, equals: option)
                }
            }
            .unclippedFocusedRows()
            .frame(maxWidth: .infinity)
        }
        .defaultFocus($focusedOption, selection)
        .onExitCommand { dismiss() }
        // A full-screen cover is see-through on tvOS 26: without this the Settings page shows
        // through the options. Blurred, like the update page.
        .presentationBackground(.thickMaterial)
    }
}

/// A Settings row's text in the label colour, like the toggles beside it, instead of the accent
/// colour a button gives its label: black on the white focus platter, primary otherwise.
private struct SettingsRowText: ViewModifier {
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.foregroundStyle(isFocused ? Color.black : Color.primary)
    }
}
#endif
