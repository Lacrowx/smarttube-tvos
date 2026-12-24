import SwiftUI

// MARK: - EmptyStateView
//
// What a page shows instead of its content: nothing there, a load that failed, or one under way.

struct EmptyStateView<Action: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    var message: LocalizedStringKey?
    @ViewBuilder let action: Action

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            if let message { Text(message) }
        } actions: {
            action
        }
    }
}

extension EmptyStateView where Action == EmptyView {
    init(symbol: String, title: LocalizedStringKey, message: LocalizedStringKey? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

extension View {
    /// For a page with nothing else to focus: without focus in the app, Back goes to tvOS and leaves the app.
    func keepsBackInApp() -> some View { focusable() }
}

// MARK: - LoadFailedView

struct LoadFailedView: View {
    let title: LocalizedStringKey
    /// Shown instead of the advice to check the connection.
    var reason: String?
    let retry: () -> Void

    private var message: LocalizedStringKey {
        if let reason { "\(reason)" } else { "Check your connection and try again." }
    }

    var body: some View {
        EmptyStateView(symbol: AppSymbol.warning, title: title, message: message) {
            Button("Try Again", action: retry)
                .primaryActionButtonStyle()
        }
    }
}

// MARK: - Spinners

/// In the middle of a page that has nothing to show yet.
struct PageSpinner: View {
    var body: some View {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Below a list that loads its next page.
struct NextPageSpinner: View {
    var body: some View {
        ProgressView().frame(maxWidth: .infinity).padding()
    }
}
