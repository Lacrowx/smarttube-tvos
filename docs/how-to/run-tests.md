> status: current (2026-09-11)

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

16 GB Mac Mini. Each simulator clone adds ~500–750 MB RAM (copy-on-write). **3 workers is the
ceiling** — 5 stalls clone boot indefinitely with no output. `justfile` hardcodes 3; don't raise
it without more RAM.

## Commands

- `just test-unit` — Swift Testing unit tests: `just test-core` (SmartTubeCore on the Mac, no simulator),
  then `just test-tv` (SmartTubeTV on the tvOS Simulator).
- `just test-ui` — tvOS UI tests (`SmartTubeTVUITests`), 3 parallel workers.
- `just test-ui-one <SmartTubeTVUITests/Suite/testMethod>` — a single UI test.
- Device/app log capture during a test run: `docs/how-to/device-logs.md`.
