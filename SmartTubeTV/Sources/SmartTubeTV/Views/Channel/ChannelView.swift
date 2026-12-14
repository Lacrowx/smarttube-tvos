import SmartTubeCore
import SwiftUI

// MARK: - ChannelView
//
// Displays channel info, subscriber count and a grid of recent uploads.
// Mirrors the Android `ChannelFragment`.

// MARK: - ChannelFilter

private enum ChannelFilter: String, CaseIterable {
    case all = "All"
    case shorts = "Shorts"
}

public struct ChannelView: View {
    public let channelId: String
    private let api: InnerTubeAPI

    /// `api` is the app's shared client: a client of its own per page would open a new
    /// session for every channel shown.
    public init(channelId: String, api: InnerTubeAPI) {
        self.channelId = channelId
        self.api = api
    }

    public var body: some View {
        // In the app this is the app's presenter; on a channel page opened from the player, the
        // page's own, so a video plays over the player as before.
        ChannelPage(channelId: channelId, pageAPI: api)
            .presentsVideoPlayer()
    }
}

private struct ChannelPage: View {
    let channelId: String
    let pageAPI: InnerTubeAPI
    @State private var model = LazyModel<ChannelViewModel>()
    private var vm: ChannelViewModel { model { ChannelViewModel(api: pageAPI) } }
    @State private var shortsPresentation: ShortsPresentation?
    @State private var filter: ChannelFilter = .all
    @State private var isFollowedLocally = false
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.videoPlayer) private var player

    var body: some View {
        Group {
            if vm.isLoading && vm.channel == nil {
                ProgressView("Loading channel…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("channel.view")
            } else {
                content
            }
        }
        .navigationTitle(vm.channel?.title ?? "Channel")
        // Only the first time: coming back from the player must keep the loaded videos (and
        // with them focus and scroll position).
        .onAppear { if vm.channel == nil, !vm.isLoading { vm.load(channelId: channelId) } }
        .onChange(of: FeedFilter(store.settings, for: .channelVideos), initial: true) { _, feedFilter in
            vm.filter = feedFilter
        }
        .task(id: vm.channel?.id) {
            guard let id = vm.channel?.id else { return }
            isFollowedLocally = await LocalSubscriptionStore.shared.isFollowing(id)
            // The channel's own response is anonymous: the account's list says whether it subscribes.
            if auth.isSignedIn { await subscriptions.loadListIfNeeded(api: api) }
        }
        .opensChannels(except: channelId)
        .fullScreenCover(item: $shortsPresentation) { target in
            ShortsPlayerView(videos: target.videos, startIndex: target.startIndex, api: api)
        }
        .alert(
            "Error",
            isPresented: Binding(get: { vm.error != nil }, set: { if !$0 { vm.error = nil } }),
            presenting: vm.error
        ) { _ in
            Button("Retry") {
                vm.error = nil
                vm.load(channelId: channelId)
            }
            Button("Dismiss", role: .cancel) { vm.error = nil }
        } message: { err in
            Text(err.localizedDescription)
        }
        // The header shows the name; a navigation bar would float over the videos.
        .toolbar(.hidden, for: .navigationBar)
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                // Channel header
                if let channel = vm.channel {
                    if let banner = channel.bannerURL {
                        channelBanner(banner)
                    }
                    channelHeader(channel)
                }

                // All / Shorts filter
                // The same glass chips as Library.
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(ChannelFilter.allCases, id: \.self) { tab in
                            Button {
                                filter = tab
                            } label: {
                                Text(tab.rawValue).font(.headline)
                            }
                            .buttonStyle(.tvChip(isSelected: filter == tab))
                            .accessibilityAddTraits(filter == tab ? [.isSelected] : [])
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .focusSection()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AccessibilityID.channelFilterPicker)

                // Lines of this stack, not a grid stack nested in it.
                if filter == .shorts {
                    VideoGridLines(
                        videos: vm.shorts, kind: .shorts, horizontalPadding: nil,
                        onSelect: { selectShort($0, from: vm.shorts) })
                } else {
                    // Compact cards bring their own padding.
                    let compact = store.settings.compactThumbnails
                    VideoGridLines(
                        videos: vm.displayedVideos, compact: compact, horizontalPadding: compact ? 0 : nil,
                        onSelect: { player?.play($0) }, onNearEnd: { vm.loadMore() })
                }

                if vm.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
            }
        }
        .accessibilityIdentifier("channel.view")
    }

    private func selectShort(_ video: Video, from videos: [Video]) {
        let idx = videos.firstIndex(where: { $0.id == video.id }) ?? 0
        shortsPresentation = ShortsPresentation(videos: videos, startIndex: idx)
    }

    private func toggleSponsorBlockExclusion(for channel: Channel) {
        if store.settings.sponsorBlockExcludedChannels[channel.id] != nil {
            store.settings.sponsorBlockExcludedChannels.removeValue(forKey: channel.id)
        } else {
            store.settings.sponsorBlockExcludedChannels[channel.id] = channel.title
        }
    }

    private func channelHeader(_ channel: Channel) -> some View {
        HStack(spacing: 16) {
            AsyncImage(url: channel.thumbnailURL) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Circle().fill(Color.secondary.opacity(0.3))
            }
            .frame(width: 72, height: 72)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(channel.title)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("channel.title")
                if let subs = channel.subscriberCount {
                    Text(subs)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let desc = channel.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            // iOS has this in the navigation bar.
            let isExcluded = store.settings.sponsorBlockExcludedChannels[channel.id] != nil
            Button {
                toggleSponsorBlockExclusion(for: channel)
            } label: {
                Label(isExcluded ? "Skip Sponsors: Off" : "Skip Sponsors: On", systemImage: AppSymbol.skipSegment)
            }
            .secondaryActionButtonStyle()
            .accessibilityHint(
                isExcluded ? "Skips sponsors on this channel again" : "Stops skipping sponsors on this channel"
            )
            .accessibilityIdentifier(AccessibilityID.channelSponsorBlockButton)
            if auth.isSignedIn {
                subscribeButton(channel)
            }
            if !auth.isSignedIn {
                Button {
                    Task { await toggleFollow(channel) }
                } label: {
                    Label(
                        isFollowedLocally ? "Unfollow" : "Follow",
                        systemImage: isFollowedLocally ? AppSymbol.unfollow : AppSymbol.follow
                    )
                }
                .secondaryActionButtonStyle()
                .accessibilityIdentifier("channel.followButton")
            }
        }
        .padding()
        .accessibilityIdentifier("channel.header")
    }

    private var subscriptions: SubscriptionStateStore { .shared }

    /// Subscribe / Subscribed for the signed-in account; hidden until the subscriptions list
    /// says which. Selecting it changes at once and changes back if YouTube refuses.
    @ViewBuilder private func subscribeButton(_ channel: Channel) -> some View {
        if let subscribed = subscriptions.isSubscribed(to: channel.id) {
            Button {
                Task { await subscriptions.toggle(channelId: channel.id, channel: channel, api: api) }
            } label: {
                Label(
                    subscribed ? "Subscribed" : "Subscribe",
                    systemImage: subscribed ? AppSymbol.subscribed : AppSymbol.subscribe)
            }
            // Not disabled while the request runs (focus would leave it); the store ignores
            // a second press until the first is answered.
            .secondaryActionButtonStyle()
            .accessibilityHint(subscribed ? "Unsubscribes from this channel" : "Subscribes to this channel")
            .accessibilityIdentifier(AccessibilityID.channelSubscribeButton)
        }
    }

    /// The channel art, full width; the background extension carries it to the screen edges.
    private func channelBanner(_ url: URL) -> some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.clear
        }
        .frame(height: 300)
        .frame(maxWidth: .infinity)
        .clipped()
        .backgroundExtensionEffect()
        .accessibilityHidden(true)
    }

    private func toggleFollow(_ channel: Channel) async {
        if isFollowedLocally {
            await LocalSubscriptionStore.shared.unfollow(channelId: channel.id)
            isFollowedLocally = false
        } else {
            let local = LocalChannel(
                id: channel.id,
                title: channel.title,
                thumbnailURL: channel.thumbnailURL
            )
            await LocalSubscriptionStore.shared.follow(local)
            isFollowedLocally = true
        }
    }
}
