import SmartTubeCore
import SwiftUI

// tvOS parts of SettingsView: the category screens and the GitHub QR sheet.

// MARK: - GitHubQRView (tvOS)

struct GitHubQRView: View {
    @Environment(\.dismiss) private var dismiss

    private let githubURL = ProjectLinks.page

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.85).ignoresSafeArea()

            VStack(spacing: 32) {
                VStack(spacing: 12) {
                    Image(systemName: AppSymbol.sourceCode)
                        .font(.system(size: 56))
                        .foregroundStyle(.white)

                    Text("SmartTube on GitHub")
                        .font(.largeTitle).fontWeight(.bold)

                    Text("Scan the QR code with your phone to view the project on GitHub.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                QRCodeView(content: githubURL)
                    .frame(width: 280, height: 280)
                    .padding(16)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 20))

                Text(githubURL)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .padding(60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Label("Close", systemImage: AppSymbol.xmark)
                    .font(.headline)
            }
            .padding(40)
        }
    }
}

// MARK: - SettingsRoute

/// The pages the Settings stack can push, so Back in the tab bar can close them
/// (`MainTVTabView.closeTopPage`).
enum SettingsRoute: Hashable {
    case category(SettingsView.TVCategory)
    case homeRows
    case channelSwitcher
    case blockedChannels
    case excludedChannels
}

// MARK: - tvOS: categories

extension SettingsView {
    /// The top level of tvOS Settings; each category opens its own page.
    enum TVCategory: String, CaseIterable, Identifiable {
        case account, homeAndFeeds, player, sponsorBlock, interface, playbackCheck, about

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .account: return "Account"
            case .homeAndFeeds: return "Home & Feeds"
            case .player: return "Player"
            case .sponsorBlock: return "SponsorBlock & DeArrow"
            case .interface: return "Interface"
            case .playbackCheck: return "Playback Check"
            case .about: return "About"
            }
        }

        var symbol: String {
            switch self {
            case .account: return AppSymbol.personCircle
            case .homeAndFeeds: return AppSymbol.home
            case .player: return AppSymbol.tvPlay
            case .sponsorBlock: return AppSymbol.skipSegment
            case .interface: return AppSymbol.appearance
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
        HStack(spacing: 80) {
            VStack(spacing: 40) {
                Image(systemName: category.symbol)
                    .font(.system(size: 220, weight: .light))
                    .foregroundStyle(.secondary)
                VStack(spacing: 8) {
                    Text("Settings")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(category.title)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.settingsPageHeader)
            tvCategoryForm(category)
                .frame(maxWidth: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func tvCategoryForm(_ category: TVCategory) -> some View {
        Form {
            switch category {
            case .account:
                accountSection
                parentalControlsSection
            case .homeAndFeeds:
                Section {
                    homeRowsLink
                    feedRows
                }
                generalSection
            case .player:
                playerSection
            case .sponsorBlock:
                sponsorBlockSection
                deArrowSection
            case .interface:
                Section {
                    appearanceRows
                }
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
    var homeRowsLink: some View {
        NavigationLink("Home Rows", value: SettingsRoute.homeRows)
            .accessibilityIdentifier(AccessibilityID.settingsHomeRowsLink)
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
