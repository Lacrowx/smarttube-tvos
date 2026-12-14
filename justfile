# SmartTube task runner. `just` lists recipes. Every recipe is safe to run from any cwd.
set shell := ["bash", "-euo", "pipefail", "-c"]

root      := justfile_directory()
workspace := root + "/SmartTube.xcworkspace"
core      := root + "/SmartTubeCore"
tv        := root + "/SmartTubeTV"
derived   := env_var_or_default("SMARTTUBE_DERIVED_DATA", env_var("HOME") + "/DevTemp/smarttube/derived-data/xcode")
# Single source of truth for the target simulator. Override: `just sim="Apple TV 4K (3rd generation)" test-ui`.
sim       := env_var_or_default("SMARTTUBE_SIM", "Apple TV 4K (4th generation)")
workers   := "3"   # 16 GB Mac Mini ceiling; 5 stalls clone boot (docs/how-to/run-tests.md)

default:
    @just --list

# --- quality gates ---------------------------------------------------------
format:
    xcrun swift-format format --in-place --recursive --configuration {{root}}/.swift-format {{core}}/Sources {{core}}/Tests {{tv}}/Sources {{tv}}/Tests {{root}}/SmartTubeApp/UITests "{{root}}/SmartTubeApp/SmartTube tvOS"

format-check:
    xcrun swift-format lint --strict --recursive --configuration {{root}}/.swift-format {{core}}/Sources {{core}}/Tests {{tv}}/Sources {{tv}}/Tests {{root}}/SmartTubeApp/UITests "{{root}}/SmartTubeApp/SmartTube tvOS"

lint:
    cd {{root}} && swiftlint lint --strict --baseline .swiftlint.baseline --config .swiftlint.yml

# rewrite .swiftlint.baseline (one entry per line); refuses to grow it unless ALLOW_BASELINE_GROWTH=1
lint-baseline:
    cd {{root}} && scripts/write-lint-baseline.sh

secrets-check:
    cd {{root}} && scripts/check-no-secrets.sh

doc-links:
    cd {{root}} && scripts/check-doc-links.sh

# Swift files: 600 lines max unless .size-caps gives the file its own cap
size-caps:
    cd {{root}} && scripts/check-size-caps.sh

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
    log=$(mktemp); cd {{core}} && if swift test --parallel > "$log" 2>&1; then tail -30 "$log"; else grep -E "✘|recorded an issue|error:" "$log" | head -100; tail -5 "$log"; exit 1; fi

# SmartTubeTV unit tests on the tvOS Simulator; prints the summary, plus every failure when a test fails
test-tv:
    log=$(mktemp); cd {{tv}} && if xcodebuild test -scheme SmartTubeTV -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}}-tv > "$log" 2>&1; then grep -E "Test run with|Executed [0-9]+ tests|TEST SUCCEEDED" "$log" | tail -5; else grep -E "✘|recorded an issue|error:|TEST FAILED" "$log" | head -100; tail -5 "$log"; exit 1; fi

# filter: `just test-unit-filter HLSManifestParserTests` (SmartTubeCore)
test-unit-filter name:
    cd {{core}} && swift test --filter {{name}} 2>&1 | tail -40

# filter: `just test-tv-filter PlaybackEndAutoplayTests` (SmartTubeTV)
test-tv-filter name:
    cd {{tv}} && xcodebuild test -scheme SmartTubeTV -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}}-tv -only-testing:SmartTubeTVTests/{{name}} 2>&1 | grep -E "✔|✘|recorded an issue|error:|TEST SUCCEEDED|TEST FAILED" | tail -40

# tvOS UI tests (SmartTubeTVUITests); live tests need a signed-in simulator
test-ui:
    mkdir -p "$HOME/DevTemp/smarttube/logs"
    xcodebuild test -workspace {{workspace}} -scheme "SmartTube tvOS" -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}} -parallel-testing-enabled YES -maximum-parallel-testing-workers {{workers}} -resultBundlePath $HOME/DevTemp/smarttube/logs/smarttube-ui-$(date +%s).xcresult 2>&1 | tee $HOME/DevTemp/smarttube/logs/smarttube-ui.log | grep -E "Test Case|TEST SUCCEEDED|TEST FAILED|error:" | tail -60

# run one UI test: `just test-ui-one SmartTubeTVUITests/TVSettingsUITests/testSignInButtonVisibleWhenSignedOut`
test-ui-one id:
    xcodebuild test -workspace {{workspace}} -scheme "SmartTube tvOS" -destination "platform=tvOS Simulator,name={{sim}}" -derivedDataPath {{derived}} -only-testing:{{id}} 2>&1 | grep -E "Test Case|TEST SUCCEEDED|TEST FAILED|error:" | tail -20

ci: secrets-check doc-links format-check size-caps lint test-unit
    @echo "CI gate passed"

# regenerate the Unreleased section of CHANGELOG.md from Conventional Commits since the last tag
changelog:
    git-cliff --config {{root}}/cliff.toml --unreleased --prepend {{root}}/CHANGELOG.md

# --- metrics (maintainability ratchet) ---------------------------------------
metrics:
    @echo "largest files:"; find {{core}}/Sources {{tv}}/Sources -name '*.swift' -exec wc -l {} + | sort -rn | head -11
    @echo "AGENTS.md bytes/lines:"; wc -c -l {{root}}/AGENTS.md
    @echo "a11y literals:"; grep -rho 'accessibilityIdentifier("' --include='*.swift' {{core}}/Sources {{tv}}/Sources | wc -l
    @echo "sleep( in UITests:"; grep -rhoE '\bsleep\(' {{root}}/SmartTubeApp/UITests | wc -l
    @echo "XCTSkip:"; grep -rho 'XCTSkip' {{root}}/SmartTubeApp/UITests | wc -l
    @echo ".shared reads in Views:"; grep -rho '\.shared\b' --include='*.swift' {{tv}}/Sources/SmartTubeTV/Views | wc -l
    @echo "mirror tests:"; grep -rli 'mirror' {{core}}/Tests {{tv}}/Tests | wc -l
