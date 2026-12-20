import SwiftUI

// MARK: - SettingsPicker
//
// A Settings picker over a fixed list of options. On tvOS it is a row like the toggles (name on
// the left, current value on the right) that opens its options on a page of their own, pushed
// like a category page. The system picker can't be used there: its options page, pushed onto
// the Settings stack, comes up blank on an Apple TV, and the menu style draws its own pill
// inside the row and drops the name.

struct SettingsPicker<SelectionValue: Hashable, Title: View, OptionLabel: View>: View {
    @Binding private var selection: SelectionValue
    private let options: [SelectionValue]
    private let optionLabel: (SelectionValue) -> OptionLabel
    private let title: Title
    private var sample: ((SelectionValue) -> AnyView)?
    @Environment(\.openSettingsChoice) private var openChoice
    @Environment(\.settingsCategory) private var category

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
        Button {
            openChoice?(
                SettingsChoicePage(
                    category: category,
                    view: AnyView(
                        SettingsChoiceList(
                            title: title, selection: $selection, options: options, optionLabel: optionLabel,
                            sample: sample))))
        } label: {
            LabeledContent {
                optionLabel(selection)
            } label: {
                title.platterLabelColor()
            }
        }
    }

    /// Shows what an option looks like beside the options, while it has focus.
    func showingSample(@ViewBuilder _ sample: @escaping (SelectionValue) -> some View) -> Self {
        var picker = self
        picker.sample = { AnyView(sample($0)) }
        return picker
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

// MARK: - Opening the options

/// A picker's options page, pushed onto the Settings stack (`SettingsRoute.choice`), so Back
/// closes it alone.
struct SettingsChoicePage: Hashable {
    let id = UUID()
    /// The category page it was opened from, shown beside the options.
    let category: SettingsView.TVCategory?
    let view: AnyView

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Pushes a picker's options page; set by the Settings tab.
struct OpenSettingsChoiceAction {
    let open: @MainActor (SettingsChoicePage) -> Void

    @MainActor func callAsFunction(_ page: SettingsChoicePage) { open(page) }
}

extension EnvironmentValues {
    @Entry var openSettingsChoice: OpenSettingsChoiceAction?
    /// The Settings category page showing.
    @Entry var settingsCategory: SettingsView.TVCategory?
}

// MARK: - SettingsChoiceList (tvOS)

/// A `SettingsPicker`'s options on a page of their own, laid out like the category page it was
/// opened from: the category's symbol (or a sample of the focused option) and the setting's name on
/// the left, the options on the right. The current option is ticked and focused first. Choosing one (even the current one)
/// returns to the category page; so does Back, without a change.
private struct SettingsChoiceList<SelectionValue: Hashable, Title: View, OptionLabel: View>: View {
    let title: Title
    @Binding var selection: SelectionValue
    let options: [SelectionValue]
    let optionLabel: (SelectionValue) -> OptionLabel
    let sample: ((SelectionValue) -> AnyView)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.settingsCategory) private var category
    @FocusState private var focusedOption: SelectionValue?

    // Explicit: the private properties would make the memberwise initializer private.
    init(
        title: Title,
        selection: Binding<SelectionValue>,
        options: [SelectionValue],
        optionLabel: @escaping (SelectionValue) -> OptionLabel,
        sample: ((SelectionValue) -> AnyView)?
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.optionLabel = optionLabel
        self.sample = sample
    }

    var body: some View {
        SettingsPageLayout(category: category, sample: sample?(focusedOption ?? selection)) {
            title
        } content: {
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
                        .platterLabelColor()
                    }
                    .focused($focusedOption, equals: option)
                }
            }
            .unclippedFocusedRows()
        }
        .defaultFocus($focusedOption, selection)
    }
}
