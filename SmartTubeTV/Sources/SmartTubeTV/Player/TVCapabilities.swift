import AVFoundation

/// What the TV and its sound system play.
///
/// While the HDMI connection is set up again, tvOS reports a TV without HDR and with stereo sound, and still does
/// for a second after it says the mode switch is over. A video chosen by that would play in SDR and stereo to its
/// end. So the best of what was reported counts until the app is left: a TV's abilities change in the Apple TV's
/// settings, or with another TV.
@MainActor
final class TVCapabilities {
    /// Where the sound goes and how many channels it can have there.
    struct Sound {
        enum Destination { case hdmi, elsewhere, none }
        var destination: Destination
        var channels: Int
    }

    static let shared = TVCapabilities()

    private let reportedHDR: @MainActor () -> Bool
    private let reportedSound: @MainActor () -> Sound
    private var hasShownHDR = false
    private var mostHDMIChannels = 0

    init(
        reportedHDR: @escaping @MainActor () -> Bool = { AVPlayer.eligibleForHDRPlayback },
        reportedSound: @escaping @MainActor () -> Sound = { .ofSession }
    ) {
        self.reportedHDR = reportedHDR
        self.reportedSound = reportedSound
    }

    var allowsHDR: Bool {
        hasShownHDR = hasShownHDR || reportedHDR()
        return hasShownHDR
    }

    /// How many channels the output plays: more than two for a receiver or soundbar with surround
    /// sound, or headphones with Spatial Audio, which renders surround sound in them.
    var audioChannels: Int {
        let sound = reportedSound()
        switch sound.destination {
        case .elsewhere: return sound.channels
        case .none: return max(mostHDMIChannels, sound.channels)
        case .hdmi:
            mostHDMIChannels = max(mostHDMIChannels, sound.channels)
            return mostHDMIChannels
        }
    }

    /// Reads both now, so that they are known before the TV is asked for another mode.
    func read() { _ = (allowsHDR, audioChannels) }

    func forget() {
        hasShownHDR = false
        mostHDMIChannels = 0
    }
}

extension TVCapabilities.Sound {
    fileprivate static var ofSession: Self {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        let destination: Destination =
            outputs.isEmpty ? .none : outputs.contains { $0.portType == .HDMI } ? .hdmi : .elsewhere
        let spatial = outputs.contains(where: \.isSpatialAudioEnabled)
        return Self(destination: destination, channels: max(session.maximumOutputNumberOfChannels, spatial ? 8 : 2))
    }
}
