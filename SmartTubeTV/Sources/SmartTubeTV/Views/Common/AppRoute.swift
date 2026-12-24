import SmartTubeCore
import SwiftUI

// MARK: - AppRoute
//
// The pages a tab's stack can push. Each tab's stack has a path of routes (`appRoutes(_:)`);
// screens push through `navigate` (and cards through `openChannel`) instead of each keeping a
// destination of its own.

enum AppRoute: Hashable {
    case channel(id: String)
    case playlist(id: String, title: String)
    /// Home's See All for a Shorts, Recommended or topic row.
    case homeSeeAll(rowID: String)
    /// A Library section that isn't in the sidebar.
    case library(LibraryView.LibrarySection)
    case signIn
}

/// Pushes a route onto the stack the view is in.
struct NavigateAction {
    let push: @MainActor (AppRoute) -> Void

    @MainActor func callAsFunction(_ route: AppRoute) { push(route) }
}

/// "Open Channel" on a card pushes the channel page onto the stack the card is in. Only the
/// screens of a tab's stack have one, so a hidden tab or the player never reacts.
struct OpenChannelAction {
    let open: @MainActor (_ channelId: String) -> Void

    @MainActor func callAsFunction(_ channelId: String) { open(channelId) }
}

extension EnvironmentValues {
    @Entry var navigate: NavigateAction?
    @Entry var openChannel: OpenChannelAction?
}

extension View {
    /// The root of a tab's stack: pushes `path`'s routes, for this view and every page pushed.
    func appRoutes(_ path: Binding<[AppRoute]>) -> some View {
        let navigate = NavigateAction { path.wrappedValue.append($0) }
        return
            self
            .navigationDestination(for: AppRoute.self) { route in
                AppRouteDestination(route: route).routing(navigate)
            }
            .routing(navigate)
    }

    /// A channel page: its cards don't push the same channel again.
    func opensChannels(except ownChannelId: String) -> some View {
        transformEnvironment(\.openChannel) { action in
            guard let parent = action else { return }
            action = OpenChannelAction { channelId in
                guard channelId != ownChannelId else { return }
                parent(channelId)
            }
        }
    }

    fileprivate func routing(_ navigate: NavigateAction) -> some View {
        environment(\.navigate, navigate)
            .environment(
                \.openChannel,
                OpenChannelAction { channelId in
                    guard !channelId.isEmpty else { return }
                    navigate(.channel(id: channelId))
                })
    }
}

private struct AppRouteDestination: View {
    let route: AppRoute
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        switch route {
        case .channel(let id): ChannelView(channelId: id, api: api)
        case .playlist(let id, let title): PlaylistView(playlistId: id, playlistTitle: title)
        case .homeSeeAll(let rowID): TVHomeSeeAllView(rowID: rowID)
        case .library(let section): LibraryView(section: section, picks: 0)
        case .signIn: SignInView()
        }
    }
}
