import Foundation

/// What the Apple TV tells the user when YouTube refuses playback on this network and neither
/// the TV sign-in nor a YouTube website sign-in sent from an iPhone got the video playing. The
/// message names the next step that is still open.
public enum PlaybackBlockGuidance {

    /// - Parameters:
    ///   - signedIn: the TV is signed in with Google (device code).
    ///   - hasWebSession: a YouTube website sign-in was sent to the TV.
    public static func message(signedIn: Bool, hasWebSession: Bool) -> String {
        switch (signedIn, hasWebSession) {
        case (false, _):
            return
                "YouTube is blocking playback on this network. Sign in with Google in Settings → Account, then open the video again."
        case (true, false):
            return
                "YouTube is still blocking playback. Sign out and sign in again in Settings → Account. If it still won't play, use Settings → Account → Use YouTube Website Sign-In from iPhone."
        case (true, true):
            return
                "YouTube is still blocking playback. Your website sign-in may have expired: in Settings → Account choose Sign Out of YouTube Website, send a new one from your iPhone, then open the video again."
        }
    }
}
