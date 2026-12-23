# SmartTube for Apple TV — agent guide

Native Swift/SwiftUI YouTube client for tvOS (27+). The only supported app is the tvOS one
(scheme `SmartTube tvOS`). The iPhone/iPad/Mac app, its extensions and all iOS/macOS code paths were
removed (the app was last at tag `ios-app-final`); don't add any back.
Two local packages: `SmartTubeCore/` (Foundation-only models/API/stores and the feed view models; builds
for tvOS and, as the unit-test host, macOS) and `SmartTubeTV/` (SwiftUI views, the player's view models,
services; re-exports SmartTubeCore), plus the Xcode project `SmartTubeApp/` (tvOS app, its Top Shelf
extension `TopShelf` and its UI-test target `SmartTubeTVUITests`). Shared services (the one `InnerTubeAPI`,
auth, settings, the app-long view models) are built once in `AppServices` and reach views through the
environment; don't build another client.
Glossary: docs/glossary.md · Docs index: docs/README.md. Design docs, plans, specs and research are local only
(gitignored): never commit them or link to them from tracked files.

## Commands (always via `just`; run `just` to list)
- `just ci` — secrets check + doc links + format check + size and function caps + lint + unit tests. Run before every commit.
- `just build-tvos` — simulator build, no signing needed; Swift compiler warnings fail it. `just build-tvos-release` — same, Release.
- `just test-unit` — all unit tests (Swift Testing): `just test-core` (SmartTubeCore, `swift test` on the Mac)
  then `just test-tv` (SmartTubeTV, tvOS Simulator). Filters: `just test-unit-filter <Name>` (Core), `just test-tv-filter <Name>` (TV).
- `just test-ui` / `just test-ui-one <id>` — tvOS UI tests (live ones need a signed-in simulator; 3 workers max, see docs/how-to/run-tests.md).
- `just prove-red [commit]` — shows that a fix's new or changed unit tests fail without it and pass with it (working tree, or a commit).
- To run the app in the Simulator and look at a change: the `verify` skill (`.claude/skills/verify/SKILL.md`).
- `just format` — swift-format in place. `just lint` — SwiftLint against the committed baseline
  (`just lint-baseline` rewrites it and refuses to let it grow). `just size-caps` — Swift files max 400 lines, tests 600,
  unless `lint/size-caps.txt` gives a file its own cap; raise a cap only with a reason in the commit message.
  `just function-caps` — functions max 60 lines; the longer ones in `lint/function-caps.txt` may only shrink.

## Rules that differ from defaults
- Swift 6 strict concurrency everywhere. View models are `@MainActor @Observable`. No `ObservableObject`, `@Published`, Combine, `DispatchQueue`, completion handlers in new code: the codebase has fully moved off them, and `@Observable` works with SwiftUI's diffing without a Combine bridge.
- `SmartTubeCore` must stay Foundation-only (no SwiftUI/UIKit/AVFoundation/WebKit) so its tests keep running with `swift test` on the Mac, without a simulator. Put platform code in `SmartTubeTV`.
- One definition per constant/identifier/threshold. Accessibility identifiers come from `AccessibilityID`; SF Symbols from `AppSymbol`; playback timeouts from `PlaybackTuning`.
- Never nest `NavigationStack`s: SwiftUI doesn't support it, and push/pop and the remote's Back button go wrong.
- Never hand-edit `project.pbxproj` (a hook blocks it): there is no project generator to recreate a broken file. New Swift files under synchronized folders are picked up automatically; UI-test files must be added in Xcode.
- Tests: Swift Testing for unit tests; no `Task.sleep`, no live network, fakes at protocol seams. UI tests use `AccessibilityID` and `waitForExistence`, never `sleep`. Sleeps and network calls make tests slow and flaky, above all on the CI runner, which is about twice as slow as a local Mac.
- A failing test means the code is wrong until shown otherwise. Don't edit, loosen, skip or delete a test to make it pass: fix the code, or stop and say which test fails and why its expectation looks wrong. Expected values are literals or fixtures, never computed with the code under test. While a test fails, a Claude Code hook asks before any existing test file changes. A fix comes with a test that fails without it (`just prove-red`).
- A new setting in `AppSettings` also gets a `PhoneSetting`, so the phone page can change it, unless it has a reason to stay off the phone; `PhoneSettingsTests` lists those and fails on any other.
- Logging via `os.Logger` (subsystem `appSubsystem`; `AppLogger` in SmartTubeTV), never `print`: only the unified log can be collected from an Apple TV (docs/how-to/device-logs.md).
- Commits: Conventional Commits, e.g. `fix(player): …` (see `git log`); release notes are grouped by commit scope (`scripts/release-notes.sh`), and `scripts/hooks/commit-msg.sh` checks the subject.

## Gotchas
- The Simulator cannot decode VP9/AV1; assert stream *selection* in tests, not decoding.
- Authenticated InnerTube calls use the TVHTML5 client on youtubei.googleapis.com with a Bearer token and no API key; the WEB client rejects Bearer tokens. Never call `/oauth2/v3/userinfo` for account info (the TV OAuth client isn't Data-API-v3-enabled) — use `account/accounts_list` with the TVHTML5 context instead.
- More than 3 parallel simulator clones stall a 16 GB Mac; `just` hardcodes 3.
- What a load tries after what, and when it gives up, lives in `LoadStage`; what failed so far in `LoadFailures`.
- The playback fallback clients and their order live in `FallbackCascade`. Add a client as a `FallbackSource` case with its `profile` there, not as a new branch in `PlaybackViewModel+Fallback.swift`.
- The streams tried for an answer and their order live in `StreamPlan`. Add a way to play as a `StreamRoute` in its own file in `SmartTubeTV/.../Player/Routes/` plus a line in the plan; `prepare` changes nothing in the load or the player.

## Where things are
- Tests how-to: docs/how-to/run-tests.md · Device logs: docs/how-to/device-logs.md
