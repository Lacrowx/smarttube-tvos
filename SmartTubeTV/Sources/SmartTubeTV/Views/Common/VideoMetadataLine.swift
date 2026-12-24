import SmartTubeCore
import SwiftUI

/// A video's details in one line, such as its views and age, after its 4K or 8K badge.
struct VideoMetadataLine: View {
    let video: Video
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            if let badge = video.resolutionBadge {
                // No vertical padding: a card with a badge stays as tall as one without.
                Text(verbatim: badge)  // verbatim: the same in every language
                    .fontWeight(.semibold)
                    .padding(.horizontal, 6)
                    .background(.quaternary, in: .rect(cornerRadius: 6))
            }
            Text(text)
        }
        .lineLimit(1)
    }
}
