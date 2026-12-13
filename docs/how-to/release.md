> status: current (2026-12-13)

# How to cut a release

**When to use:** bumping the version, preparing a changelog entry and publishing a release.

## Steps

1. Bump the version of the **SmartTube tvOS** target in Xcode (General → Identity): Version
   (`MARKETING_VERSION`, user-facing, e.g. `5.9`) and Build (`CURRENT_PROJECT_VERSION`, a
   monotonic integer).
2. `just changelog` regenerates the `Unreleased` section of `CHANGELOG.md` from Conventional
   Commits since the last tag (`cliff.toml`, WS1-T1.7). Review and edit before committing — it's a
   draft, not a final copy-paste.
3. `just ci` — must pass before tagging.
4. Publishing a GitHub release runs `.github/workflows/release-ipa.yml`, which builds an unsigned
   `SmartTube-<version>.ipa` and attaches it to the release. The tag must be `v` + the app's
   version (e.g. `v5.7`). To add the IPA to an older release, run the workflow by hand with that tag.

## How the app ships

There is no TestFlight or App Store upload. A release is a GitHub release: the workflow archives the
app without signing and attaches the IPA, and users sideload it with a tool that signs it for their
own Apple ID (for example atvloadly). Nothing in the repository needs a signing identity.
