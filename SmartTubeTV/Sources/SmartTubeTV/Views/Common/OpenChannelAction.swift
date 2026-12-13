import SwiftUI

// MARK: - OpenChannelAction
//
// "Open Channel" on a card pushes the channel page onto the stack the card is in. Each screen
// that can push one provides the action to the cards below it, so a hidden tab or a screen
// further down the stack never reacts.

struct OpenChannelAction {
    let open: @MainActor (_ channelId: String) -> Void

    @MainActor func callAsFunction(_ channelId: String) { open(channelId) }
}

extension EnvironmentValues {
    @Entry var openChannel: OpenChannelAction?
}

extension View {
    /// Cards inside this view open channel pages through `destination`. A channel page passes
    /// its own ID as `ownChannelId` so it doesn't push itself again.
    func opensChannels(_ destination: Binding<ChannelDestination?>, except ownChannelId: String? = nil) -> some View {
        environment(
            \.openChannel,
            OpenChannelAction { channelId in
                guard !channelId.isEmpty, channelId != ownChannelId else { return }
                destination.wrappedValue = ChannelDestination(channelId: channelId)
            })
    }
}
