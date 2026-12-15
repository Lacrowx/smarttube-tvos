#!/usr/bin/env bash
# Works out the release of HEAD and changes nothing: its tag and title from the app's version in
# the Xcode project, and its notes from that version's section in CHANGELOG.md.
#
#   scripts/next-release.sh
#
# Reads local tags: `git fetch --tags` first. Exits 1, saying why, when there is no release to make.
# In GitHub Actions (the Release workflow) it also writes `tag`, `title` and `notes` to
# $GITHUB_OUTPUT.
set -euo pipefail

fail() {
    echo "error: $*" >&2
    exit 1
}

cd "$(git rev-parse --show-toplevel)"

version=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' SmartTubeApp/SmartTubeApp.xcodeproj/project.pbxproj | sort -u)
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || fail "the project has no single version X.Y or X.Y.Z: '$version'"
git rev-parse -q --verify "refs/tags/v$version" > /dev/null && fail "v$version is already released; raise the version in Xcode"
latest=$(git tag --list 'v*' --sort=v:refname | grep -v -- '-beta\.' | tail -1 || true)
newest=$(printf '%s\n' "${latest#v}" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
[ "$newest" = "$version" ] || fail "version $version is not newer than the latest release, $latest"

# The lines between this version's heading and the next, without the rule and blank lines around them.
notes=$(awk -v heading="## [$version]" '
    /^## / { inside = index($0, heading) == 1; next }
    inside && $0 != "---" { print }
' CHANGELOG.md | sed '/./,$!d')
[ -n "$notes" ] || fail "CHANGELOG.md has no section '## [$version]'"

tag="v$version"
title="SmartTube for Apple TV $version"
printf 'Tag: %s\nTitle: %s\n\n%s\n' "$tag" "$title" "$notes"

if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'tag=%s\ntitle=%s\nnotes<<END_OF_NOTES\n%s\nEND_OF_NOTES\n' "$tag" "$title" "$notes" >> "$GITHUB_OUTPUT"
fi
