import Foundation
import JavaScriptCore
import SmartTubeCore
import os

private let solverLog = Logger(subsystem: appSubsystem, category: "NChallenge")

// MARK: - YouTubePlayerScript

/// YouTube's player script (`base.js`) for one player version.
///
/// Send its `signatureTimestamp` with the `/player` request so the `n` values in the returned
/// stream URLs belong to this script. Observed on the CDN: segments with a solved `n` still
/// answer 403 for about the first 1.5 s after the `/player` response, then 200.
struct YouTubePlayerScript: Sendable {
    let version: String
    let signatureTimestamp: Int
    let source: String

    /// Mobile Safari, so youtube.com serves its regular page with the player script's path.
    private static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 "
        + "(KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"

    /// Fetches the player version currently served on youtube.com and its script.
    static func fetchCurrent(session: URLSession = .shared) async throws -> YouTubePlayerScript {
        guard let home = URL(string: "https://www.youtube.com/") else { throw URLError(.badURL) }
        var request = URLRequest(url: home)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (homeData, _) = try await session.data(for: request)
        let html = String(bytes: homeData, encoding: .utf8) ?? ""
        guard let version = firstMatch(#"/s/player/([a-f0-9]{8})/"#, in: html),
            let scriptURL = URL(
                string: "https://www.youtube.com/s/player/\(version)/player_es6.vflset/en_US/base.js")
        else { throw URLError(.cannotParseResponse) }
        let (scriptData, _) = try await session.data(from: scriptURL)
        guard let source = String(bytes: scriptData, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        guard let sts = firstMatch(#"signatureTimestamp:(\d+)"#, in: source).flatMap(Int.init) else {
            throw URLError(.cannotParseResponse)
        }
        solverLog.notice("player \(version, privacy: .public) sts=\(sts) (\(scriptData.count) bytes)")
        return YouTubePlayerScript(version: version, signatureTimestamp: sts, source: source)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}

// MARK: - NChallengeSolverWarmUp

/// Starts the solver's warm-up from the app. Only the TV sign-in stream routes solve `n`, so it
/// only runs when there is a sign-in.
public enum NChallengeSolverWarmUp {
    public static func start() {
        Task(priority: .utility) { await NChallengeSolver.shared.warmUp() }
    }
}

// MARK: - NChallengeSolver

/// Solves YouTube's `n` challenges with yt-dlp's EJS solver (the bundled
/// `yt.solver.lib.min.js` and `yt.solver.core.min.js`) in JavaScriptCore, so it runs on every
/// platform, tvOS included. The first call for a player version parses the script (~1.5 s);
/// later calls reuse the preprocessed player.
actor NChallengeSolver {

    enum SolverError: Error {
        case scriptsMissing
        case javaScript(String)
    }

    static let shared = NChallengeSolver()

    private var context: JSContext?
    private var preparedVersion: String?
    /// Solutions by challenge kind ("n" or "sig"), then challenge.
    private var solved: [String: [String: String]] = [:]
    private var player: (script: YouTubePlayerScript, fetched: Date)?
    /// The fetch in flight, so a video that starts during the warm-up waits for it instead of
    /// fetching the script a second time.
    private var playerFetch: Task<YouTubePlayerScript, any Error>?
    private static let playerLifetime: TimeInterval = 3600

    /// The current player script, fetched at most once an hour.
    func currentPlayer() async throws -> YouTubePlayerScript {
        if let player, Date().timeIntervalSince(player.fetched) < Self.playerLifetime {
            return player.script
        }
        if let playerFetch { return try await playerFetch.value }
        let fetch = Task { try await YouTubePlayerScript.fetchCurrent() }
        playerFetch = fetch
        defer { playerFetch = nil }
        let script = try await fetch.value
        player = (script, Date())
        return script
    }

    /// Fetches the current player script and preprocesses it, so the first video that needs
    /// its `n` solved doesn't wait for that (a script download and ~1.5 s of parsing). A no-op
    /// while the prepared script is less than an hour old. As SmartTube for Android warms up
    /// its JS challenge runtime.
    func warmUp() async {
        let started = Date()
        do {
            let player = try await currentPlayer()
            guard preparedVersion != player.version else { return }
            _ = try solve([], player: player)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            solverLog.notice("warm-up: player \(player.version, privacy: .public) ready in \(ms) ms")
        } catch {
            solverLog.error("warm-up failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Returns `challenge → solution` for each `n` challenge.
    /// Solves `n` challenges (`kind` "n") or scrambled signatures (`kind` "sig") for `player`.
    func solve(_ challenges: [String], kind: String = "n", player: YouTubePlayerScript) throws -> [String: String] {
        let context = try loadedContext()
        if preparedVersion != player.version {
            solved = [:]
            context.setObject(player.source, forKeyedSubscript: "__stPlayer" as NSString)
            let prepared = try run(
                "jsc({type:'player',player:__stPlayer,output_preprocessed:true,requests:[]}).preprocessed_player",
                in: context)
            context.setObject(prepared, forKeyedSubscript: "__stPrepared" as NSString)
            context.evaluateScript("delete globalThis.__stPlayer")
            preparedVersion = player.version
        }
        let missing = challenges.filter { solved[kind]?[$0] == nil }
        if !missing.isEmpty {
            context.setObject(missing, forKeyedSubscript: "__stChallenges" as NSString)
            context.setObject(kind, forKeyedSubscript: "__stKind" as NSString)
            let json = try run(
                "JSON.stringify(jsc({type:'preprocessed',preprocessed_player:__stPrepared,"
                    + "requests:[{type:__stKind,challenges:__stChallenges}]}))",
                in: context)
            for (challenge, solution) in try Self.solutions(fromJSON: json) {
                solved[kind, default: [:]][challenge] = solution
            }
        }
        return challenges.reduce(into: [:]) { result, challenge in
            result[challenge] = solved[kind]?[challenge]
        }
    }

    private func loadedContext() throws -> JSContext {
        if let context { return context }
        guard let solver = EJSSolverScripts.bundled(), let context = JSContext() else {
            throw SolverError.scriptsMissing
        }
        context.evaluateScript(solver)
        if let exception = context.exception { throw SolverError.javaScript(exception.toString()) }
        self.context = context
        return context
    }

    private func run(_ script: String, in context: JSContext) throws -> String {
        context.exception = nil
        let value = context.evaluateScript(script)
        if let exception = context.exception { throw SolverError.javaScript(exception.toString()) }
        guard let value, !value.isUndefined, !value.isNull, let string = value.toString() else {
            throw SolverError.javaScript("no result")
        }
        return string
    }

    /// Parses the solver output `{"type":"result","responses":[{"type":"result","data":{…}}]}`.
    static func solutions(fromJSON json: String) throws -> [String: String] {
        guard let root = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            root["type"] as? String == "result",
            let responses = root["responses"] as? [[String: Any]]
        else { throw SolverError.javaScript("unexpected output: \(json.prefix(200))") }
        var result: [String: String] = [:]
        for response in responses {
            guard response["type"] as? String == "result", let data = response["data"] as? [String: String] else {
                throw SolverError.javaScript(String(describing: response["error"] ?? "error response"))
            }
            result.merge(data) { _, new in new }
        }
        return result
    }
}
