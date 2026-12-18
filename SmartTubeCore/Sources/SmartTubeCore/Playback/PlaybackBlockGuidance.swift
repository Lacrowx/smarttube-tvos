import Foundation

/// What the Apple TV tells the user when YouTube refuses playback on this network and the TV
/// sign-in didn't get the video playing. The message names the next step that is still open.
public enum PlaybackBlockGuidance {

    /// - Parameter signedIn: the TV is signed in with Google (device code).
    public static func message(signedIn: Bool) -> String {
        signedIn
            ? String(
                localized:
                    "YouTube is still blocking playback. Sign out and sign in again in Settings → Account, then open the video again."
            )
            : String(
                localized:
                    "YouTube is blocking playback on this network. Sign in with Google in Settings → Account, then open the video again."
            )
    }
}
