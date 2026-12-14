#!/usr/bin/env bash
# Rewrites lint/swiftlint-baseline.json from the current SwiftLint violations,
# one entry per line so diffs stay reviewable. The baseline is a ratchet: if the new one
# has more entries than the committed one (HEAD), the file is left unchanged
# and the script fails, unless ALLOW_BASELINE_GROWTH=1 is set. Fix new
# violations instead of baselining them. Used by `just lint-baseline`.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

baseline=lint/swiftlint-baseline.json
raw="$(mktemp)"
pretty="$(mktemp)"
trap 'rm -f "$raw" "$pretty"' EXIT

# swiftlint exits non-zero whenever violations exist; the written file is what counts.
swiftlint lint --quiet --config .swiftlint.yml --write-baseline "$raw" > /dev/null || true
jq -e 'type == "array"' "$raw" > /dev/null || { echo "swiftlint did not write a baseline" >&2; exit 1; }

{
    echo '['
    jq -cS '.[]' "$raw" | sed '$!s/$/,/'
    echo ']'
} > "$pretty"

new_count=$(jq 'length' "$pretty")
old_count=$(git show "HEAD:$baseline" 2> /dev/null | jq 'length' 2> /dev/null || echo 0)

if [ "$new_count" -gt "$old_count" ] && [ "${ALLOW_BASELINE_GROWTH:-0}" != 1 ]; then
    echo "Baseline would grow from $old_count to $new_count entries; $baseline left unchanged." >&2
    echo "Fix the new violations (run \`just lint\` to see them), or rerun with" >&2
    echo "ALLOW_BASELINE_GROWTH=1 just lint-baseline and say why in the commit message." >&2
    exit 1
fi

mv "$pretty" "$baseline"
echo "$baseline: $old_count -> $new_count entries"
