import Foundation
import Testing

@testable import SmartTubeTV

@Suite("TV sign-in identities")
struct TVSignInIdentityTests {

    @Test("Samsung first by default, Cobalt as the second request")
    func defaultOrder() {
        #expect(TVSignInIdentity.order(preferring: .samsung) == [.samsung, .downgraded])
    }

    @Test("The identity that last got formats is asked first")
    func preferredFirst() {
        #expect(TVSignInIdentity.order(preferring: .downgraded) == [.downgraded, .samsung])
    }

    @Test("Each identity solves with the player script build its timestamp belongs to")
    func playerVariants() {
        #expect(TVSignInIdentity.samsung.playerVariant == .main)
        #expect(TVSignInIdentity.downgraded.playerVariant == .tcl)
    }

    @Test("Each identity asks its own client")
    func requestsItsClient() async throws {
        let api = FakePlaybackAPI()
        await api.answer(.tvSignIn, with: .success(PlaybackFixtures.streamlessInfo("v", from: "Samsung")))
        await api.answer(.tvDowngraded, with: .success(PlaybackFixtures.streamlessInfo("v", from: "Cobalt")))
        for identity in TVSignInIdentity.allCases {
            let info = try await api.fetchPlayerInfo(videoId: "v", client: identity.client(signatureTimestamp: 0))
            #expect(info.video.title == identity.rawValue)
        }
        #expect(await api.requests == ["TVSignIn v", "TVDowngraded v"])
    }

    @Test("The files checked are those of the codec the device plays", arguments: [true, false])
    @MainActor
    func checkedFiles(decodesAV1: Bool) throws {
        let av1 = ScriptedMedia.video(
            2160, codec: "video/mp4; codecs=\"av01.0.12M.08\"", url: try ScriptedMedia.remote("av1"))
        let vp9 = ScriptedMedia.video(2160, codec: "video/webm; codecs=\"vp9\"", url: try ScriptedMedia.remote("vp9"))
        let info = try ScriptedMedia.answer("v", formats: [av1, vp9]).get()
        let checked = PlaybackViewModel.checkedLadder(of: info, decodesAV1: decodesAV1)
        #expect(checked.map(\.url) == [decodesAV1 ? av1.url : vp9.url])
    }

    @Test("An identity that was already asked for the video isn't asked again")
    func withoutTheFailedOne() {
        #expect(TVSignInIdentity.order(preferring: .samsung, without: .samsung) == [.downgraded])
        #expect(TVSignInIdentity.order(preferring: .downgraded, without: .downgraded) == [.samsung])
    }
}
