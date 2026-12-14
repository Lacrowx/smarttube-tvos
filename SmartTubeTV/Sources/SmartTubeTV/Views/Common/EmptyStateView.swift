import SwiftUI

// MARK: - EmptyStateView

struct EmptyStateView<Action: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    @ViewBuilder let action: Action

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } actions: {
            action
        }
    }
}
