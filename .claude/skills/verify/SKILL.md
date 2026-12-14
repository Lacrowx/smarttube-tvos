---
name: verify
description: Run SmartTube in the tvOS Simulator and look at the result, to check a UI, navigation or player change end to end. Use before committing such a change, or to see what the app actually does.
---

# Verify a change in the tvOS Simulator

`run.sh` (in this folder) builds the app in Debug, installs it on the justfile's simulator and relaunches it.
Arguments go to the app. It takes about 35 s on a warm build.

- Look at the screen: `xcrun simctl io "<sim>" screenshot <file>.png`, then read the image. `<sim>` is
  `just --evaluate sim`.
- App logs: `xcrun simctl spawn "<sim>" log show --last 2m --style compact --predicate 'subsystem == "com.lacrowx.smarttube"'`.
  Read them after the fact rather than with `log stream`, which races the launch (docs/how-to/device-logs.md).
- Launch arguments (Debug builds only):
  - `--uitesting-deeplink-video=<id>` opens the player on that video, because nothing can press the remote in a scripted run.
  - `--debug-dump-playback` writes what AVPlayer reports about the current item, 25 s after the player opens, to
    `Library/Caches/playback-dump.txt` in the app's data container (`xcrun simctl get_app_container "<sim>" com.lacrowx.smarttube data`).
- To check a flow that needs the remote (focus, Back, menus), write or run a UI test: `just test-ui-one <id>`.

## Gotchas
- Mute playback with `player.isMuted = true` on `PlaybackViewModel.player` in a throwaway edit, and revert it before committing.
- The simulator can't decode VP9/AV1. A stream that fails there can still play on a real Apple TV, so check which stream
  was *selected* in the logs or the playback dump.
- Signed-out, the home screen shows a sign-in banner and no subscriptions. Signed-in flows need a signed-in simulator
  (docs/how-to/run-tests.md).
