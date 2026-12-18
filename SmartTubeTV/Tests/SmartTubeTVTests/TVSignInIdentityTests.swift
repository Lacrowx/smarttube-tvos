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
}
