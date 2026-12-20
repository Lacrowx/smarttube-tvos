#!/usr/bin/env bash
# Remembers which tests fail in this checkout, so scripts/hooks/ask-before-editing-failing-tests.sh
# can ask before a test file changes while a test fails. The `just` test recipes call it:
#   failing-tests.sh add <core|tv|ui> <log>   remember the failures in a test log
#   failing-tests.sh clear <core|tv|ui>       forget a package's failures after its full run passed
# One line per failure: <package><TAB><File.swift:line><TAB><test>.
set -euo pipefail

state="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --path-format=absolute --git-path failing-tests)"
touch "$state"
tab=$'\t'

case "$1" in
add)
    # Swift Testing: ✘ Test "name" recorded an issue [with 1 argument …] at File.swift:12:5: …
    # XCTest:        /path/File.swift:12: error: -[Target.Class testName] : …
    {
        cat "$state"
        LC_ALL=C sed -nE \
            -e "s/.*Test (.*) recorded an issue.* at ([^ :\/]+\.swift):([0-9]+).*/$2$tab\2:\3$tab\1/p" \
            -e "s/^.*\/([^\/ ]+\.swift):([0-9]+): error: -\[[^ ]+ ([^]]+)\].*/$2$tab\1:\2$tab\3/p" \
            "$3"
    } | sort -u >"$state.new"
    ;;
clear)
    grep -v "^$2$tab" "$state" >"$state.new" || true
    ;;
*)
    echo "usage: $0 add <core|tv|ui> <log> | clear <core|tv|ui>" >&2
    exit 2
    ;;
esac
mv "$state.new" "$state"
