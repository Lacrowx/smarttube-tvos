# SmartTube for Apple TV

A native Swift/SwiftUI YouTube client for **Apple TV**, built for the Siri Remote and the big screen.
No ads, SponsorBlock auto-skip, DeArrow community titles, Google sign-in, and 4K playback.

[![tvOS 26+](https://img.shields.io/badge/tvOS-26%2B-black?logo=apple)](#requirements) [![Swift 6](https://img.shields.io/badge/Swift-6-orange?logo=swift)](https://swift.org) [![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue)](LICENSE)

SmartTube for Apple TV is an independent project. It started as a fork of
[SmartTubeIOS](https://github.com/milika/SmartTubeIOS), which is itself inspired by
[SmartTube for Android TV](https://github.com/yuliskov/SmartTube). See [Credits](#credits).

---

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/tvos-player.png" width="320"/></td>
    <td><img src="docs/screenshots/tvos-sponsorblock.png" width="320"/></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/tvos-chapters.png" width="320"/></td>
    <td><img src="docs/screenshots/tvos-captions.png" width="320"/></td>
  </tr>
</table>

---

## Features

### Playback
- Apple's native tvOS player (transport bar, chapters, captions menu, Siri Remote gestures)
- Up to 4K, including VP9 4K
- Manual quality picker, playback speed, previous / next video
- Multi-track audio with a preferred-language setting
- Caption track selection, remembered across videos
- Stats for Nerds overlay with the video ID, codec, resolution and bitrate

### Browsing
- Home built from your subscriptions, recommendations and history, with "See All" rows
- Subscriptions, History, Playlists, Library, channel pages
- Native tvOS search
- Liquid Glass design, full Siri Remote / d-pad navigation

### Blocking
- No ads, no tracking, no analytics
- SponsorBlock auto-skip with per-category controls and a skip button
- DeArrow community titles and thumbnails

### Account
- Google sign-in with the YouTube TV device-code flow (scan a QR code or enter the code at yt.be/activate)
- Watch history, likes and subscriptions synced with your YouTube account

---

## Requirements

| | Minimum |
|---|---|
| tvOS | 26.0 |
| Xcode | 26 |
| Swift | 6.0 |

---

## Building

```bash
git clone https://github.com/Lacrowx/smarttube-tvos
cd smarttube-tvos
open SmartTube.xcworkspace
```

Select the **SmartTube tvOS** scheme (the tvOS app) and run it on an Apple TV simulator or device.
`just build-tvos` builds it for the simulator from the command line without signing.

### Running on your Apple TV

A free Apple ID is enough; no paid developer account is needed.

1. In Xcode, add your Apple ID under **Settings → Accounts**.
2. Select the **SmartTube tvOS** target → **Signing & Capabilities**, keep "Automatically manage
   signing" on, and pick your **Personal Team**.
3. Change the **Bundle Identifier** if Xcode says `com.lacrowx.smarttube` is taken (any unique
   ID, e.g. `com.yourname.smarttube`).
4. Pair your Apple TV with Xcode (**Window → Devices and Simulators**) and run.

With a free account the app has to be reinstalled every 7 days. Don't commit the team or bundle
ID change Xcode makes in `project.pbxproj`. No other keys are needed: sign-in uses YouTube's TV
device-code flow.

### Project structure

```
SmartTubeIOS/          Swift package: models, InnerTube API, SponsorBlock, DeArrow, views
SmartTubeApp/          Xcode project: the tvOS app ("SmartTube tvOS") and its UI tests
SmartTube.xcworkspace/ Xcode workspace that references both
```

### About the iOS, iPadOS and macOS code

The upstream project also shipped an iPhone, iPad and Mac app. That code is still in the
repository (the `SmartTube` scheme, the Share/Safari extensions and the download widget), and the
package tests currently run through it. It is **not supported**: it isn't tested, released, or
kept working. New work targets tvOS only.

---

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

---

## Credits

- [**SmartTube**](https://github.com/yuliskov/SmartTube) by Yurii Liskov and contributors: the
  original Android TV app this project is named after and inspired by.
- [**SmartTubeIOS**](https://github.com/milika/SmartTubeIOS) by Milika Delic and contributors: the
  Swift/SwiftUI app for iPhone, iPad, Mac and Apple TV that this project was forked from and that
  most of the code base comes from.
- [SponsorBlock](https://sponsor.ajay.app) and [DeArrow](https://dearrow.ajay.app) for their
  community APIs.

This project is not affiliated with or endorsed by YouTube, Google, or the authors above.

---

## License

[GPL-3.0](LICENSE). This is a modified version of SmartTubeIOS; see [NOTICE](NOTICE).
A summary of the changes is in [CHANGELOG.md](CHANGELOG.md).
