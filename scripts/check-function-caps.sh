#!/usr/bin/env bash
# Keeps functions from growing without anyone noticing. A function in the app's sources may have
# at most 60 lines, comments and blank lines not counted, unless lint/function-caps.txt lists it
# with its own cap. Lines there are `<max lines> <path> <function>`; `#` starts a comment line.
# Functions of one name in one file share a cap. Fails when a function exceeds its cap, or when
# lint/function-caps.txt lists one that is gone or no longer over 60 lines.
# SwiftLint does the counting (lint/function-length.yml). Wired into `just ci` as `just function-caps`.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$root"

caps=lint/function-caps.txt

report="$(swiftlint lint --quiet --no-cache --config lint/function-length.yml --reporter json)"

jq -r --arg root "$root/" '.[] | [
        (.reason | capture("currently spans (?<n>[0-9]+) lines").n),
        (.file | ltrimstr($root)),
        .line
    ] | @tsv' <<< "$report" |
    while IFS=$'\t' read -r lines file line; do
        name="$(sed -nE "${line}s/.*(func +|(init|subscript|deinit))([^ (<?]*).*/\2\3/p" "$file")"
        [ -n "$name" ] || { echo "$file:$line: no function name found" >&2; exit 1; }
        printf '%s\t%s %s\t%s\n' "$lines" "$file" "$name" "$line"
    done |
    awk -F'\t' -v caps="$caps" '
        FNR == NR {
            if ($0 ~ /^[[:space:]]*(#|$)/) next
            if (!match($0, /^[0-9]+ /)) { printf "%s:%d: expected `<max lines> <path> <function>`\n", caps, FNR; bad = 1; next }
            cap[substr($0, RLENGTH + 1)] = substr($0, 1, RLENGTH - 1) + 0
            next
        }
        {
            n = $1 + 0; key = $2; seen[key] = 1
            if (!(key in cap)) {
                printf "%s (line %d): %d lines, over the 60-line limit\n", key, $3, n; bad = 1
            } else if (n > cap[key]) {
                printf "%s (line %d): %d lines, over its cap of %d in %s\n", key, $3, n, cap[key], caps; bad = 1
            }
        }
        END {
            for (key in cap) if (!(key in seen)) { printf "%s lists %s, which is gone or within 60 lines; remove the line\n", caps, key; bad = 1 }
            exit bad
        }
    ' "$caps" - || {
    echo >&2
    echo "Split the function into smaller ones, or update $caps when a listed one shrank." >&2
    exit 1
}
echo "function caps OK"
