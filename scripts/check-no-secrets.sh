#!/usr/bin/env bash
set -euo pipefail
if git ls-files | grep -E '(^|/)GoogleService-Info\.plist$|(^|/)Secrets\.xcconfig$' ; then
  echo "ERROR: secret file is tracked" >&2; exit 1
fi

# The fixtures are cleaned YouTube answers (`just fixture`): nothing that points to a person, a
# session or a real stream may be left in one, also before it is committed.
fixtures=SmartTubeCore/Tests/SmartTubeCoreTests/Fixtures
leaks=(
  'googlevideo\.com|ggpht\.com|googleusercontent\.com'
  '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}'
  'ya29\.|Bearer |"1//'
  '"visitorData": "[^r]|"Cg[st][A-Za-z0-9_%-]{15,}'
  '[^0-9A-Za-z.]([0-9]{1,3}\.){3}[0-9]{1,3}[^0-9.]'
  '"[0-9]{14,}"'
  '"[A-Za-z0-9_%=-]{60,}"( *[,}]|$)'
)
for pattern in "${leaks[@]}"; do
  # Not piped into head: cut short, grep fails, and with pipefail that reads as nothing found.
  found=$(grep -rnoE "$pattern" "$fixtures" | cut -c1-160 || true)
  if [[ -n "$found" ]]; then
    head -5 <<<"$found"
    echo "ERROR: a fixture holds something its cleaning should have removed ($pattern)" >&2; exit 1
  fi
done
echo "ok: no secrets tracked"
