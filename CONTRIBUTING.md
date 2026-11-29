# Contributing to SmartTube for Apple TV

Thanks for helping. This project targets **tvOS only**. Pull requests go to
[Lacrowx/smarttube-tvos](https://github.com/Lacrowx/smarttube-tvos), not to the upstream SmartTubeIOS
repository.

## Before you start

- For anything bigger than a small fix, open an issue first so we can agree on the approach.
- Bugs: use the bug report template and include a Stats for Nerds screenshot for playback issues
  (press and hold Select in the player).
- The iOS, iPadOS and macOS code inherited from upstream is unsupported. Please don't send
  features for it. Fixes that keep it compiling are fine.

## Setup

```bash
git clone https://github.com/Lacrowx/smarttube-tvos
cd smarttube-tvos
open SmartTube.xcworkspace
```

Use the **SmartTube tvOS** scheme on an Apple TV simulator. Install [`just`](https://github.com/casey/just),
`swift-format` (ships with Xcode) and [SwiftLint](https://github.com/realm/SwiftLint). Run `just`
to list the commands.

## Making a change

1. Branch from `main`.
2. Follow [AGENTS.md](AGENTS.md): Swift 6 strict concurrency, `@MainActor @Observable` view
   models, `os.Logger` instead of `print`, and no hand edits to `project.pbxproj` (change the
   project in Xcode).
3. Add or update tests. Unit tests use Swift Testing with no live network
   ([docs/how-to/run-tests.md](docs/how-to/run-tests.md)).
4. Run `just ci` (secrets check, format check, lint, unit tests) and `just build-tvos`.
5. Write commits in [Conventional Commits](https://www.conventionalcommits.org) style, for example
   `fix(player): keep the selected caption track (#42)`.
6. Open a pull request and fill in the template.

Never commit your signing team or bundle ID change in `project.pbxproj`, or any file with
credentials.

## License

By contributing you agree that your contribution is licensed under the
[GPL-3.0](LICENSE), like the rest of the project.
