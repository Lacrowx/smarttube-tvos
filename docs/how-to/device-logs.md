> status: current (2026-12-13)

# How to capture device/app logs

**When to use:** debugging a test failure/skip, or investigating runtime behavior (quality
switches, network calls, stats snapshots) — anything where you need to see what the app actually
logged, not just whether an assertion passed.

## From a test run (simulator, deterministic)

`xcodebuild` does not write app `Logger` output to stdout. Use `-resultBundlePath` and extract with
`xcresulttool`:

```bash
RESULT=/tmp/smarttube-test-$(date +%s).xcresult
xcodebuild test \
  -workspace SmartTube.xcworkspace -scheme "SmartTube tvOS" \
  -destination "id=<SIMULATOR_UDID>" \  # see docs/how-to/run-tests.md#target-simulator
  -only-testing:SmartTubeTVUITests/<SuiteClass>/<testMethod> \
  -resultBundlePath "$RESULT" 2>&1 | tee /tmp/smarttube-test-xcodebuild.log

LOG_DIR=/tmp/smarttube-diag-$(date +%s)
xcrun xcresulttool export diagnostics --path "$RESULT" --output-path "$LOG_DIR"
APP_LOG=$(find "$LOG_DIR" -name "*smarttube*" -o -name "*com.void*" 2>/dev/null | grep -v "Runner\|UITests" | head -1)
wc -l "$APP_LOG"
```

**Do NOT use `log stream`** for this — it's unreliable (the simulator can be shut down before the
stream starts, timing races cause truncation). `-resultBundlePath` is atomic and reliable.

## From a physical device (live, manual reproduction)

For an **intermittent bug that scripted UI taps can't reproduce** after several attempts, live
manual reproduction with terminal log streaming is faster than more scripted attempts or fighting
Console.app's GUI (its process/message filter dropdown is unreliable to drive via clicks).

```bash
brew install libimobiledevice
idevice_id -l   # note: a DIFFERENT UDID format than `xcrun devicectl list devices` —
                 # devicectl's identifier does not work with idevicesyslog
idevicesyslog -u <idevice_id-format-UDID> > /tmp/capture.log 2>&1 &
# ask the user to reproduce the bug manually on the device, then:
pkill -f idevicesyslog
grep <relevant-tag> /tmp/capture.log
```

A cabled connection is more stable than wireless for repeated `xcodebuild test` runs against a
physical device.

## What a video's load did

Every load keeps a timeline: what it found cached, which client it asked, what it tried and how that ended.
Stats for Nerds shows the last steps, the playback dump (`--debug-dump-playback`, Debug builds) all of them,
and in the log `[load 12 · <video ID>]` marks every line of one load. In code, `logStep` adds a step.

## What YouTube answered

The app keeps a journal of its last 200 YouTube requests (`ResponseJournal`): endpoint, client, status,
size, duration and, for a video's requests, the load's number, the same one the log lines start with
(`[load 12 · <video ID>]`). The answer itself is kept when something was wrong with it (an HTTP error, an
`error` object, items the parser found none of, or cards it didn't understand), or for every request while **Settings → Playback Check
→ Record YouTube Answers** is on.

```bash
just pull-journal      # from the paired Apple TV (set SMARTTUBE_TV when there are several)
just pull-journal sim  # from the Simulator
```

It copies the journal to `~/DevTemp/smarttube/journal`, unpacks the answers and lists the requests. Sign-in
tokens are never in it, and session IDs, account names and IP addresses are removed, but the answers show
what was watched: keep them out of the repository.

To turn an answer the app got wrong into a test, make a fixture of it:

```bash
just fixture 42 subscriptions
```

It writes `SmartTubeCore/Tests/SmartTubeCoreTests/Fixtures/subscriptions.json`: the same structure with
made-up texts, IDs and links, and long lists cut to a few items of each kind. It prints the texts it kept
(counts, dates, words the parsers look for). Read those and the file before committing it, above all when
the answer was a signed-in one. `RecordedAnswerTests` shows how a test uses a fixture.

## `AGENT-POST-RUN-CHECK` marker

Tests that require log inspection after every run carry a structured comment block at the top of
their file (`// AGENT-POST-RUN-CHECK: ui-tests-with-logs`). When running such a test, always
extract the app log as above and check the reason for every skip before considering the task done.
