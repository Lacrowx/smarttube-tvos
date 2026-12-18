import SwiftUI

// MARK: - ArtworkPlaceholder

/// What shows where a thumbnail, avatar or artwork hasn't loaded (or has none): the system
/// fill, with an optional symbol or spinner. One definition, so every empty picture matches.
struct ArtworkPlaceholder: View {
    var symbol: String?
    var isLoading = false

    var body: some View {
        Rectangle()
            .fill(.fill.tertiary)
            .overlay {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.secondary)
                } else if isLoading {
                    ProgressView()
                }
            }
    }
}

// MARK: - AvatarImage

/// A person's or channel's picture in a circle, with the placeholder until it loads.
struct AvatarImage: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Circle()
                    .fill(.fill.tertiary)
                    .overlay {
                        Image(systemName: AppSymbol.personFill)
                            .font(.system(size: size * 0.45))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

// MARK: - Artwork that runs into the page

extension View {
    /// Artwork that runs into the page instead of stopping at a hard edge: it fades out toward
    /// the bottom, from `fadeStart` (a fraction of its height) down. With `leadingOpacity`
    /// below 1 it also fades toward the leading edge, where text sits over it. The page's own
    /// background shows through, so the text stays legible in both themes without shading
    /// painted over the picture.
    func fadesIntoPage(fadeStart: CGFloat = 0.45, leadingOpacity: Double = 1) -> some View {
        mask {
            LinearGradient(
                stops: [.init(color: .white, location: fadeStart), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .mask {
            LinearGradient(
                colors: [.white.opacity(leadingOpacity), .white], startPoint: .leading, endPoint: .center)
        }
    }
}
