# SmartTube task runner. `just` lists recipes. Every recipe is safe to run from any cwd.
set shell := ["bash", "-euo", "pipefail", "-c"]

root      := justfile_directory()
workspace := root + "/SmartTube.xcworkspace"
core      := root + "/SmartTubeCore"
tv        := root + "/SmartTubeTV"
derived   := env_var_or_default("SMARTTUBE_DERIVED_DATA", env_var("HOME") + "/DevTemp/smarttube/derived-data/xcode")
# Single source of truth for the target simulator. Override: `just sim="Apple TV 4K (3rd generation)" test-ui`.
sim       := env_var_or_default("SMARTTUBE_SIM", "Apple TV 4K (4th generation)")
workers   := "3"   # more stall clone boot on a 16 GB Mac (docs/how-to/run-tests.md)

default:
    @just --list

# your own recipes, if any (gitignored)
import? 'local.just'

# --- quality gates ---------------------------------------------------------
format:
    xcrun swift-format format --in-place --recursive --configuration {{root}}/.swift-format {{core}}/Sources {{core}}/Tests {{tv}}/Sources {{tv}}/Tests {{root}}/SmartTubeApp/UITests "{{root}}/SmartTubeApp/SmartTube tvOS" {{root}}/SmartTubeApp/TopShelf

format-check:
    xcrun swift-format lint --strict --recursive --configuration {{root}}/.swift-format {{core}}/Sources {{core}}/Tests {{tv}}/Sources {{tv}}/Tests {{root}}/SmartTubeApp/UITests "{{root}}/SmartTubeApp/SmartTube tvOS" {{root}}/SmartTubeApp/TopShelf

lint:
    cd {{root}} && swiftlint lint --strict --baseline lint/swiftlint-baseline.json --config .swiftlint.yml

# rewrite lint/swiftlint-baseline.json (one entry per line); refuses to grow it unless ALLOW_BASELINE_GROWTH=1
lint-baseline:
    cd {{root}} && scripts/write-lint-baseline.sh

secrets-check:
    cd {{root}} && scripts/check-no-secrets.sh

doc-links:
    cd {{root}} && scripts/check-doc-links.sh

# Swift files: 400 lines max (tests 600) unless lint/size-caps.txt gives the file its own cap
size-caps:
    cd {{root}} && scripts/check-size-caps.sh

# functions in the app's sources: 60 lines max unless lint/function-caps.txt gives one its own cap
function-caps:
    cd {{root}} && scripts/check-function-caps.sh

# --- build & test ------------------------------------------------------------
# simulator builds, no signing; Swift compiler warnings fail the build
build-tvos:
    xcodebuild build -workspace {{workspace}} -scheme "SmartTube tvOS" -destination "generic/platform=tvOS Simulator" -derivedDataPath {{derived}} CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES -quiet

build-tvos-release:
    xcodebuild build -workspace {{workspace}} -scheme "SmartTube tvOS" -configuration Release -destination "generic/platform=tvOS Simulator" -derivedDataPath {{derived}} CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES -quiet

# all unit tests: SmartTubeCore on the Mac, then SmartTubeTV on the tvOS Simulator
test-unit: test-core test-tv

# SmartTubeCore unit tests (`swift test` on the Mac); prints the last 30 lines, plus every failure when a test fails
test-core:
    log=$(mktemp); trap 'rm -f "$log"' EXIT; cd {{core}} && if swift test --parallel > "$log" 2>&1; then tail -30 "$log"; {{root}}/scripts/failing-tests.sh clear core; else grep -m 100 -E "✘|recorded an issue|error:" "$log" || true; tail -5 "$log"; {{root}}/scripts/failing-tests.sh add core "$log"; exit 1; fi

# The app's own log lines have a "[" before their "error:"; they would use up the limit of 100.

# SmartTubeTV unit tests on the tvOS Simulator; prints the summary, plus every failure when a test fails
test-tv:
    log=$(mktemp); trap 'rm -f "$log"' EXIT; cd {{tv}} && if xcodebuild test -scheme SmartTubeTV -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}}-tv > "$log" 2>&1; then grep -E "Test run with|Executed [0-9]+ tests|TEST SUCCEEDED" "$log" | tail -5; {{root}}/scripts/failing-tests.sh clear tv; else grep -m 100 -E "✘|recorded an issue|^[^[]*error:|TEST FAILED" "$log" || true; tail -5 "$log"; {{root}}/scripts/failing-tests.sh add tv "$log"; exit 1; fi

# filter: `just test-unit-filter HLSManifestParserTests` (SmartTubeCore)
test-unit-filter name:
    log=$(mktemp); trap 'rm -f "$log"' EXIT; cd {{core}} && swift test --filter {{name}} 2>&1 | tee "$log" | tail -40 || { {{root}}/scripts/failing-tests.sh add core "$log"; exit 1; }

# filter: `just test-tv-filter PlaybackEndAutoplayTests` (SmartTubeTV)
test-tv-filter name:
    log=$(mktemp); trap 'rm -f "$log"' EXIT; cd {{tv}} && xcodebuild test -scheme SmartTubeTV -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}}-tv -only-testing:SmartTubeTVTests/{{name}} 2>&1 | tee "$log" | grep -E "✔|✘|recorded an issue|error:|TEST SUCCEEDED|TEST FAILED" | tail -40 || { {{root}}/scripts/failing-tests.sh add tv "$log"; exit 1; }

# tvOS UI tests (SmartTubeTVUITests); live tests need a signed-in simulator
test-ui:
    mkdir -p "$HOME/DevTemp/smarttube/logs"
    if xcodebuild test -workspace {{workspace}} -scheme "SmartTube tvOS" -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}} -parallel-testing-enabled YES -maximum-parallel-testing-workers {{workers}} -resultBundlePath $HOME/DevTemp/smarttube/logs/smarttube-ui-$(date +%s).xcresult 2>&1 | tee $HOME/DevTemp/smarttube/logs/smarttube-ui.log | grep -E "Test Case|TEST SUCCEEDED|TEST FAILED|error:" | tail -60; then {{root}}/scripts/failing-tests.sh clear ui; else {{root}}/scripts/failing-tests.sh add ui $HOME/DevTemp/smarttube/logs/smarttube-ui.log; exit 1; fi

# run one UI test: `just test-ui-one SmartTubeTVUITests/TVSettingsUITests/testSignInButtonVisibleWhenSignedOut`
test-ui-one id:
    log=$(mktemp); trap 'rm -f "$log"' EXIT; xcodebuild test -workspace {{workspace}} -scheme "SmartTube tvOS" -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}} -only-testing:{{id}} 2>&1 | tee "$log" | grep -E "Test Case|TEST SUCCEEDED|TEST FAILED|error:" | tail -20 || { {{root}}/scripts/failing-tests.sh add ui "$log"; exit 1; }

# copy what YouTube answered (ResponseJournal) from the Apple TV, or with `just pull-journal sim` from the Simulator, and list it
pull-journal from="tv":
    cd {{root}} && scripts/pull-journal.py "{{from}}" "{{sim}}"

# turn an entry `just pull-journal` marks as kept into a cleaned test fixture: `just fixture 42 subscriptions`
fixture entry name:
    cd {{root}} && scripts/make-fixture.py "{{entry}}" "{{name}}"

# show that the change's new or changed unit tests fail without it and pass with it: `just prove-red` (working tree) or `just prove-red <commit>`
prove-red commit="":
    cd {{root}} && scripts/prove-red.sh "{{sim}}" {{commit}}

ci: secrets-check doc-links format-check size-caps function-caps lint test-unit
    @echo "CI gate passed"
