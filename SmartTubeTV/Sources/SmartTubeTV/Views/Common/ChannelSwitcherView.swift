import SmartTubeCore
import SwiftUI

// MARK: - ChannelSwitcherView
//
// Lists the signed-in account's channels (primary + Brand Accounts) and switches the
// active one. Feed view models reload on `.accountDidChange`.

struct ChannelSwitcherView: View {
    @Environment(AuthService.self) private var auth
    @State private var showSignIn = false
    @State private var isLoading = false

    var body: some View {
        Group {
            if !auth.isSignedIn {
                ContentUnavailableView {
                    Label("Not Signed In", systemImage: AppSymbol.channel)
                } description: {
                    Text("Sign in to switch between your channels.")
                } actions: {
                    Button("Sign in with Google") { showSignIn = true }
                }
            } else if auth.channels.isEmpty {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        "No Channels",
                        systemImage: AppSymbol.channel,
                        description: Text("Could not load the channels of this account.")
                    )
                }
            } else {
                List(auth.channels.filter(\.isPrimary) + auth.channels.filter { !$0.isPrimary }) { channel in
                    channelRow(channel)
                }
                .unclippedFocusedRows()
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
