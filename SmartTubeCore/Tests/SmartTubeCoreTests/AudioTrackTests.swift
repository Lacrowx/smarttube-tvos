import Foundation
import Testing

@testable import SmartTubeCore

// MARK: - AudioTrackTests

@Suite("Audio Track")
struct AudioTrackTests {

    @Test("Init preserves all fields")
    func initPreservesFields() {
        let track = AudioTrack(id: "en", name: "English", languageCode: "en", isOriginal: true)
        #expect(track.id == "en")
        #expect(track.name == "English")
        #expect(track.languageCode == "en")
        #expect(track.isOriginal == true)
    }

    @Test("Tracks with same values are equal")
    func equalTracksAreEqual() {
        let a = AudioTrack(id: "en", name: "English", languageCode: "en", isOriginal: true)
        let b = AudioTrack(id: "en", name: "English", languageCode: "en", isOriginal: true)
        #expect(a == b)
    }

    @Test("Tracks with different id are not equal")
    func differentIdNotEqual() {
        let a = AudioTrack(id: "en", name: "English", languageCode: "en", isOriginal: true)
        let b = AudioTrack(id: "es", name: "Spanish", languageCode: "es", isOriginal: false)
        #expect(a != b)
    }

    @Test("AudioTrack can be inserted into a Set")
    func canBeStoredInSet() {
        let a = AudioTrack(id: "en", name: "English", languageCode: "en", isOriginal: true)
        let b = AudioTrack(id: "es", name: "Spanish", languageCode: "es", isOriginal: false)
        let set: Set<AudioTrack> = [a, b, a]
        #expect(set.count == 2)
    }

    @Test("Non-original track stores isOriginal false")
    func nonOriginalTrack() {
        let track = AudioTrack(id: "fr", name: "French", languageCode: "fr", isOriginal: false)
        #expect(!track.isOriginal)
    }
}
