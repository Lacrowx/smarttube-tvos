import SmartTubeCore
import SwiftUI

// MARK: - ChannelView
//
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
    @State private var compactButtons = false
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(SubscriptionStateStore.self) private var subscriptions
    @Environment(\.localSubscriptions) private var localSubscriptions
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
        .navigationTitle(vm.channel?.title ?? String(localized: "Channel"))
        .onAppear { vm.loadIfNeeded(channelId: channelId) }
        .onDisappear { vm.cancelLoading() }
        .onChange(of: FeedFilter(store.settings, for: .channelVideos), initial: true) { _, feedFilter in
            vm.filter = feedFilter
        }
        .task(id: vm.channel?.id) {
            guard let id = vm.channel?.id else { return }
            isFollowedLocally = await localSubscriptions.isFollowing(id)
            // The channel's own response is anonymous: the account's list says whether it subscribes.
            if auth.isSignedIn { await subscriptions.loadListIfNeeded(api: api) }
        }
        .opensChannels(except: vm.channel?.id ?? channelId)
        .fullScreenCover(item: $shortsPresentation) { target in
            ShortsPlayerView(videos: target.videos, startIndex: target.startIndex, api: api)
        }
        .alert(
            "Error",
            isPresented: Binding(get: { vm.error != nil }, set: { if !$0 { vm.error = nil } }),
            presenting: vm.error
        ) { _ in
            Button("Retry") { vm.retry() }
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
                if let channel = vm.channel {
                    if let banner = channel.bannerURL {
                        channelBanner(banner)
                    }
                    channelHeader(channel)
                }

                HStack(spacing: 24) {
                    filterChips
                    Spacer()
                    if let channel = vm.channel {
                        // In longer languages Add to Home and Add to Sidebar show only their symbols.
                        // Hidden copies find the line that fits, and one shown line follows them: with
                        // the shown lines swapped, a label that changed the width took the focus away.
                        ViewThatFits(in: .horizontal) {
                            channelButtons(channel, compact: false).hidden()
                                .onAppear { compactButtons = false }
                            channelButtons(channel, compact: true).hidden()
                                .onAppear { compactButtons = true }
                        }
                        .overlay(alignment: .trailing) { channelButtons(channel, compact: compactButtons) }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 10)
                // Room for a focused card's lift and outline, which would cover the buttons.
                .padding(.bottom, 32)
                .focusSection()

                // Lines of this stack, not a grid stack nested in it. One view for both filters: with
                // one each, the stack took their first lines for the same one and kept the old.
                let showsShorts = filter == .shorts
                VideoGridLines(
                    videos: showsShorts ? vm.shorts : vm.displayedVideos, kind: showsShorts ? .shorts : .video(),
                    horizontalPadding: nil,
                    onSelect: { showsShorts ? selectShort($0, from: vm.shorts) : player?.play($0) },
                    onNearEnd: showsShorts ? nil : { vm.loadMore() })

                if filter == .shorts, vm.hasNoShorts {
                    EmptyStateView(symbol: AppSymbol.stackLayers, title: "No Shorts on this channel's home page")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                }

                if filter == .all, vm.hasNoVideos {
                    EmptyStateView(symbol: AppSymbol.stackLayers, title: "Nothing here yet")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                }

                if vm.isLoading { NextPageSpinner() }
            }
        }
        // The banner runs to the screen's top edge, also under the sidebar's label.
        .ignoresSafeArea(edges: vm.channel?.bannerURL == nil ? [] : .top)
        .accessibilityIdentifier("channel.view")
    }

    private var filterChips: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 24) {
                ForEach(ChannelFilter.allCases, id: \.self) { tab in
                    Button {
                        filter = tab
                    } label: {
                        Text(LocalizedStringKey(tab.rawValue)).font(.headline)
                    }
                    .buttonStyle(.tvChip(isSelected: filter == tab))
                    .accessibilityAddTraits(filter == tab ? [.isSelected] : [])
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.channelFilterPicker)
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
            AvatarImage(url: channel.thumbnailURL, size: 72)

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
        }
        .padding()
        .accessibilityIdentifier("channel.header")
    }

    /// On the chips' line and as high as they are: the channel's own settings, then, past a
    /// line, the buttons that put it on Home or in the sidebar.
    private func channelButtons(_ channel: Channel, compact: Bool) -> some View {
        HStack(spacing: 24) {
            sponsorButton(channel)
            if auth.isSignedIn {
                subscribeButton(channel)
            }
            if !auth.isSignedIn {
                followButton(channel)
            }
            Capsule()
                .fill(.tertiary)
                .frame(width: 2, height: 44)
                .padding(.horizontal, 12)
            AddToLayoutButton(source: HomeRowSource.channel(id: channel.id, title: channel.title), iconOnly: compact)
            AddToLayoutButton(source: SidebarEntry.channel(id: channel.id, title: channel.title), iconOnly: compact)
        }
    }

    private func sponsorButton(_ channel: Channel) -> some View {
        let isExcluded = store.settings.sponsorBlockExcludedChannels[channel.id] != nil
        return Button {
            toggleSponsorBlockExclusion(for: channel)
        } label: {
            Label(isExcluded ? "Skip Sponsors: Off" : "Skip Sponsors: On", systemImage: AppSymbol.skipSegment)
                .font(.headline)
                // On one line, as high as the line's other buttons.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .secondaryActionButtonStyle()
        .accessibilityHint(
            isExcluded ? "Skips sponsors on this channel again" : "Stops skipping sponsors on this channel"
        )
        .accessibilityIdentifier(AccessibilityID.channelSponsorBlockButton)
    }

    private func followButton(_ channel: Channel) -> some View {
        Button {
            Task { await toggleFollow(channel) }
        } label: {
            Label(
                isFollowedLocally ? "Unfollow" : "Follow",
                systemImage: isFollowedLocally ? AppSymbol.unfollow : AppSymbol.follow
            )
            .font(.headline)
        }
        .secondaryActionButtonStyle()
        .accessibilityIdentifier(AccessibilityID.channelFollowButton)
    }

    /// Subscribe / Subscribed for the signed-in account; hidden until the subscriptions list
    /// says which. Selecting it changes at once and changes back if YouTube refuses.
    @ViewBuilder private func subscribeButton(_ channel: Channel) -> some View {
        if let subscribed = subscriptions.isSubscribed(to: channel.id) {
            Button {
                Task { await subscriptions.toggle(channelId: channel.id, channel: channel, api: api) }
            } label: {
                Label(
                    subscribed ? "Subscribed" : "Subscribe",
                    systemImage: subscribed ? AppSymbol.subscribed : AppSymbol.subscribe
                )
                .font(.headline)
            }
            // Not disabled while the request runs (focus would leave it); the store ignores
            // a second press until the first is answered.
            .secondaryActionButtonStyle()
            .accessibilityHint(subscribed ? "Unsubscribes from this channel" : "Subscribes to this channel")
            .accessibilityIdentifier(AccessibilityID.channelSubscribeButton)
        }
    }

    /// The channel art, out to the screen's edges; it fades into the page below.
    private func channelBanner(_ url: URL) -> some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.clear
        }
        .frame(height: 360)
        .frame(maxWidth: .infinity)
        .clipped()
        .fadesIntoPage(fadeStart: 0.6)
        .padding(.horizontal, -TVHomeRowView.horizontalInset)
        .accessibilityHidden(true)
    }

    private func toggleFollow(_ channel: Channel) async {
        if isFollowedLocally {
            await localSubscriptions.unfollow(channelId: channel.id)
            isFollowedLocally = false
        } else {
            let local = LocalChannel(
                id: channel.id,
                title: channel.title,
                thumbnailURL: channel.thumbnailURL
            )
            await localSubscriptions.follow(local)
            isFollowedLocally = true
        }
    }
}
