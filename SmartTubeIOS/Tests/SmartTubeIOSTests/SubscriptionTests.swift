import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Subscribe / unsubscribe
//
// Request shape (TVHTML5 client, Bearer token, no API key), the subscribed flag in a signed-in
// `/next` response, and SubscriptionStateStore's precedence, optimistic update and revert.

/// Records every request and answers `{}`.
private final class SubscriptionStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requests: [(request: URLRequest, body: Data?)] = []

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append((request, request.httpBody ?? readBodyStream()))
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private func readBodyStream() -> Data? {
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

@Suite("Subscribe / unsubscribe requests", .serialized)
struct SubscriptionRequestTests {

    private func makeAPI(token: String?) -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SubscriptionStubURLProtocol.self]
        return InnerTubeAPI(authToken: token, session: URLSession(configuration: config))
    }

    private func onlyRequest() throws -> (request: URLRequest, body: [String: Any]) {
        let recorded = SubscriptionStubURLProtocol.requests
        try #require(recorded.count == 1)
        let data = try #require(recorded[0].body)
        let json = try JSONSerialization.jsonObject(with: data)
        let body = try #require(json as? [String: Any])
        return (recorded[0].request, body)
    }

    @Test("subscribe posts channelIds with the TV client and the Bearer token, no API key")
    func subscribeRequest() async throws {
        SubscriptionStubURLProtocol.requests = []
        try await makeAPI(token: "fake-token").subscribe(channelId: "UCabc")

        let (request, body) = try onlyRequest()
        #expect(request.url?.host == "youtubei.googleapis.com")
        #expect(request.url?.path == "/youtubei/v1/subscription/subscribe")
        #expect(request.url?.query == nil)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-token")
        #expect(request.value(forHTTPHeaderField: "X-YouTube-Client-Name") == InnerTubeClients.TV.nameID)
        #expect(body["channelIds"] as? [String] == ["UCabc"])
        let client = (body["context"] as? [String: Any])?["client"] as? [String: Any]
        #expect(client?["clientName"] as? String == InnerTubeClients.TV.name)
    }

    @Test("unsubscribe posts to subscription/unsubscribe with the same body")
    func unsubscribeRequest() async throws {
        SubscriptionStubURLProtocol.requests = []
        try await makeAPI(token: "fake-token").unsubscribe(channelId: "UCxyz")

        let (request, body) = try onlyRequest()
        #expect(request.url?.path == "/youtubei/v1/subscription/unsubscribe")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fake-token")
        #expect(body["channelIds"] as? [String] == ["UCxyz"])
    }

    @Test("Signed out: no request, notAuthenticated")
    func signedOutThrows() async {
        SubscriptionStubURLProtocol.requests = []
        let api = makeAPI(token: nil)
        await #expect(throws: APIError.self) { try await api.subscribe(channelId: "UCabc") }
        await #expect(throws: APIError.self) { try await api.unsubscribe(channelId: "UCabc") }
        #expect(SubscriptionStubURLProtocol.requests.isEmpty)
    }
}

// MARK: - Parsing

@Suite("Subscribed flag in /next")
struct SubscribedParsingTests {

    /// The TV `/next` layout: the owner's subscribe button inside the video metadata.
    private func nextResponse(subscribed: Bool, channelId: String = "UCowner") -> [String: Any] {
        let button: [String: Any] = [
            "subscribeButtonRenderer": ["subscribed": subscribed, "channelId": channelId, "enabled": true]
        ]
        let owner: [String: Any] = ["videoOwnerRenderer": ["subscriptionButton": button]]
        let metadata: [String: Any] = ["videoMetadataRenderer": ["owner": owner]]
        return [
            "contents": [
                "singleColumnWatchNextResults": [
                    "results": ["results": ["contents": [["itemSectionRenderer": ["contents": [metadata]]]]]]
                ]
            ]
        ]
    }

    @Test("subscribeButtonRenderer.subscribed, true and false")
    func subscribeButton() {
        #expect(InnerTubeAPI.parseSubscribed(from: nextResponse(subscribed: true)) == true)
        #expect(InnerTubeAPI.parseSubscribed(from: nextResponse(subscribed: false)) == false)
    }

    @Test("A button naming another channel is skipped when the channel is given")
    func otherChannelSkipped() {
        let json = nextResponse(subscribed: true, channelId: "UCother")
        #expect(InnerTubeAPI.parseSubscribed(from: json, channelId: "UCowner") == nil)
        #expect(InnerTubeAPI.parseSubscribed(from: json, channelId: "UCother") == true)
    }

    @Test("The entity format's subscriptionStateEntity when there is no button")
    func entityFallback() {
        let json: [String: Any] = [
            "frameworkUpdates": [
                "entityBatchUpdate": [
                    "mutations": [
                        ["payload": ["subscriptionStateEntity": ["key": "abc", "subscribed": true]]]
                    ]
                ]
            ]
        ]
        #expect(InnerTubeAPI.parseSubscribed(from: json) == true)
    }

    @Test("Neither: unknown")
    func unknown() {
        #expect(InnerTubeAPI.parseSubscribed(from: ["contents": ["foo": "bar"]]) == nil)
        // Two buttons that disagree (another channel's is in the response too): no guess.
        let conflicting: [String: Any] = [
            "a": ["subscribeButtonRenderer": ["subscribed": true]],
            "b": ["subscribeButtonRenderer": ["subscribed": false]],
        ]
        #expect(InnerTubeAPI.parseSubscribed(from: conflicting) == nil)
    }

    @Test("NextInfo cached before isSubscribed existed still decodes")
    func nextInfoDecodesWithoutField() throws {
        let old = #"{"relatedVideos":[],"likeStatus":{"like":{}},"chapters":[]}"#
        let decoded = try JSONDecoder().decode(NextInfo.self, from: Data(old.utf8))
        #expect(decoded.isSubscribed == nil)
        #expect(decoded.likeStatus == .like)

        let withFlag = NextInfo(relatedVideos: [], likeStatus: .none, chapters: [], isSubscribed: true)
        let roundTrip = try JSONDecoder().decode(NextInfo.self, from: JSONEncoder().encode(withFlag))
        #expect(roundTrip.isSubscribed == true)
    }
}

// MARK: - SubscriptionStateStore

/// Collects the store's `.subscriptionsDidChange` posts (delivered synchronously on post).
private final class PostedChanges: @unchecked Sendable {
    var userInfos: [[AnyHashable: Any]] = []
}

@Suite("Subscription state store")
@MainActor
struct SubscriptionStateStoreTests {

    private struct Failure: Error {}

    private func makeStore() -> (SubscriptionStateStore, NotificationCenter) {
        let center = NotificationCenter()
        return (SubscriptionStateStore(notificationCenter: center), center)
    }

    @Test("Unknown until the list loads; then membership decides")
    func listMembership() async {
        let (store, _) = makeStore()
        let mock = MockInnerTubeAPI()
        mock.channelsResult = [Channel(id: "UCa", title: "A")]
        #expect(store.isSubscribed(to: "UCa") == nil)

        await store.loadListIfNeeded(api: mock)
        await store.loadListIfNeeded(api: mock)
        #expect(store.isSubscribed(to: "UCa") == true)
        #expect(store.isSubscribed(to: "UCb") == false)
        #expect(mock.calls.filter { $0.method == "fetchSubscribedChannels" }.count == 1)
    }

    @Test("A failed list load shows not subscribed, and the next call retries")
    func listFailure() async {
        let (store, _) = makeStore()
        let mock = MockInnerTubeAPI()
        mock.errorToThrow = Failure()
        await store.loadListIfNeeded(api: mock)
        #expect(store.isSubscribed(to: "UCa") == false)

        mock.errorToThrow = nil
        mock.channelsResult = [Channel(id: "UCa", title: "A")]
        await store.loadListIfNeeded(api: mock)
        #expect(store.isSubscribed(to: "UCa") == true)
    }

    @Test("What /next reported beats the list; a change made in the app beats both")
    func precedence() async {
        let (store, _) = makeStore()
        let mock = MockInnerTubeAPI()
        store.updateList(channelIds: ["UCa"])
        #expect(store.isSubscribed(to: "UCa", reported: false) == false)

        await store.setSubscribed(false, channelId: "UCb", api: mock)
        #expect(store.isSubscribed(to: "UCb", reported: true) == false)
    }

    @Test("Shown at once, before YouTube answers; then posted to the feeds")
    func optimisticThenPosted() async {
        let (store, center) = makeStore()
        let mock = MockInnerTubeAPI()
        let (gate, open) = AsyncStream<Void>.makeStream()
        mock.subscriptionGate = {
            for await _ in gate { break }
        }
        let posted = PostedChanges()
        let observer = center.addObserver(forName: .subscriptionsDidChange, object: nil, queue: nil) { note in
            posted.userInfos.append(note.userInfo ?? [:])
        }
        defer { center.removeObserver(observer) }
        store.updateList(channelIds: [])

        let request = Task { await store.setSubscribed(true, channelId: "UCa", api: mock) }
        for _ in 0..<5_000 where !mock.calls.contains(where: { $0.method == "subscribe" }) { await Task.yield() }
        #expect(store.isSubscribed(to: "UCa") == true)
        #expect(store.pending.contains("UCa"))
        #expect(posted.userInfos.isEmpty)
        // A second press while the first is in flight is ignored.
        #expect(await store.setSubscribed(false, channelId: "UCa", api: mock) == false)

        open.yield()
        #expect(await request.value == true)
        #expect(store.isSubscribed(to: "UCa") == true)
        #expect(store.listedChannelIds?.contains("UCa") == true)
        #expect(store.pending.isEmpty)
        #expect(posted.userInfos.count == 1)
        #expect(posted.userInfos.first?["channelId"] as? String == "UCa")
        #expect(posted.userInfos.first?["subscribed"] as? Bool == true)
        #expect(mock.calls.filter { $0.method == "subscribe" || $0.method == "unsubscribe" }.count == 1)
    }

    @Test("A failed request reverts to what was shown before, and posts nothing")
    func failureReverts() async {
        let (store, center) = makeStore()
        let mock = MockInnerTubeAPI()
        mock.subscriptionError = Failure()
        let posted = PostedChanges()
        let observer = center.addObserver(forName: .subscriptionsDidChange, object: nil, queue: nil) { note in
            posted.userInfos.append(note.userInfo ?? [:])
        }
        defer { center.removeObserver(observer) }
        store.updateList(channelIds: ["UCa"])

        let succeeded = await store.toggle(channelId: "UCa", api: mock)
        #expect(succeeded == false)
        #expect(mock.calls.last == MockInnerTubeAPI.Call(method: "unsubscribe", args: ["UCa"]))
        #expect(store.isSubscribed(to: "UCa") == true)
        #expect(store.localChanges.isEmpty)
        #expect(store.pending.isEmpty)
        #expect(posted.userInfos.isEmpty)
    }

    @Test("Toggle flips what /next reported when the list doesn't know")
    func toggleUsesReported() async {
        let (store, _) = makeStore()
        let mock = MockInnerTubeAPI()
        await store.toggle(channelId: "UCa", reported: true, api: mock)
        #expect(mock.calls.last == MockInnerTubeAPI.Call(method: "unsubscribe", args: ["UCa"]))
        #expect(store.isSubscribed(to: "UCa", reported: true) == false)
    }

    @Test("Reset forgets the list and the changes (another account)")
    func reset() async {
        let (store, _) = makeStore()
        let mock = MockInnerTubeAPI()
        store.updateList(channelIds: ["UCa"])
        await store.setSubscribed(true, channelId: "UCb", api: mock)
        store.reset()
        #expect(store.listedChannelIds == nil)
        #expect(store.localChanges.isEmpty)
        #expect(store.isSubscribed(to: "UCa") == nil)
    }
}

// MARK: - Lists and feeds after a change

@Suite("Lists and feeds follow a subscription change")
@MainActor
struct SubscriptionChangeFeedTests {

    private func video(_ id: String, channel: String) -> Video {
        Video(id: id, title: id, channelTitle: channel, channelId: channel)
    }

    /// The mock answers at once, so yielding lets the view models' tasks finish.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<5000 where !condition() { await Task.yield() }
    }

    @Test("Library Channels: an unsubscribed channel leaves, a subscribed one is added on top")
    func channelsList() async {
        let mock = MockInnerTubeAPI()
        mock.channelsResult = [Channel(id: "UCa", title: "A"), Channel(id: "UCb", title: "B")]
        let store = SubscriptionStateStore(notificationCenter: NotificationCenter())
        let section = BrowseSection(id: "channels", title: "Channels", type: .channels)
        let vm = BrowseViewModel(api: mock, initialSection: section, subscriptionState: store)
        await vm.updateAuthToken("fake-token")
        await settle(until: { vm.subscribedChannels.count == 2 })
        // The Channels tab's list also answers the store.
        #expect(store.isSubscribed(to: "UCb") == true)

        vm.applySubscriptionChange(channelId: "UCa", subscribed: false, channel: nil)
        #expect(vm.subscribedChannels.map(\.id) == ["UCb"])
        vm.applySubscriptionChange(channelId: "UCc", subscribed: true, channel: Channel(id: "UCc", title: "C"))
        #expect(vm.subscribedChannels.map(\.id) == ["UCc", "UCb"])
        #expect(vm.subscribedChannels.first?.isSubscribed == true)
    }

    @Test("Subscriptions feed: an unsubscribed channel's videos leave")
    func subscriptionsFeed() async {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: [video("v1", channel: "UCa"), video("v2", channel: "UCb")])
        let section = BrowseSection(id: "subscriptions", title: "Subscriptions", type: .subscriptions)
        let vm = BrowseViewModel(
            api: mock, initialSection: section,
            subscriptionState: SubscriptionStateStore(notificationCenter: NotificationCenter()))
        await vm.updateAuthToken("fake-token")
        await settle(until: { vm.videoGroups.first?.videos.count == 2 })

        vm.applySubscriptionChange(channelId: "UCa", subscribed: false, channel: nil)
        #expect(vm.videoGroups.first?.videos.map(\.id) == ["v2"])
    }

    @Test("Signing out forgets what the account subscribes to")
    func signOutResets() async {
        let store = SubscriptionStateStore(notificationCenter: NotificationCenter())
        let vm = BrowseViewModel(api: MockInnerTubeAPI(), subscriptionState: store)
        await vm.updateAuthToken("fake-token")
        store.updateList(channelIds: ["UCa"])
        await vm.updateAuthToken(nil)
        #expect(store.listedChannelIds == nil)
    }

    @Test("tvOS Home: unsubscribing drops the channel's videos, subscribing fetches the row again")
    func tvHome() async {
        let mock = MockInnerTubeAPI()
        mock.subscriptionsResult = VideoGroup(
            title: "Subs", videos: (1...4).map { video("a\($0)", channel: "UCa") } + [video("b1", channel: "UCb")])
        let vm = TVHomeFeedViewModel(api: mock, localHistory: { [] })
        defer { vm.cancel() }
        await vm.updateAuthToken("token")
        // Featured takes some subscriptions videos too: look at everything Home shows.
        let shown = { vm.feed.featured.map(\.video.id) + vm.feed.rows.flatMap(\.videos).map(\.id) }
        await settle(until: { shown().contains("b1") })

        vm.applySubscriptionChange(channelId: "UCb", subscribed: false)
        #expect(!shown().contains("b1"))

        let fetches = mock.calls.filter { $0.method == "fetchSubscriptions" }.count
        mock.subscriptionsResult.videos.append(video("c1", channel: "UCc"))
        vm.applySubscriptionChange(channelId: "UCc", subscribed: true)
        await settle(until: { shown().contains("c1") })
        #expect(mock.calls.filter { $0.method == "fetchSubscriptions" }.count == fetches + 1)
    }
}
