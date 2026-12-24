import Testing

@testable import SmartTubeCore
@testable import SmartTubeTV

@Suite("What the TV can play, also while its connection is set up again")
@MainActor
struct TVCapabilitiesTests {
    @MainActor
    private final class Reports {
        var hdr = true
        var sound = TVCapabilities.Sound(destination: .hdmi, channels: 32)
        var height: Int? = 2160
        private(set) lazy var capabilities = TVCapabilities(
            reportedHDR: { [unowned self] in hdr }, reportedSound: { [unowned self] in sound },
            reportedHeight: { [unowned self] in height })

        /// What tvOS reports while the TV switches its mode.
        func startSwitch(_ destination: TVCapabilities.Sound.Destination = .hdmi) {
            hdr = false
            sound = .init(destination: destination, channels: 2)
        }
    }

    @Test("A mode switch takes away neither HDR nor surround sound", arguments: [true, false])
    func duringSwitch(outputStays: Bool) {
        let reports = Reports()
        reports.capabilities.read()
        reports.startSwitch(outputStays ? .hdmi : .none)
        #expect(reports.capabilities.allowsHDR)
        #expect(reports.capabilities.audioChannels == 32)
    }

    @Test("An app started during a switch knows both once tvOS reports them")
    func startedDuringSwitch() {
        let reports = Reports()
        reports.startSwitch()
        #expect(!reports.capabilities.allowsHDR)
        #expect(reports.capabilities.audioChannels == 2)
        reports.hdr = true
        reports.sound.channels = 8
        #expect(reports.capabilities.allowsHDR)
        #expect(reports.capabilities.audioChannels == 8)
    }

    @Test("Headphones play what they can, not what the TV can")
    func headphones() {
        let reports = Reports()
        reports.capabilities.read()
        reports.sound = .init(destination: .elsewhere, channels: 2)
        #expect(reports.capabilities.audioChannels == 2)
    }

    @Test("After the app was left, another TV or setting counts")
    func forget() {
        let reports = Reports()
        reports.capabilities.read()
        reports.capabilities.forget()
        reports.startSwitch()
        #expect(!reports.capabilities.allowsHDR)
        #expect(reports.capabilities.audioChannels == 2)
    }

    @Test("The most lines reported count, and 4K while none are")
    func displayHeight() {
        let reports = Reports()
        reports.height = nil
        #expect(reports.capabilities.displayHeight == 2160)
        reports.height = 1080
        #expect(reports.capabilities.displayHeight == 1080)
        reports.height = 2160
        reports.capabilities.read()
        reports.height = 1080
        #expect(reports.capabilities.displayHeight == 2160)
        reports.capabilities.forget()
        #expect(reports.capabilities.displayHeight == 1080)
    }

    @Test("A stream is chosen by what the player's surroundings say about HDR", arguments: [true, false])
    func choice(hdr: Bool) {
        let vm = ScriptedPlayer(items: [], allowsHDR: hdr).vm
        #expect(vm.planConditions(for: vm.session).allowsHDR == hdr)
        #expect(
            vm.routeContext.hlsPolicy(of: .visionOS)
                == .resolve(source: .visionOS, isHLS: true, allowsVP9: false, allowsHDR: hdr))
        vm.close()
    }
}
