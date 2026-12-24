import AVFoundation
import Testing
import UIKit

@testable import SmartTubeCore
@testable import SmartTubeTV

// Every request the TV doesn't show yet leaves it black for seconds.

@Suite("What the TV is asked to show")
@MainActor
struct DisplayModeRequestsTests {
    @MainActor
    private final class Television {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        private(set) var requests = 0
        private(set) lazy var matcher = PlayerDisplayMatcher(
            appWindow: { [window] in window }, send: { [weak self] _, _ in self?.requests += 1 })

        func show(_ asset: AVAsset?, from view: NSObject) async {
            matcher.show(asset, in: window, from: ObjectIdentifier(view))
            await matcher.applyTask?.value
        }

        /// The app starts and opens, in `mode`.
        func start(in mode: AppSettings.TVDisplayMode) async {
            matcher.setMode(mode)
            await matcher.applyTask?.value
        }

        func becomeActive() async {
            matcher.sceneBecameActive()
            await matcher.applyTask?.value
        }
    }

    private let player = NSObject()

    @Test("An app that starts with a video asks for the video's mode alone")
    func startsWithVideo() async {
        let tv = Television()
        await tv.start(in: .hdr10SDRVideosInSDR)
        await tv.show(nil, from: player)
        await tv.becomeActive()
        #expect(tv.requests == 0)
        await tv.show(AVMutableComposition(), from: player)
        #expect(tv.requests == 1)
    }

    @Test("An app that starts with its menus asks for their mode once")
    func startsWithMenus() async {
        let tv = Television()
        await tv.start(in: .hdr10Always)
        #expect(tv.requests == 0)
        await tv.becomeActive()
        #expect(tv.requests == 1)
    }

    @Test("From one video to the next, the TV isn't asked for the menus' mode")
    func nextVideo() async {
        let tv = Television()
        await tv.start(in: .matchVideo)
        await tv.becomeActive()
        await tv.show(AVMutableComposition(), from: player)
        let before = tv.requests
        await tv.show(nil, from: player)
        #expect(tv.requests == before)
        await tv.show(AVMutableComposition(), from: player)
        #expect(tv.requests == before + 1)
    }

    @Test("Each video's mode is asked for, also when it gets the memory address of one that is gone")
    func addressIsReused() async {
        let tv = Television()
        await tv.start(in: .matchVideo)
        await tv.becomeActive()
        let before = tv.requests
        for _ in 0..<50 {
            await tv.show(AVMutableComposition(), from: player)
            await tv.show(nil, from: player)
        }
        #expect(tv.requests == before + 50)
    }
}
