#!/usr/bin/env bash
# PreToolUse hook: while a test fails in this checkout (recorded by scripts/failing-tests.sh),
# ask before Edit/Write/MultiEdit changes an existing file in a test target, so a failing test
# gets fixed in the code rather than bent to pass. Reads the tool-input JSON from stdin.
set -euo pipefail

input="$(cat)"
path="$(printf '%s' "$input" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("tool_input",{}).get("file_path",""))' 2>/dev/null || true)"

if [[ "$path" != */Tests/* && "$path" != */UITests/* ]] || [[ ! -f "$path" ]]; then
    exit 0
fi

state="$(git -C "$(dirname "$path")" rev-parse --path-format=absolute --git-path failing-tests 2>/dev/null || true)"
if [[ -z "$state" || ! -s "$state" ]]; then
    exit 0
fi

python3 - "$state" <<'EOF'
import json, sys

failures = [line.rstrip("\n").split("\t") for line in open(sys.argv[1]) if line.strip()]
listed = "\n".join(f"  {where}  {test}" for _, where, test in failures[:8])
if len(failures) > 8:
    listed += f"\n  … and {len(failures) - 8} more"
reason = (
    f"Tests fail in this checkout:\n{listed}\n"
    "A failing test means the code is wrong until shown otherwise. Allow this edit only if the "
    "test itself is wrong. A full passing run clears this: `just test-unit` or `just ci` for unit "
    "tests, `just test-ui` for UI tests."
)
print(json.dumps({"hookSpecificOutput": {
    "hookEventName": "PreToolUse",
    "permissionDecision": "ask",
    "permissionDecisionReason": reason,
}}))
EOF
