#!/usr/bin/env bash
# Shows that a change's new or changed unit tests guard it: at least one of them must fail on the
# code from before the change, and all of them must pass with it. The change is the working tree
# against HEAD, or a commit against its parent. Runs in a throwaway worktree.
# Usage: scripts/prove-red.sh <simulator name> [commit]
set -euo pipefail

sim="$1"
commit="${2:-}"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
tmp="$(mktemp -d)"
wt="$tmp/wt"
trap 'git worktree remove --force "$wt" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

if [[ -n "$commit" ]]; then
    # The worktree has a HEAD of its own, so HEAD~1 would be another commit there.
    commit="$(git rev-parse "$commit^{commit}")"
    base="$(git rev-parse "$commit^")"
    changed() { git diff --name-only --no-renames "$base" "$commit"; }
    in_change() { git cat-file -e "$commit:$1" 2>/dev/null; }
    from_change() { git show "$commit:$1"; }
else
    base="$(git rev-parse HEAD)"
    changed() { git diff --name-only --no-renames HEAD; git ls-files --others --exclude-standard; }
    in_change() { [[ -e "$1" ]]; }
    from_change() { cat "$1"; }
fi

take() { # copies the files named on stdin, one per line, from the change into the worktree
    while IFS= read -r f; do
        if in_change "$f"; then
            mkdir -p "$wt/$(dirname "$f")"
            from_change "$f" >"$wt/$f"
        else
            rm -f "$wt/$f"
        fi
    done
}

# Innermost suite around each @Test, as Outer/Inner. Relies on swift-format's indentation.
suites_in() {
    python3 - "$@" <<'EOF'
import re, sys
decl = re.compile(r"(\s*)(?:(?:@\w+|public|private|fileprivate|internal|final)\s+)*(?:struct|class|enum|actor|extension)\s+([A-Za-z_]\w*)")
found = []
for path in sys.argv[1:]:
    stack = []
    for line in open(path, encoding="utf-8"):
        m = decl.match(line)
        indent = len(line) - len(line.lstrip())
        if m:
            stack = [s for s in stack if s[0] < indent] + [(indent, m.group(2))]
        elif re.match(r"\s*@Test\b", line):
            stack = [s for s in stack if s[0] < indent]
            suite = "/".join(name for _, name in stack)
            if suite and suite not in found:
                found.append(suite)
print("\n".join(found))
EOF
}

run() { # <package> <log>, runs the suites in $tmp/<package>.suites
    local package="$1" log="$2" args=()
    while IFS= read -r s; do
        if [[ "$package" == SmartTubeCore ]]; then args+=(--filter "SmartTubeCoreTests\\.$s/"); else args+=("-only-testing:SmartTubeTVTests/$s"); fi
    done <"$tmp/$package.suites"
    if [[ "$package" == SmartTubeCore ]]; then
        # One test at a time, so a crash ends the run inside the test that caused it.
        (cd "$wt/SmartTubeCore" && swift test --no-parallel "${args[@]}") >"$log" 2>&1 || true
    else
        (cd "$wt/SmartTubeTV" && xcodebuild test -scheme SmartTubeTV -destination "platform=tvOS Simulator,name=$sim" \
            -derivedDataPath "$tmp/derived-data" "${args[@]}") >"$log" 2>&1 || true
    fi
}

tests_matching() { # <log> <outcome>
    grep -v 'Test run with' "$1" | LC_ALL=C sed -nE "s/^.*Test (.*) $2.*/\1/p" | sort -u
}

crashed_tests() { # <log>: the tests a crash ended, by name; nothing when the log shows none
    if grep -q 'Restarting after unexpected exit, crash' "$1"; then
        # xcodebuild reruns the rest, so the log ends in a passing run; its summary lists the crash.
        sed -n '/^Failing tests:/,/^$/p' "$1" | LC_ALL=C sed -nE 's/^[[:space:]]+[A-Za-z_][A-Za-z0-9_]*\.([A-Za-z_][A-Za-z0-9_]*\(.*\))$/\1/p' | sort -u
    elif grep -qE 'Fatal error|exited with unexpected signal' "$1"; then
        # swift test runs one test at a time here, so the crash is in the one that never finished.
        comm -23 <(grep -v -e 'Test case passing' -e 'Test run started' "$1" | tests_matching /dev/stdin 'started\.') \
            <(tests_matching "$1" '(passed|failed) after')
    fi
    return 0
}

is_new() { # <test as Swift Testing prints it>: "display name", or name(labels:)
    if [[ "$1" == \"* ]]; then grep -qxF "$1" "$tmp/new-tests"; else grep -qxF "${1%%(*}(" "$tmp/new-tests"; fi
}

git worktree add --detach -q "$wt" "$base"
changed | sort -u >"$tmp/changed"
if grep -q '^SmartTubeApp/UITests/' "$tmp/changed"; then
    echo "UI tests are not checked here: they need the running app. Check them by hand."
fi

packages=()
for package in SmartTubeCore SmartTubeTV; do
    grep "^$package/Tests/" "$tmp/changed" | take || true
    swift_files=()
    while IFS= read -r f; do
        in_change "$f" && swift_files+=("$f")
    done < <(grep -E "^$package/Tests/.*\.swift$" "$tmp/changed" || true)
    [[ ${#swift_files[@]} -eq 0 ]] && continue
    (cd "$wt" && suites_in "${swift_files[@]}") >"$tmp/$package.suites"
    [[ -s "$tmp/$package.suites" ]] && packages+=("$package")
done

if [[ ${#packages[@]} -eq 0 ]]; then
    echo "No new or changed unit tests in the change."
    exit 1
fi
{
    git -C "$wt" diff -U0 | grep '^+' || true
    git -C "$wt" ls-files -z --others --exclude-standard | xargs -0 cat
} | LC_ALL=C sed -nE 's/.*@Test\("([^"]*)".*/"\1"/p; s/.*func ([A-Za-z_][A-Za-z0-9_]*)\(.*/\1(/p' >"$tmp/new-tests"

for package in "${packages[@]}"; do run "$package" "$tmp/$package.before.log"; done
if [[ -n "$commit" ]]; then
    git -C "$wt" checkout -q -f --detach "$commit"
else
    take <"$tmp/changed"
fi
for package in "${packages[@]}"; do run "$package" "$tmp/$package.after.log"; done

proven=1
for package in "${packages[@]}"; do
    before="$tmp/$package.before.log"
    after="$tmp/$package.after.log"
    echo
    echo "$package: $(paste -sd ' ' "$tmp/$package.suites")"
    red="$(tests_matching "$before" 'recorded an issue')"
    crashed="$(crashed_tests "$before")"
    while IFS= read -r test; do
        is_new "$test" && echo "  new, but passes without the change, so it doesn't guard it: $test"
    done < <(tests_matching "$before" 'passed after')
    if [[ -n "$red$crashed" ]]; then
        [[ -z "$red" ]] || sed 's/^/  fails without the change, so it guards it: /' <<<"$red"
        [[ -z "$crashed" ]] || sed 's/^/  crashes without the change, so it guards it: /' <<<"$crashed"
    elif grep -q 'Test run with' "$before"; then
        echo "  No test fails without the change."
        proven=0
    elif grep -qE '\.swift:[0-9]+:[0-9]+: error:' "$before"; then
        echo "  Without the change the tests don't build, so they can't show that they fail without it:"
        grep -m3 -E '\.swift:[0-9]+:[0-9]+: error:' "$before" | sed -E 's|^.*/||; s|^|    |'
        echo "  They use something the change adds. Add that first, see the test fail, then fix."
        proven=0
    else
        # A build that fails some other way, a simulator that doesn't start: no test said anything.
        echo "  Without the change the run ended before any test had a result, so it shows nothing:"
        tail -3 "$before" | sed 's/^/    /'
        proven=0
    fi
    if grep -q 'Test run with .* passed after' "$after" && [[ -z "$(crashed_tests "$after")" ]]; then
        echo "  With the change: all pass."
    else
        echo "  With the change they don't all pass:"
        grep -m5 -E 'recorded an issue|error:' "$after" | sed 's/^/    /'
        proven=0
    fi
done

echo
if [[ $proven -eq 1 ]]; then
    echo "Proven: the change's tests fail without it and pass with it."
else
    echo "Not proven."
    exit 1
fi
