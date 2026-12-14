<div align="center">

<img src="docs/screenshots/icon.png" width="200" alt="SmartTube app icon"/>

# SmartTube for Apple TV

**A native YouTube client for Apple TV, built for the Siri Remote and the big screen.**<br/>
No ads. SponsorBlock and DeArrow built in. Up to 4K. Apple's own player.

[![Release](https://img.shields.io/github/v/release/Lacrowx/smarttube-tvos?label=release&color=7b3f98)](https://github.com/Lacrowx/smarttube-tvos/releases/latest)
[![CI](https://github.com/Lacrowx/smarttube-tvos/actions/workflows/pr.yml/badge.svg?branch=dev)](https://github.com/Lacrowx/smarttube-tvos/actions/workflows/pr.yml)
[![tvOS 26+](https://img.shields.io/badge/tvOS-26%2B-black?logo=apple)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

<img src="docs/screenshots/player.jpg" alt="The player, with SponsorBlock segments marked in the progress bar and the More menu open"/>

</div>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/home.jpg" alt="Home"/><br/><sub><b>Home</b>: a featured video, then rows from your subscriptions, recommendations and history</sub></td>
    <td width="50%"><img src="docs/screenshots/related.jpg" alt="Related tab in the player"/><br/><sub><b>Related</b>: swipe down in the player for related videos, the description and comments</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/search.jpg" alt="Search"/><br/><sub><b>Search</b>: the native tvOS keyboard with suggestions and filters</sub></td>
    <td><img src="docs/screenshots/channel.jpg" alt="Channel page"/><br/><sub><b>Channels</b>: banner, videos and Shorts, and a per-channel SponsorBlock switch</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings.jpg" alt="SponsorBlock settings"/><br/><sub><b>Settings</b>: grouped by topic, with an action per SponsorBlock category</sub></td>
    <td valign="top"><br/><b>What the first shot shows</b><br/><sub>The coloured marks in the progress bar are SponsorBlock segments: green for sponsors, yellow for self-promotion. They fade in and out with Apple's transport bar.</sub></td>
  </tr>
</table>

## Highlights

| | |
|---|---|
| 📺 **Apple's native player** | The tvOS transport bar, chapters, captions and audio menus, Siri Remote gestures |
| 🎞️ **Up to 4K** | Including VP9 4K, a manual quality picker, and a display mode that matches each video's frame rate and HDR |
| ⏭️ **SponsorBlock** | Skip, show a Skip button or do nothing, per category. Segments are marked right in the progress bar |
| 🏷️ **DeArrow** | Community titles and thumbnails instead of clickbait |
| 🧭 **Related tab** | Related videos, the description and comments, one swipe down from the video |
| ⬆️ **Up for the next chapter** | Optionally, press Up on the remote to jump to the next chapter |
| ⚡ **Fast start** | The player gets ready at launch, so the first video starts sooner |
| 🚫 **No ads, no tracking** | No analytics and no crash reporting. Nothing leaves your Apple TV except requests to YouTube, SponsorBlock, DeArrow (when turned on) and, for updates, GitHub ([privacy policy](PRIVACY_POLICY.md)) |

<details>
<summary><b>Full feature list</b></summary>

### Playback
- Apple's native tvOS player (AVPlayerViewController) with the Liquid Glass transport bar
- Up to 4K, including VP9 4K; manual quality picker and a default quality setting
- Playback speed, remembered per channel when you change it in the player (Settings → Player); loop, shuffle,
  autoplay of the next video, sleep timer, audio-only mode
- Multi-track audio with a preferred-language setting
- Caption track selection, remembered across videos
- Up on the remote skips to the next chapter (Settings → Player)
- Resumes where it stopped if an error makes the video reload
- Stats for Nerds with the video ID, codec, resolution and bitrate

### Browsing
- Home built from your subscriptions, recommendations and history, with a featured video and "See All" rows you can turn on or off
- Library with subscriptions, history, playlists and channels; channel pages with videos and Shorts
- Related videos, description and comments in the player
- Native tvOS search with suggestions and filters
- Liquid Glass design, full Siri Remote and d-pad navigation

### Blocking
- No ads, no tracking, no analytics
- SponsorBlock with an action per category, a minimum segment length, excluded channels and segment markers in the progress bar
- DeArrow community titles and thumbnails

### Account and app
- Google sign-in with YouTube's TV device-code flow (scan a QR code or enter the code at yt.be/activate)
- Watch history, likes and subscriptions synced with your YouTube account
- Parental controls with a PIN
- Available in 16 languages

</details>

## Install

There is no App Store version. You build the app with Xcode and install it on your own Apple TV.
A free Apple ID is enough.

Every [release](https://github.com/Lacrowx/smarttube-tvos/releases) also has an unsigned
`SmartTube-<version>.ipa`. Sideloading tools that sign apps with your own Apple ID, such as
[atvloadly](https://github.com/bitxeno/atvloadly), can install it without Xcode.

<details>
<summary><b>Install on your Apple TV with a free Apple ID</b></summary>

1. Clone the repository and open the workspace:
   ```bash
   git clone https://github.com/Lacrowx/smarttube-tvos
   cd smarttube-tvos
   open SmartTube.xcworkspace
   ```
2. In Xcode, add your Apple ID under **Settings → Accounts**.
3. Select the **SmartTube tvOS** target → **Signing & Capabilities**, keep "Automatically manage
   signing" on, and pick your **Personal Team**.
4. Change the **Bundle Identifier** if Xcode says `com.lacrowx.smarttube` is taken (any unique
   ID, e.g. `com.yourname.smarttube`).
5. Pair your Apple TV with Xcode (**Window → Devices and Simulators**), pick it as the run
   destination and press Run.

With a free account the app has to be reinstalled every 7 days. No other keys are needed: sign-in
uses YouTube's TV device-code flow.

</details>

<details>
<summary><b>Build from source</b></summary>

Open `SmartTube.xcworkspace`, select the **SmartTube tvOS** scheme and run it on an Apple TV
simulator. From the command line, `just build-tvos` builds it for the simulator without signing,
and `just ci` runs the checks and unit tests. Run `just` to list all commands.

```
SmartTubeCore/         Swift package: models, InnerTube API, SponsorBlock, DeArrow, stores
SmartTubeTV/           Swift package: views, view models and playback, on top of SmartTubeCore
SmartTubeApp/          Xcode project: the tvOS app ("SmartTube tvOS") and its UI tests
SmartTube.xcworkspace/ Xcode workspace that references all three
```

Don't commit the team or bundle ID change Xcode makes in `project.pbxproj`.

The upstream project also shipped an iPhone, iPad and Mac app. It and its code paths have been
removed; the last commit that has the app is tagged `ios-app-final`. New work targets tvOS only.

</details>

## Updates

SmartTube looks for a new release once a day and shows what changed. **Install Update** then has
[atvloadly](https://github.com/bitxeno/atvloadly) install it. To set that up once:

1. Install [atvloadly](https://github.com/bitxeno/atvloadly#installation) on a Mac, PC or home
   server in the same network as your Apple TV. On a Mac or PC, click its menu bar or tray
   icon, turn on **Allow LAN Access** under **Settings**, then quit and reopen it. It has no
   password, so do this only on a network you trust.
2. Pair your Apple TV in atvloadly and install SmartTube from this GitHub source:
   ```
   Lacrowx/smarttube-tvos
   ```

That's all: SmartTube finds atvloadly by itself. You can also check for updates in
**Settings → About**.

**Update Channel** in **Settings → About** chooses which updates you get. **Stable**, the
default, gets releases: fewer, larger updates. **Beta** also gets betas, which come out more
often with new features that are still being tested. Both SmartTube and atvloadly's own
automatic updates follow the channel. Going back to Stable keeps the beta you have until a
newer release comes out.

## Requirements

| | Minimum |
|---|---|
| tvOS | 26.6 |
| Xcode | 26 |
| Swift | 6.0 |

## Contributing

Issues and pull requests are welcome. Read [CONTRIBUTING.md](.github/CONTRIBUTING.md) first, and use
[Discussions](https://github.com/Lacrowx/smarttube-tvos/discussions) for questions and ideas.
What changed in each version is in [CHANGELOG.md](CHANGELOG.md).

## Credits

SmartTube for Apple TV is an independent project.

- [**SmartTube**](https://github.com/yuliskov/SmartTube) by Yurii Liskov and contributors: the
  original Android TV app this project is named after and inspired by.
- [**SmartTubeIOS**](https://github.com/milika/SmartTubeIOS) by Milika Delic and contributors: the
  Swift/SwiftUI app for iPhone, iPad, Mac and Apple TV that this project was forked from and that
  most of the code base comes from.
- [SponsorBlock](https://sponsor.ajay.app) and [DeArrow](https://dearrow.ajay.app) for their
  community APIs.

This project is not affiliated with or endorsed by YouTube, Google, or the authors above.
The screenshots show videos by Kurzgesagt – In a Nutshell and Blender Studio.

## License

[GPL-3.0](LICENSE). This is a modified version of SmartTubeIOS; see [NOTICE](NOTICE).
