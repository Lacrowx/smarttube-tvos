import SmartTubeCore
import SwiftUI

// tvOS parts of SettingsView: the category screens and the GitHub QR sheet.

// MARK: - GitHubQRView (tvOS)

/// Back closes it.
struct GitHubQRView: View {
    private let githubURL = ProjectLinks.page

    var body: some View {
        VStack(spacing: 32) {
            VStack(spacing: 12) {
                Image(systemName: AppSymbol.sourceCode)
                    .font(.system(size: 56))

                Text("SmartTube on GitHub")
                    .font(.largeTitle).fontWeight(.bold)

                Text("Scan the QR code with your phone to view the project on GitHub.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            QRCodePlate(content: githubURL)

            Text(githubURL)
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .padding(60)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - SettingsRoute

/// The pages the Settings stack can push, so Back in the sidebar can close them
/// (`MainTVTabView.closeTopPage`).
enum SettingsRoute: Hashable {
    case category(SettingsView.TVCategory)
    case homeLayout
    case topShelf
    case addHomeRow(OwnRowKind)
    case editHomeRow(HomeRowSource)
    case sidebar
    case addSidebarEntry(OwnRowKind)
    case channelSwitcher
    case blockedChannels
    /// From the page of the category.
    case channelSettings(SettingsView.TVCategory)
    case choice(SettingsChoicePage)
}

// MARK: - tvOS: categories

extension SettingsView {
    /// The top level of tvOS Settings; each category opens its own page.
    enum TVCategory: String, CaseIterable, Identifiable {
        case account, feeds, player, sponsorBlock, interface, phone, playbackCheck, about

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .account: return "Account"
            case .feeds: return "Feeds"
            case .player: return "Player"
            case .sponsorBlock: return "SponsorBlock & DeArrow"
            case .interface: return "Interface"
            case .phone: return "Phone"
            case .playbackCheck: return "Playback Check"
            case .about: return "About"
            }
        }

        var symbol: String {
            switch self {
            case .account: return AppSymbol.personCircle
            case .feeds: return AppSymbol.stackLayers
            case .player: return AppSymbol.tvPlay
            case .sponsorBlock: return AppSymbol.skipSegment
            case .interface: return AppSymbol.appearance
            case .phone: return AppSymbol.phone
            case .playbackCheck: return AppSymbol.playbackCheck
            case .about: return AppSymbol.info
            }
        }
    }

    /// Category list on the right; the focused category's symbol large on the left, like the
    /// system Settings app.
    var tvSettingsRoot: some View {
        HStack(spacing: 80) {
            Image(systemName: (focusedCategory ?? .account).symbol)
                .font(.system(size: 300, weight: .light))
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            List {
                ForEach(TVCategory.allCases) { category in
                    NavigationLink(value: SettingsRoute.category(category)) {
                        HStack(spacing: 24) {
                            Image(systemName: category.symbol)
                                .frame(width: 48)
                            Text(category.title)
                        }
                    }
                    .focused($focusedCategory, equals: category)
                    .accessibilityIdentifier(AccessibilityID.settingsCategory(category.rawValue))
                }
            }
            .unclippedFocusedRows()
            .frame(maxWidth: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    /// A category's page, laid out like the top level: the category's symbol and name on the
    /// left (where you are), its options on the right. Back (Menu) returns to the categories.
    func tvCategoryPage(_ category: TVCategory) -> some View {
        SettingsPageLayout(symbol: category.symbol, sample: sample(for: category)) {
            Text("Settings")
        } title: {
            Text(category.title)
        } content: {
            tvCategoryForm(category)
        }
        .environment(\.settingsCategory, category)
    }

    private func sample(for category: TVCategory) -> AnyView? {
        switch category {
        case .interface: AnyView(AppearanceSample())
        case .phone where store.settings.phonePageEnabled: AnyView(PhoneCode())
        default: nil
        }
    }

    private func tvCategoryForm(_ category: TVCategory) -> some View {
        Form {
            switch category {
            case .account:
                accountSection
                parentalControlsSection
            case .feeds:
                Section {
                    feedRows
                } footer: {
                    Text(
                        "Hide AI Channels leaves out the channels on AiSList, a community list of channels that publish AI-generated videos. Your subscriptions, and the channels and playlists you open, still show them."
                    )
                }
                moreResolutionBadgesSection
                generalSection
            case .player:
                playerSections
            case .sponsorBlock:
                sponsorBlockSection
                deArrowSection
            case .interface:
                Section {
                    homeLayoutLink
                    topShelfLink
                    sidebarLink
                    appearanceRows
                }
            case .phone:
                PhoneSettingsSections()
            case .playbackCheck:
                PlaybackCheckSections()
            case .about:
                TVUpdatesSection()
                aboutSection
            }
        }
        .unclippedFocusedRows()
    }

    /// tvOS Home is rows, not chips.
    var homeLayoutLink: some View {
        NavigationLink("Home Layout", value: SettingsRoute.homeLayout)
            .accessibilityIdentifier(AccessibilityID.settingsHomeLayoutLink)
    }

    private var topShelfLink: some View {
        NavigationLink("Top Shelf", value: SettingsRoute.topShelf)
            .accessibilityIdentifier(AccessibilityID.settingsTopShelfLink)
    }

    func channelSettingsLink(from category: TVCategory) -> some View {
        NavigationLink("Channel Settings", value: SettingsRoute.channelSettings(category))
            .accessibilityIdentifier(AccessibilityID.settingsChannelSettingsLink)
    }

    var sidebarLink: some View {
        NavigationLink("Sidebar", value: SettingsRoute.sidebar)
            .accessibilityIdentifier(AccessibilityID.settingsSidebarLink)
    }
}

// MARK: - SettingsPageLayout

/// A Settings page below the top level: on the left the page's symbol, where it is and its name;
/// on the right its rows. Back returns to the page before.
struct SettingsPageLayout<Caption: View, Title: View, Content: View>: View {
    let symbol: String?
    /// Takes the symbol's place: a drawing of what the page's settings change, or the phone page's QR code.
    var sample: AnyView?
    @ViewBuilder let caption: Caption
    @ViewBuilder let title: Title
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 80) {
            VStack(spacing: 40) {
                if let sample {
                    sample
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 220, weight: .light))
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 8) {
                    caption
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    title
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.settingsPageHeader)
            content
                .frame(maxWidth: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

extension SettingsPageLayout where Caption == Text {
    /// A page opened from a category's page.
    init(
        category: SettingsView.TVCategory?, sample: AnyView? = nil, @ViewBuilder title: () -> Title,
        @ViewBuilder content: () -> Content
    ) {
        self.init(symbol: category?.symbol, sample: sample) {
            Text(category?.title ?? "Settings")
        } title: {
            title()
        } content: {
            content()
        }
    }
}

/// Red while unfocused; the system's focused label colour on the white focus platter.
struct TVDestructiveRowLabel: View {
    let title: LocalizedStringKey
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        if isFocused {
            Text(title)
        } else {
            Text(title).foregroundStyle(.red)
        }
    }
}
