# Privacy Policy

Last updated: December 20, 2026

This policy covers **SmartTube for Apple TV** ("the app"), an open-source project published at
[github.com/Lacrowx/smarttube-tvos](https://github.com/Lacrowx/smarttube-tvos).

## Summary

The project does not collect, receive, or store any data about you. The app has no analytics, no
crash reporting, no advertising identifiers and no tracking of any kind. There is no server run by
this project.

## What stays on your Apple TV

Your settings, watch positions and other app data are stored on the device only. Deleting the app deletes them.

The app also keeps a short list of videos for the Top Shelf of the Home Screen (titles, channels,
thumbnail addresses and watch positions) in the Apple TV's keychain. It isn't synced to your other
devices, and signing out takes your account's videos out of it.

## Services the app talks to directly

To work, the app connects from your Apple TV straight to these third-party services. Their own
privacy policies apply to those connections:

- **YouTube / Google** (youtube.com, youtubei.googleapis.com, googlevideo.com, ytimg.com and
  accounts/OAuth endpoints): to load feeds, search, thumbnails and video streams, and, if you sign
  in, to sync your history, likes and subscriptions with your YouTube account. See
  [Google's Privacy Policy](https://policies.google.com/privacy).
- **SponsorBlock** (sponsor.ajay.app): while SponsorBlock is turned on in Settings, for the video
  you play and the one set to play next, the app sends the first characters of a hash of the
  video ID to fetch skip segments.
- **DeArrow** (sponsor.ajay.app, dearrow-thumb.ajay.app): only when DeArrow is turned on in
  Settings (it is off by default), the app sends the first characters of a hash of each video ID
  to fetch community titles. Only if you also turn on DeArrow Thumbnails (off by default) does it
  send the video ID itself, to fetch community thumbnails. SponsorBlock and DeArrow share the
  [SponsorBlock privacy policy](https://gist.github.com/ajayyy/aa9f8ded2b573d4f73a3ffa0ef74f796).
- **AiSList** (raw.githubusercontent.com): only when Hide AI Channels is turned on in Settings (it is
  off by default), the app downloads this list of channels from GitHub about once a day. It is
  compared on your Apple TV. For videos whose feed doesn't name their channel's ID, the app asks
  YouTube for the channel, without your account.
- **GitHub** (api.github.com): once a day, to look for a new release of the app. See
  [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

When you press Install Update, the app also looks for atvloadly on your own network and asks it to
install the update.

If you turn on Phone Page in Settings › Phone, the app serves a page on your own network while it is
open, for settings, comments and live chat on your phone. It is off by default. It answers only
devices that have the key in its QR code. The phone loads the profile pictures next to comments from
Google.

If you sign in, the app stores the access token it receives from Google on the device so you stay
signed in. You can sign out in Settings at any time.

## Children

The app is not directed at children under 16 and collects no data from anyone.

## Changes

Changes to this policy are published in this file in the repository, with a new "Last updated"
date.

## Contact

Open an issue at [github.com/Lacrowx/smarttube-tvos/issues](https://github.com/Lacrowx/smarttube-tvos/issues).
