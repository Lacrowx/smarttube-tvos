import SmartTubeCore
import SwiftUI

private let pickerLog = AppLogger(category: "PlaylistPicker")

// MARK: - PlaylistPickerSheet (#8 — move/copy videos between playlists)
//
// Presented from VideoCardView's "Copy to Playlist" / "Move to Playlist" context menu
// actions, and from the tvOS player's "Save to Playlist…" (`close` set). Lists the user's
// playlists (fetched live — there's no local cache of them), lets them pick a destination,
// and performs the add (copy, save) or add+remove (move).

struct PlaylistPickerSheet: View {
    let mode: PlaylistActions.Mode
    let video: Video
    /// The playlist this card is currently being browsed from, if any. Excluded from the
    /// destination list (copying/moving a video into the playlist it's already in is a no-op),
    /// and required (along with the video's entry token) for `.move` to know what to remove from.
    let sourcePlaylistId: String?
    let api: any InnerTubeAPIProtocol
    let onFinished: (PlaylistActions.Outcome) -> Void
    /// Closes the picker when it isn't a SwiftUI sheet (the player presents it from UIKit,
    /// where `dismiss` can't reach it). Back closes it too.
    var close: (@MainActor () -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [PlaylistInfo] = []
    @State private var isLoading = true
    @State private var loadErrorMessage: String?
    @FocusState private var focusedPlaylist: PlaylistInfo.ID?

    var body: some View {
        VStack(spacing: 30) {
            Text(title)
                .font(.title3)
                .multilineTextAlignment(.center)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Also what the remote can focus while the playlists load.
            Button("Cancel") { finish() }
        }
        .padding(50)
        // A sheet is as large as its content, which would be the spinner first.
        .frame(width: 1000, height: 840)
        .onExitCommand(perform: close == nil ? nil : { finish() })
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if isLoading {
            ProgressView()
        } else if let loadErrorMessage {
            LoadFailedView(title: "Could Not Load Playlists", reason: loadErrorMessage) {
                Task { await load() }
            }
        } else if playlists.isEmpty {
            EmptyStateView(symbol: AppSymbol.playlistEmpty, title: "No Playlists")
        } else {
            List(playlists) { playlist in
                Button {
                    select(playlist)
                } label: {
                    HStack {
                        Text(playlist.title)
                        Spacer()
                        if let count = playlist.videoCount {
                            Text("\(count)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isSubmitting)
                .focused($focusedPlaylist, equals: playlist.id)
            }
            .unclippedFocusedRows()
            // Room for a focused row, and an end before the title and Cancel.
            .padding(20)
            .clipped()
            .onAppear { focusedPlaylist = playlists.first?.id }
        }
    }

    private var title: String {
        switch mode {
        case .copy: String(localized: "Copy to Playlist")
        case .move: String(localized: "Move to Playlist")
        case .save: String(localized: "Save to Playlist")
        }
    }

    private func finish() {
        if let close {
            close()
        } else {
            dismiss()
        }
    }

    @State private var isSubmitting = false

    private func load() async {
        isLoading = true
        loadErrorMessage = nil
        do {
            var fetched = try await api.fetchUserPlaylists()
            if let sourcePlaylistId {
                fetched.removeAll { $0.id == sourcePlaylistId }
            }
            playlists = fetched
        } catch {
            pickerLog.error("playlists failed: \(error.localizedDescription)")
            loadErrorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func select(_ playlist: PlaylistInfo) {
        isSubmitting = true
        Task {
            onFinished(
                await PlaylistActions(api: api).add(video, to: playlist, mode: mode, source: sourcePlaylistId))
            finish()
        }
    }
}
