import SmartTubeCore
import SwiftUI

// MARK: - ChannelSwitcherView
//
// Lists the signed-in account's channels (primary + Brand Accounts) and switches the
// active one. Feed view models reload on `.accountDidChange`.

struct ChannelSwitcherView: View {
    /// A channel was clicked, also the one already active.
    var onSelect: () -> Void = {}
    @Environment(AuthService.self) private var auth
    @State private var showSignIn = false
    @State private var isLoading = false
    @FocusState private var focusedChannel: YouTubeChannel.ID?

    var body: some View {
        Group {
            if !auth.isSignedIn {
                EmptyStateView(
                    symbol: AppSymbol.channel, title: "Not Signed In",
                    message: "Sign in to switch between your channels."
                ) {
                    Button("Sign in with Google") { showSignIn = true }
                }
            } else if auth.channels.isEmpty {
                if isLoading {
                    PageSpinner().keepsBackInApp()
                } else {
                    EmptyStateView(
                        symbol: AppSymbol.channel, title: "No Channels",
                        message: "Could not load the channels of this account."
                    )
                    .keepsBackInApp()
                }
            } else {
                List(auth.channels.filter(\.isPrimary) + auth.channels.filter { !$0.isPrimary }) { channel in
                    channelRow(channel)
                        .focused($focusedChannel, equals: channel.id)
                }
                .unclippedFocusedRows()
                .onAppear { focusedChannel = auth.activeChannel?.id }
            }
        }
        .navigationTitle("Channel")
        .sheet(isPresented: $showSignIn) { SignInView() }
        .task(id: auth.isSignedIn) {
            isLoading = true
            await auth.loadChannelsIfNeeded()
            isLoading = false
        }
    }

    private func channelRow(_ channel: YouTubeChannel) -> some View {
        Button {
            auth.selectChannel(channel)
            onSelect()
        } label: {
            HStack(spacing: 12) {
                AvatarImage(url: channel.avatarURL, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                    if channel.isPrimary {
                        Text("Primary account")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if channel.pageId == auth.activePageId {
                    Image(systemName: AppSymbol.checkmark)
                }
            }
            .platterLabelColor()
        }
    }
}
