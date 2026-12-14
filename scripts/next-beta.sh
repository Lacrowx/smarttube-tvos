#!/usr/bin/env bash
# Works out the next beta of HEAD (or $BETA_COMMIT) and changes nothing: its tag, the tag it
# follows, and release notes from the Conventional Commits since then (feat → Added,
# fix → Fixed, perf → Improved).
#
#   scripts/next-beta.sh [version]
#
# `version` is the release the beta leads to, e.g. 6.1. Default: the minor version after the
# latest release, so betas after v6.0.1 are v6.1-beta.1, v6.1-beta.2, ...
# Reads local tags: `git fetch --tags` first. Exits 1, saying why, when there is no beta to make.
# In GitHub Actions (the Beta workflow) it also writes `tag`, `title` and `notes_file` to
# $GITHUB_OUTPUT.
set -euo pipefail

fail() {
    echo "error: $*" >&2
    exit 1
}

cd "$(git rev-parse --show-toplevel)"
commit=${BETA_COMMIT:-HEAD}

latest=$(git tag --list 'v*' --sort=v:refname | grep -v -- '-beta\.' | tail -1 || true)
[ -n "$latest" ] || fail "no release tag (vX.Y) found; run git fetch --tags"

version=${1:-}
if [ -z "$version" ]; then
    IFS=. read -r major minor _ <<< "${latest#v}"
    version="$major.$((minor + 1))"
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || fail "version '$version' is not X.Y or X.Y.Z"
git rev-parse -q --verify "refs/tags/v$version" > /dev/null && fail "v$version is already released"
newest=$(printf '%s\n' "${latest#v}" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
[ "$newest" = "$version" ] || fail "version $version is not newer than the latest release, $latest"

last_beta=$(git tag --list "v$version-beta.*" | sed "s/^v$version-beta\.//" | sort -n | tail -1)
tag="v$version-beta.$((${last_beta:-0} + 1))"
title="SmartTube for Apple TV $version Beta $((${last_beta:-0} + 1))"

since=$(git describe --tags --abbrev=0 --match 'v*' "$commit" 2> /dev/null || true)
[ -n "$since" ] || fail "no earlier tag reachable from $commit"
[ "$(git rev-list --count "$since..$commit")" -gt 0 ] || fail "nothing new since $since"

repo=$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')

notes_for() {
    local type=$1 heading=$2 hash subject lines=""
    while read -r hash subject; do
        [[ "$subject" =~ ^$type(\([^\)]*\))?!?:\ (.+)$ ]] || continue
        local text=${BASH_REMATCH[2]}
        text="$(tr '[:lower:]' '[:upper:]' <<< "${text:0:1}")${text:1}"
        lines+="- $text"$'\n'"  ([$hash](https://github.com/$repo/commit/$hash))"$'\n'
    done < <(git log --no-merges --reverse --format='%h %s' "$since..$commit")
    [ -z "$lines" ] || printf '### %s\n%s' "$heading" "$lines"
}

notes=""
for section in "feat Added" "fix Fixed" "perf Improved"; do
    # shellcheck disable=SC2086 # two words: the commit type and its heading
    text=$(notes_for $section)
    [ -z "$text" ] || notes+="${notes:+$'\n\n'}$text"
done
[ -n "$notes" ] || fail "no feat, fix or perf commits since $since: nothing for testers to try"

printf 'Tag: %s\nTitle: %s\nSince: %s\n\n%s\n' "$tag" "$title" "$since" "$notes"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
    notes_file="${RUNNER_TEMP:-/tmp}/beta-notes.md"
    printf '%s\n' "$notes" > "$notes_file"
    printf 'tag=%s\ntitle=%s\nnotes_file=%s\n' "$tag" "$title" "$notes_file" >> "$GITHUB_OUTPUT"
fi
