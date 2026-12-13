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
        #if os(tvOS)
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } actions: {
            action
        }
        #else
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 60))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            action
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}
