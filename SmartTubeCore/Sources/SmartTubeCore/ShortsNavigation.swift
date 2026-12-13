import Foundation

/// Pure navigation logic for the Shorts player: which short Up or Down on the remote opens.
///
/// Separating this from the SwiftUI layer makes it fully unit-testable without
/// a running simulator or real Shorts content.
public enum ShortsNavigation {

    /// Returns the target index for a vertical move, or `nil` when it should be ignored
    /// (too horizontal, below the distance threshold, or already at a boundary).
    /// `ShortsPlayerView` passes ±100 for Up and Down on the remote.
    ///
    /// - Parameters:
    ///   - vertical:   The vertical distance (negative = up, positive = down).
    ///   - horizontal: The absolute horizontal distance.
    ///   - current:    The currently displayed short index (0-based).
    ///   - count:      Total number of shorts in the list.
    public static func targetIndex(
        vertical: Double,
        horizontal: Double,
        current: Int,
        count: Int
    ) -> Int? {
        // Ignore gestures that are not predominantly vertical.
        guard abs(vertical) > horizontal else { return nil }

        if vertical < -40 {
            // Up → advance to next short.
            let next = current + 1
            return next < count ? next : nil
        } else if vertical > 40 {
            // Down → go back to previous short.
            let prev = current - 1
            return prev >= 0 ? prev : nil
        }

        return nil
    }
}
