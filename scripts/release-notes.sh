#!/usr/bin/env bash
# Prints the release notes for a tag, in the one style releases and betas share: a short summary,
# the changes by topic, and a link to all of them. Changes nothing.
#
#   scripts/release-notes.sh <tag> <summary>
#
# The changes are the feat, fix and perf commits up to HEAD (or $NOTES_COMMIT): since the last
# release for a release such as v6.1, since the last tag for a beta such as v6.1-beta.2.
# Features go under New, the rest under the topic of their commit scope (`topic_of`).
# Reads local tags: `git fetch --tags` first.
set -euo pipefail

fail() {
    echo "error: $*" >&2
    exit 1
}

cd "$(git rev-parse --show-toplevel)"
tag=${1:-}
summary=${2:-}
commit=${NOTES_COMMIT:-HEAD}
[ -n "$tag" ] || fail "usage: scripts/release-notes.sh <tag> <summary>"
[ -n "${summary//[[:space:]]/}" ] || fail "the notes need a summary: a sentence or two on the main changes"

if [[ "$tag" == *-beta.* ]]; then
    since=$(git describe --tags --abbrev=0 --match 'v*' "$commit" 2> /dev/null || true)
else
    since=$(git describe --tags --abbrev=0 --match 'v*' --exclude '*-beta.*' "$commit" 2> /dev/null || true)
fi
[ -n "$since" ] || fail "no earlier tag reachable from $commit"

page="https://github.com/$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')"

topic_of() {
    local type=$1 scope=$2
    [ "$type" != feat ] || { echo "New"; return; }
    case "$scope" in
        player | shorts | queue | comments | captions | audio | sponsorblock | dearrow) echo "Playback" ;;
        home | feed | feeds | search | channel | playlist | navigation | screens | tv | ui) echo "Home and search" ;;
        auth | library | history | privacy) echo "Account and library" ;;
        settings | l10n | update | updates) echo "Language and settings" ;;
        *) echo "Stability" ;;
    esac
}

entries=""
while read -r hash subject; do
    [[ "$subject" =~ ^(feat|fix|perf)(\(([^\)]*)\))?!?:\ (.+)$ ]] || continue
    topic=$(topic_of "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]}")
    text=${BASH_REMATCH[4]}
    text="$(tr '[:lower:]' '[:upper:]' <<< "${text:0:1}")${text:1}"
    entries+="$topic"$'\t'"- $text ([$hash]($page/commit/$hash))"$'\n'
done < <(git log --no-merges --reverse --format='%h %s' "$since..$commit")
[ -n "$entries" ] || fail "no feat, fix or perf commits since $since: nothing to tell users"

printf '%s\n' "$summary"
for topic in "New" "Playback" "Home and search" "Account and library" "Language and settings" "Stability"; do
    changes=$(awk -F '\t' -v topic="$topic" '$1 == topic { print $2 }' <<< "$entries")
    [ -z "$changes" ] || printf '\n### %s\n%s\n' "$topic" "$changes"
done
printf '\n[All changes since %s](%s/compare/%s...%s)\n' "${since#v}" "$page" "$since" "$tag"
