> status: current (2026-12-18)

# How to run tests

**When to use:** running unit or UI tests locally, or setting up a fresh simulator.

All commands are `just` recipes (run `just` from the repo root to list them). Don't use
`mcp_xcode_RunAllTests`/`mcp_xcode_RunSomeTests` or any other `mcp_xcode_*` tool to run tests.

## Target simulator

The UI tests run on a tvOS simulator. The default is set once in `justfile` (`sim`, currently
`Apple TV 4K (4th generation)`); override it with `SMARTTUBE_SIM` or `just sim="<name>" test-ui`.

### One-time simulator setup

Disable the crash dialog so a mid-test crash doesn't block subsequent tests (persists across
reboots, reset if the simulator is erased):

```bash
xcrun simctl boot "Apple TV 4K (4th generation)" 2>/dev/null; sleep 3
xcrun simctl spawn "Apple TV 4K (4th generation)" \
  defaults write com.apple.CrashReporter DialogType none
```

Verify: `xcrun simctl spawn "Apple TV 4K (4th generation)" defaults read com.apple.CrashReporter DialogType` should print `none`.

## Memory ceiling

Each simulator clone adds ~500–750 MB RAM (copy-on-write). On a 16 GB Mac **3 workers is the
ceiling** — 5 stall clone boot indefinitely with no output. `justfile` hardcodes 3; don't raise
it without more RAM.

## Commands

- `just test-unit` — Swift Testing unit tests: `just test-core` (SmartTubeCore on the Mac, no simulator),
  then `just test-tv` (SmartTubeTV on the tvOS Simulator).
- `just test-ui` — tvOS UI tests (`SmartTubeTVUITests`), 3 parallel workers.
- `just test-ui-one <SmartTubeTVUITests/Suite/testMethod>` — a single UI test.
- `just prove-red [commit]` — shows that a change's new or changed unit tests guard it (see below).
- Device/app log capture during a test run: `docs/how-to/device-logs.md`.

## When a test fails

A failing test means the code is wrong until shown otherwise: fix the code, not the test. The
test recipes remember the tests that failed in this checkout (`scripts/failing-tests.sh`, kept
in the git directory). While any are remembered, a Claude Code hook
(`scripts/hooks/ask-before-editing-failing-tests.sh`) asks before an existing test file changes,
and the prompt lists the failing tests. Allow the edit only when the test itself is wrong. A
passing full run clears the list: `just test-core`, `just test-tv`, `just test-unit` or
`just ci` for unit tests, `just test-ui` for UI tests. A filtered run only adds to it.

## Test a player route

`ScriptedPlayer` (`SmartTubeTV/Tests/SmartTubeTVTests/ScriptedPlayback.swift`) is a player whose surroundings the
test decides: what becomes of each item (ready, failed, never ready), which waits pass at once, what the stream
servers answer and which codecs the device decodes. `PlayerRoute` has the answers that lead `load()` to each of the
six routes. What they can't tell: whether AVPlayer really plays a stream.

`AppleTVModelTests` holds what each supported Apple TV model plays of a 4K video, on a TV with and without HDR. The
newest model decodes more than the others, so a change to the choice of stream can look right on it and cost the older
ones their 4K. Give a new model, codec or stream source its lines there.

## Show that a test guards the change

`just prove-red` takes the working tree's changes against `HEAD` (or, with a commit, that commit
against its parent). In a throwaway worktree it runs the changed unit test suites on the code
from before the change, then with the change. It passes when at least one test fails (or
crashes) without the change and all pass with it, and names new tests that already passed
without it. A crash counts only when the log names the test it happened in (SmartTubeCore runs
one test at a time for that); a run that ends before any test has a result, such as a build that
fails or a simulator that doesn't start, shows nothing. When the tests don't build without the
change because they use something it adds, it can't show red: add that first, see the test
fail, then fix. UI tests are not checked.
