import SmartTubeCore
import SwiftUI

// MARK: - BlockedNetworkRouteToast
//
// Says, when playback starts, that YouTube blocked the network and which route plays the
// video (`BlockedNetworkRoute`). The same route is listed in Stats for Nerds.

private struct BlockedNetworkRouteToast: ViewModifier {
    let route: BlockedNetworkRoute?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            // Longer than the other toasts: on a TV it is read from across the room.
            .toast(message: $message, duration: .seconds(5))
            .onChange(of: route) { _, newRoute in
                message = newRoute?.notice
            }
    }
}

extension View {
    /// Shows `route`'s notice as a toast each time it changes to a route.
    func blockedNetworkRouteToast(_ route: BlockedNetworkRoute?) -> some View {
        modifier(BlockedNetworkRouteToast(route: route))
    }
}
