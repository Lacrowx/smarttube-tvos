#!/usr/bin/env bash
# Waits until CI has finished on a commit. Exits 1 unless it passed.
#
#   scripts/wait-for-ci.sh <commit>
#
# Uses `gh` on the repository it runs in.
set -euo pipefail

fail() {
    echo "::error::$*"
    exit 1
}

commit=$1
interval=30
checks_without_run=0

while true; do
    # A failed request is no answer: ask again. The release pull request's own run is always skipped.
    state=$(gh run list --workflow CI --commit "$commit" --json status,conclusion \
        -q 'map(select(.conclusion != "skipped"))[0] // {status: "none"} | "\(.status) \(.conclusion // "")"' || true)
    case "$state" in
        "completed success") echo "CI passed on $commit"; exit 0 ;;
        completed*) fail "CI ended with '${state#completed }' on $commit. Fix it or run it again, then start this workflow again." ;;
        none*)
            # A run takes a moment to appear after a push.
            checks_without_run=$((checks_without_run + 1))
            [ "$checks_without_run" -lt 5 ] || fail "CI has no run on $commit"
            ;;
    esac
    echo "CI: ${state:-no answer}, checking again in $interval s"
    sleep "$interval"
done
