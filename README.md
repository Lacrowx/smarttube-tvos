<div align="center">

<img src="docs/screenshots/icon.png" width="160" alt="SmartTube app icon"/>

# SmartTube for Apple TV

**A native YouTube client for Apple TV, built for the Siri Remote and the big screen.**<br/>
No ads. SponsorBlock and DeArrow built in. Up to 4K. Apple's own player.

[![Release](https://img.shields.io/github/v/release/Lacrowx/smarttube-tvos?label=release&color=17181a)](https://github.com/Lacrowx/smarttube-tvos/releases/latest)
[![CI](https://github.com/Lacrowx/smarttube-tvos/actions/workflows/pr.yml/badge.svg?branch=dev)](https://github.com/Lacrowx/smarttube-tvos/actions/workflows/pr.yml)
[![tvOS 27+](https://img.shields.io/badge/tvOS-27%2B-black?logo=apple)](#install)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

[Install](#install) · [Features](#features) · [Screenshots](#screenshots) · [Updates](#updates) · [Changelog](CHANGELOG.md) · [Discussions](https://github.com/Lacrowx/smarttube-tvos/discussions)

<img src="docs/screenshots/player.jpg" alt="The player with the More menu open and SponsorBlock segments marked in the progress bar"/>

<sub>SponsorBlock segments in Apple's progress bar: green for sponsors, yellow for self-promotion.</sub>

</div>

## Features

- **Apple's native player.** The tvOS transport bar, chapters, captions and audio menus, and every
  Siri Remote gesture you already know.
- **Up to 4K.** VP9 and HDR, a quality menu, and a display mode that matches each video's frame
  rate and HDR.
- **SponsorBlock.** Skip, show a Skip button or do nothing, for each category. Undo Skip goes back to
  what was skipped, right after it or later from the player's controls.
- **DeArrow.** Community titles instead of clickbait, and community thumbnails if you want them.
- **End cards and Up Next.** The creator's suggestions appear in a corner at the end of a video,
  and a countdown leads into the next one.
- **On your phone, too.** Turn on the phone page and scan a QR code to change settings, arrange Home,
  save a backup, and read comments and live chat on a phone in your network. No extra app.
- **Your YouTube account.** Subscriptions, history, playlists, likes and Watch Later. You sign in
  with a code on your phone, or use the app without an account.
- **In your language.** The app follows your Apple TV, in 16 languages.
- **No tracking.** No analytics and no crash reports. The app talks only to YouTube, SponsorBlock,
  DeArrow and AiSList's channel list on GitHub (when turned on) and, for updates, GitHub and
  atvloadly on your own network
  ([privacy policy](PRIVACY_POLICY.md)).

<details>
<summary><b>Full feature list</b></summary>

### Player
- Quality, playback speed, captions and audio tracks in the transport bar. Speed is remembered per
  channel, the caption track across videos
- Like, dislike, subscribe, and save to Watch Later or a playlist without leaving the video
- Related videos and the description one swipe down; comments with replies in a panel beside the
  video
- Audio-only mode, sleep timer, loop, shuffle and autoplay
- Optionally, Up on the remote jumps to the next chapter
- When a stream fails, the player tries other sources and continues where it stopped
- Stats for Nerds with the video ID, codec, resolution and bitrate

### Home, search and library
- Home with featured videos and the rows you want, in your order: Continue Watching, New from
  Subscriptions, Recommended, Shorts, Playlists, and rows of your own for a channel, a playlist or
  a topic. Card size, videos per line and the place of See All are up to you
- Continue Watching and New from Subscriptions in the Top Shelf, while SmartTube is in the top row of
  the Apple TV's Home Screen. Settings › Interface › Top Shelf has your other rows of Home as well, or mixes
  three of them into one, for example a recommendation first, then a video to continue, then one from your
  subscriptions. They are as new as the last time the app was open
- A Live page with the subscriptions that are streaming now and YouTube's live news, gaming and
  sports for a region of your choice; search and your own Home rows can show only live streams too
- Library with subscriptions, history, playlists and channels
- Native tvOS search with suggestions and filters
- Long-press a video to open its channel, subscribe, play it next, add it to the queue or save it
- Don't Recommend Channel hides a channel from Home, Subscriptions and Search
- Hide Shorts, live Shorts and premieres
- Hide AI Channels, off by default, leaves the channels on AiSList, a community list of channels with
  AI-generated videos, out of Home's suggestions, Search, Live and Related. Channels you subscribe to stay
- 4K and 8K badges on the videos YouTube marks; More 4K Badges, off by default, takes Related and
  part of Home's recommendations from a list where it marks more

### SponsorBlock and DeArrow
- An action per category, a minimum segment length and excluded channels
- Lookups send only part of a hash, not the video ID. DeArrow thumbnails are the exception, so they
  are a separate setting, off by default

### Settings
- Playback Check shows what is wrong when videos don't play, or play below 4K
- All of it on your phone as well, from a page the app serves in your network while it is open. It is
  off until you turn on Phone Page in Settings › Phone; the QR code is there and in the player's controls
- Parental controls: a PIN for Settings
- Theme, accent color and card size
- Channel Settings lists the speeds remembered per channel and the channels SponsorBlock leaves alone
- A default quality and audio language

</details>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/home.jpg" alt="Home with a featured video"/><br/><sub><b>Home</b>: featured videos, then rows you choose</sub></td>
    <td width="50%"><img src="docs/screenshots/related.jpg" alt="Related videos in the player"/><br/><sub><b>Related</b>: more videos, one swipe down in the player</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/end-cards.jpg" alt="A creator's end card in the corner of the player"/><br/><sub><b>End cards</b>: the creator's suggestions at the end of a video</sub></td>
    <td><img src="docs/screenshots/channel.jpg" alt="Channel page"/><br/><sub><b>Channels</b>: videos and Shorts, with a SponsorBlock switch per channel</sub></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/search.jpg" alt="Search"/><br/><sub><b>Search</b>: the native tvOS keyboard with suggestions and filters</sub></td>
    <td><img src="docs/screenshots/settings.jpg" alt="SponsorBlock settings"/><br/><sub><b>Settings</b>: an action for each SponsorBlock category</sub></td>
  </tr>
</table>

## Install

You need an Apple TV with **tvOS 27 or later** and an Apple ID; a free one is enough. 4K needs an
Apple TV 4K. SmartTube is not in the App Store, so you install it yourself, in one of two ways.

### With atvloadly (recommended)

[atvloadly](https://github.com/bitxeno/atvloadly) runs on a Mac, PC or home server in the same
network as your Apple TV. It signs SmartTube with your Apple ID, renews it before it expires and
installs updates. You don't need Xcode.

1. [Install atvloadly](https://github.com/bitxeno/atvloadly#installation). On a Mac with Homebrew:
   ```bash
   brew install --cask bitxeno/tap/atvloadly
   ```
2. On your Apple TV, open **Settings → Remotes and Devices → Remote App and Devices**. Then pair it
   in atvloadly.
3. In atvloadly, install SmartTube from this GitHub source:
   ```
   Lacrowx/smarttube-tvos
   ```

> [!TIP]
> atvloadly recommends a separate Apple ID for sideloading instead of your main one.

Other sideloading tools can use the unsigned `SmartTube-<version>.ipa` from the
[latest release](https://github.com/Lacrowx/smarttube-tvos/releases/latest).

### With Xcode

<details>
<summary>Build it yourself and install it with a free Apple ID</summary>

1. Clone the repository and open the workspace in Xcode 27 or later:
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

With a free account, you have to install the app again every 7 days.

</details>

## Updates

<img src="docs/screenshots/update.jpg" alt="The update screen with what changed and an Install Update button"/>

SmartTube looks for a new release once a day and shows what changed. **Install Update** then has
atvloadly install it. To set that up once:

1. [Install SmartTube with atvloadly](#with-atvloadly-recommended), from the GitHub source.
2. On a Mac or PC, click atvloadly's menu bar or tray icon, turn on **Allow LAN Access** under
   **Settings**, then quit and reopen it.

SmartTube finds atvloadly by itself. It closes during an update, so open it again afterwards. You can
also check for updates in **Settings → About**.

> [!WARNING]
> atvloadly has no password. Turn on LAN access only on a network you trust.

**Settings → About → Update Channel** chooses which updates you get:

- **Stable**, the default, gets releases: fewer, larger updates.
- **Beta** also gets betas: new features sooner, while they are still being tested.

atvloadly's own automatic updates follow the channel too. Going back to Stable keeps the beta you
have until a newer release comes out.

## Contributing

Issues and pull requests are welcome. Read [CONTRIBUTING.md](.github/CONTRIBUTING.md) first, and use
[Discussions](https://github.com/Lacrowx/smarttube-tvos/discussions) for questions and ideas.

<details>
<summary><b>Build and project layout</b></summary>

Open `SmartTube.xcworkspace` and run the **SmartTube tvOS** scheme on an Apple TV simulator. From
the command line, `just build-tvos` builds it for the simulator without signing, and `just ci` runs
the checks and unit tests. Run `just` to list all commands.

```
SmartTubeCore/         Swift package: models, InnerTube API, SponsorBlock, DeArrow, stores
SmartTubeTV/           Swift package: views, view models and playback, on top of SmartTubeCore
SmartTubeApp/          Xcode project: the tvOS app ("SmartTube tvOS") and its UI tests
SmartTube.xcworkspace/ Xcode workspace that references all three
```

Don't commit the team or bundle ID change Xcode makes in `project.pbxproj`.

The project this one was forked from also had an iPhone, iPad and Mac app. The last commit with it
is tagged `ios-app-final`. New work targets tvOS only.

</details>

## Credits

SmartTube for Apple TV is an independent project.

- [**SmartTube**](https://github.com/yuliskov/SmartTube) by Yurii Liskov and contributors: the
  original Android TV app this project is named after and inspired by.
- [**SmartTubeIOS**](https://github.com/milika/SmartTubeIOS) by Milika Delic and contributors: the
  Swift/SwiftUI app for iPhone, iPad, Mac and Apple TV that this project was forked from and that
  most of the code base comes from.
- [SponsorBlock](https://sponsor.ajay.app) and [DeArrow](https://dearrow.ajay.app) for their
  community APIs.
- [AiSList](https://github.com/Override92/AiSList) by Override92 for its list of channels with
  AI-generated videos ([CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/)). The app
  downloads the list when Hide AI Channels is on; it isn't part of this repository.

This project is not affiliated with or endorsed by YouTube, Google, or the authors above.
The videos in the screenshots belong to their creators, among them Kurzgesagt – In a Nutshell and
Blender Studio.

## License

[GPL-3.0](LICENSE). This is a modified version of SmartTubeIOS; see [NOTICE](NOTICE).
