import SwiftUI

// MARK: - EmptyStateView
//
// An empty or error state with one action. tvOS uses the system ContentUnavailableView; iOS and
// macOS keep the stacked symbol, headline and button.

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
