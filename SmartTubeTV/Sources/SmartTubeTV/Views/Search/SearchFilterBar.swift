import SmartTubeCore
import SwiftUI

// MARK: - SearchFilterBar
//
// One drop-down per filter above the results, each showing its current value: picking an
// option searches again at once. A filter that differs from its default is tinted.

struct SearchFilterBar: View {
    let filter: SearchFilter
    let onChange: (SearchFilter) -> Void
    @Environment(SettingsStore.self) private var store

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            HStack(spacing: 16) {
                menu("Sort by", \.sortOrder, default: .relevance)
                menu("Upload date", \.uploadDate, default: .anytime)
                menu("search.filter.type", \.type, default: .any)
                menu("Duration", \.duration, default: .any)
            }
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.searchFilterBar)
    }

    @ViewBuilder private func menu<Option: SearchFilterOption>(
        _ title: LocalizedStringKey,
        _ keyPath: WritableKeyPath<SearchFilter, Option>,
        default defaultOption: Option
    ) -> some View {
        let selection = Binding(
            get: { filter[keyPath: keyPath] },
            set: { option in
                var changed = filter
                changed[keyPath: keyPath] = option
                onChange(changed)
            })
        let menu = Menu {
            Picker(title, selection: selection) {
                ForEach(Array(Option.allCases), id: \.self) { option in
                    Text(LocalizedStringKey(option.label)).tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Text(LocalizedStringKey(selection.wrappedValue.label))
                    Image(systemName: AppSymbol.chevronDown)
                        .font(.caption)
                }
            }
        }
        .menuStyle(.button)
        // A Menu ignores `.tvChip`, and two button styles would make a picked menu a new view,
        // which loses its focus: one glass whose tint follows the filter keeps it.
        if #available(tvOS 26.1, *) {
            let tint = selection.wrappedValue != defaultOption ? store.settings.accentColor.color ?? .red : nil
            menu.buttonStyle(GlassButtonStyle(.regular.tint(tint)))
        } else {
            menu.buttonStyle(.glass)
        }
    }
}

// MARK: - SearchFilterOption

/// One of a search filter's choices.
protocol SearchFilterOption: CaseIterable, Hashable {
    var label: String { get }
}

extension SearchFilter.SortOrder: SearchFilterOption {}
extension SearchFilter.UploadDate: SearchFilterOption {}
extension SearchFilter.VideoType: SearchFilterOption {}
extension SearchFilter.Duration: SearchFilterOption {}
