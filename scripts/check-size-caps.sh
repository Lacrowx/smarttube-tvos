#!/usr/bin/env bash
# Keeps Swift files from growing without anyone noticing. A Swift file may have
# at most 400 lines, a test file 600, unless lint/size-caps.txt lists it with its
# own cap. Lines in lint/size-caps.txt are `<max lines> <path>`; `#` starts a
# comment line.
# Fails when a file exceeds its cap, or when lint/size-caps.txt lists a file
# that no longer exists.
# Replaces SwiftLint's file_length, whose baseline entries broke on every edit
# of a long file. Wired into `just ci` as `just size-caps`.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

caps=lint/size-caps.txt
default=400
test_default=600

git ls-files -z --cached --others --exclude-standard -- '*.swift' |
    while IFS= read -r -d '' f; do
        if [ -f "$f" ]; then printf '%s\t%s\n' "$(wc -l < "$f" | tr -d ' ')" "$f"; fi
    done |
    awk -F'\t' -v caps="$caps" -v default="$default" -v test_default="$test_default" '
        FILENAME == caps {
            if ($0 ~ /^[[:space:]]*(#|$)/) next
            if (!match($0, /^[0-9]+ /)) { printf "%s:%d: expected `<max lines> <path>`\n", caps, FNR; bad = 1; next }
            path = substr($0, RLENGTH + 1)
            cap[path] = substr($0, 1, RLENGTH - 1) + 0
            next
        }
        {
            n = $1 + 0; path = $2; seen[path] = 1
            limit = path ~ /(^|\/)(UI)?Tests\// ? test_default : default
            if (path in cap) {
                if (n > cap[path]) { printf "%s: %d lines, over its cap of %d in %s\n", path, n, cap[path], caps; bad = 1 }
            } else if (n > limit) {
                printf "%s: %d lines, over the %d-line limit for files not listed in %s\n", path, n, limit, caps; bad = 1
            }
        }
        END {
            for (path in cap) if (!(path in seen)) { printf "%s lists %s, which no longer exists; remove the line\n", caps, path; bad = 1 }
            exit bad
        }
    ' "$caps" - || {
    echo >&2
    echo "Shrink or split the file. If the growth is justified, raise its cap in $caps" >&2
    echo "(or add a \`<max lines> <path>\` line) in the same commit and say why in the message." >&2
    exit 1
}
echo "size caps OK"
