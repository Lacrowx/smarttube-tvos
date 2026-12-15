#!/usr/bin/env bash
# Works out the next beta of HEAD (or $BETA_COMMIT) and changes nothing: its tag, its title and
# its release notes (scripts/release-notes.sh).
#
#   scripts/next-beta.sh <summary> [version]
#
# `summary` opens the notes: a sentence or two on the main changes.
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

summary=${1:-}
version=${2:-}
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

notes=$(NOTES_COMMIT="$commit" scripts/release-notes.sh "$tag" "$summary")

printf 'Tag: %s\nTitle: %s\n\n%s\n' "$tag" "$title" "$notes"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
    notes_file="${RUNNER_TEMP:-/tmp}/beta-notes.md"
    printf '%s\n' "$notes" > "$notes_file"
    printf 'tag=%s\ntitle=%s\nnotes_file=%s\n' "$tag" "$title" "$notes_file" >> "$GITHUB_OUTPUT"
fi
