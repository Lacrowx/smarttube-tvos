# Changelog

All notable changes to SmartTube for Apple TV are documented here.

---

## [6.2] – 2026-12-24

SmartTube 6.2 lets you make the app your own, with a new sidebar and a Home you arrange yourself.
It plays videos and live streams in a new, more reliable way, with surround sound, and adds a Live
page, the Top Shelf, a page for your phone and a new icon.

**SmartTube now needs tvOS 27.** The app offers this update on tvOS 26 too, but it can't be
installed there. Update your Apple TV first, or stay on 6.1.1.

### Make it yours
- **Your Home.** Put the rows in your order and turn off the ones you don't need. Add rows of your
  own for a channel, a playlist or a topic, such as Cooking, and give them your own names. Choose
  the videos per line and whether See All comes first or last. It's all in Settings › Interface ›
  Home Layout, which replaces Home Rows
  ([7879819](https://github.com/Lacrowx/smarttube-tvos/commit/7879819),
   [227bba7](https://github.com/Lacrowx/smarttube-tvos/commit/227bba7))
- **Your sidebar.** A sidebar replaces the tab bar. It opens from the left edge, each part of the
  Library is a page of its own, and your account is at the bottom. Settings › Interface › Sidebar
  moves its entries, turns them off and pins channels, playlists and videos. The app opens on the
  top entry
  ([d411877](https://github.com/Lacrowx/smarttube-tvos/commit/d411877),
   [9e351ad](https://github.com/Lacrowx/smarttube-tvos/commit/9e351ad))
- **Add things where you find them.** Channel and playlist pages have Add to Home and Add to
  Sidebar, and a video's long-press menu has Add to Sidebar
  ([7879819](https://github.com/Lacrowx/smarttube-tvos/commit/7879819),
   [9e351ad](https://github.com/Lacrowx/smarttube-tvos/commit/9e351ad))
- **Your look.** One Card Size counts in the whole app, and High-Resolution Thumbnails is a switch
  of its own. Your accent colour is also on the new outline around the focused card and on the bar
  of a watched video. The old list with one video per line is gone
  ([a2b23c8](https://github.com/Lacrowx/smarttube-tvos/commit/a2b23c8),
   [0d74505](https://github.com/Lacrowx/smarttube-tvos/commit/0d74505),
   [f6b2b59](https://github.com/Lacrowx/smarttube-tvos/commit/f6b2b59))
- **See it before you leave Settings.** Home Layout, Sidebar, Top Shelf and Interface show a small
  drawing of the app that follows every setting as you change it
  ([f6b2b59](https://github.com/Lacrowx/smarttube-tvos/commit/f6b2b59),
   [b589157](https://github.com/Lacrowx/smarttube-tvos/commit/b589157),
   [6c51f17](https://github.com/Lacrowx/smarttube-tvos/commit/6c51f17))

### On your phone
- Turn on Phone Page in Settings › Phone and scan the QR code there, or later the one in the
  player's controls. A page opens in your phone's browser with the comments or live chat of the
  video that plays, all settings, and your Home and sidebar to arrange. There is no app to install
  and nothing to sign in to
  ([201d2f3](https://github.com/Lacrowx/smarttube-tvos/commit/201d2f3),
   [5e53cda](https://github.com/Lacrowx/smarttube-tvos/commit/5e53cda))
- **It stays in your network.** Your Apple TV serves the page itself while SmartTube is open, and
  only to devices nearby that have the key in the QR code. Your phone never gets your YouTube
  sign-in. The page is off until you turn it on. It uses plain HTTP, so use it only in a network
  you trust
  ([201d2f3](https://github.com/Lacrowx/smarttube-tvos/commit/201d2f3),
   [801fd18](https://github.com/Lacrowx/smarttube-tvos/commit/801fd18))
- **Backup.** Save all settings, your Home, your sidebar and your channel lists to a file, and
  restore them later or on another Apple TV. Your PIN is not in the file
  ([ff7fd37](https://github.com/Lacrowx/smarttube-tvos/commit/ff7fd37),
   [ed8609f](https://github.com/Lacrowx/smarttube-tvos/commit/ed8609f))

### New
- **Live page.** The sidebar has a Live entry with your subscriptions that are streaming now, then
  YouTube's live streams, news, gaming and sports for a region of your choice. Search and your own
  topic rows on Home can show only live streams, too
  ([ab32186](https://github.com/Lacrowx/smarttube-tvos/commit/ab32186),
   [40d110a](https://github.com/Lacrowx/smarttube-tvos/commit/40d110a))
- **Top Shelf.** While SmartTube is in the top row of the Home Screen, the area above the apps
  shows Continue Watching and New from Subscriptions, and picking a video plays it. Settings ›
  Interface › Top Shelf has more rows, or mixes three of them into one. It shows what was there
  the last time SmartTube was open
  ([6c51f17](https://github.com/Lacrowx/smarttube-tvos/commit/6c51f17))
- **5.1 surround sound** in Dolby Digital Plus or Dolby Digital, when your Apple TV's sound output
  has more than two channels. Many videos have it without a sign-in, more of them with one.
  Settings › Player › Surround Sound turns it off
  ([8aa166d](https://github.com/Lacrowx/smarttube-tvos/commit/8aa166d),
   [d384fd5](https://github.com/Lacrowx/smarttube-tvos/commit/d384fd5),
   [86a531b](https://github.com/Lacrowx/smarttube-tvos/commit/86a531b),
   [9b72e5b](https://github.com/Lacrowx/smarttube-tvos/commit/9b72e5b))
- **4K and 8K badges** on the videos YouTube marks. Related videos are rarely marked, so More 4K
  Badges in Settings › Feeds takes them from another list, which also suggests other videos. It is
  off by default and needs a sign-in
  ([4f748f0](https://github.com/Lacrowx/smarttube-tvos/commit/4f748f0),
   [2bc5af9](https://github.com/Lacrowx/smarttube-tvos/commit/2bc5af9))
- **Hide AI Channels** leaves the channels on AiSList, a community list of channels with
  AI-generated videos, out of Home's suggestions, Search, Live and Related. Channels you subscribe
  to stay. It is off by default, in Settings › Feeds
  ([eac3355](https://github.com/Lacrowx/smarttube-tvos/commit/eac3355),
   [334f617](https://github.com/Lacrowx/smarttube-tvos/commit/334f617))
- **Quicker sign-in.** Sign in with iPhone or iPad opens Google's page on a device near your Apple
  TV, with the code already filled in. When you close that page, your Apple TV says that signing
  in failed. You can ignore that, you're signed in. The QR code and the typed code are still there
  ([428839f](https://github.com/Lacrowx/smarttube-tvos/commit/428839f))
- **A new app icon**
  ([60d432d](https://github.com/Lacrowx/smarttube-tvos/commit/60d432d))

### Playback
- **A new way to play videos and live streams.** They now start with YouTube's own way of
  streaming, and everything SmartTube could do before is still there as a backup. If a stream
  fails, the next one takes over where the video stopped. Live streams, which had stopped playing
  for many, work again
  ([3a4c37c](https://github.com/Lacrowx/smarttube-tvos/commit/3a4c37c),
   [0eb2f0e](https://github.com/Lacrowx/smarttube-tvos/commit/0eb2f0e),
   [8ab78c7](https://github.com/Lacrowx/smarttube-tvos/commit/8ab78c7))
- When a video can't play, or not in full quality, and signing in would help, the player offers it
  right there. The video then goes on where it was. After Not Now it doesn't ask about the quality
  again for a day
  ([7a65da0](https://github.com/Lacrowx/smarttube-tvos/commit/7a65da0))
- **The best picture without a setting.** Video Codec is gone from Settings › Player. SmartTube now
  picks the best picture your Apple TV can decode and your TV can show. Where several are equally
  good, it takes AV1, which needs the least data, if your Apple TV decodes it. If you had chosen
  H.264, your default quality is now 1080p at most, which you can change in Settings › Player
  ([6d09aeb](https://github.com/Lacrowx/smarttube-tvos/commit/6d09aeb),
   [fec017b](https://github.com/Lacrowx/smarttube-tvos/commit/fec017b))
- Less waiting when something goes wrong: a stream that stays silent is given up after about 10
  seconds instead of more than 30, and a video whose server is slow or fails moves to another one
  without a reload
  ([216d26a](https://github.com/Lacrowx/smarttube-tvos/commit/216d26a),
   [cb5024c](https://github.com/Lacrowx/smarttube-tvos/commit/cb5024c),
   [f5a5147](https://github.com/Lacrowx/smarttube-tvos/commit/f5a5147))
- A video paused for more than six hours, or a very long one, goes on without loading again
  ([25e50b8](https://github.com/Lacrowx/smarttube-tvos/commit/25e50b8))
- Videos go on after your router reconnects or your network changes, instead of hanging
  ([c05f145](https://github.com/Lacrowx/smarttube-tvos/commit/c05f145))
- Preferred Audio Language works: a video that has your language now starts in it. The list has 27
  languages instead of eight. Everyone starts at Original, so pick your language again if you had
  set one
  ([fcec76f](https://github.com/Lacrowx/smarttube-tvos/commit/fcec76f),
   [b154554](https://github.com/Lacrowx/smarttube-tvos/commit/b154554))
- With Match Content on, a video waits until your TV has switched its mode, so you no longer miss
  the first seconds
  ([e6c62df](https://github.com/Lacrowx/smarttube-tvos/commit/e6c62df))
- Every video gets its own frame rate and HDR mode. Before, one could now and then play in the
  mode of the video before it
  ([3cdf57b](https://github.com/Lacrowx/smarttube-tvos/commit/3cdf57b))
- Films in 23.976 fps play at exactly that rate. Before, the TV switched to 24 Hz and repeated a
  frame every 42 seconds
  ([12f2c0e](https://github.com/Lacrowx/smarttube-tvos/commit/12f2c0e),
   [5e22a40](https://github.com/Lacrowx/smarttube-tvos/commit/5e22a40))
- The TV switches its mode less often: once instead of twice when the app starts with a video, not
  between two videos or after closing one if it doesn't have to, and not at all for Shorts
  ([ccffc75](https://github.com/Lacrowx/smarttube-tvos/commit/ccffc75),
   [7742f86](https://github.com/Lacrowx/smarttube-tvos/commit/7742f86),
   [4492752](https://github.com/Lacrowx/smarttube-tvos/commit/4492752))
- A video that starts while the HDMI connection is being set up again keeps HDR
  ([86e57d8](https://github.com/Lacrowx/smarttube-tvos/commit/86e57d8))
- Keep Up with Live no longer takes you back to live after you rewind a live stream yourself
  ([edb1f16](https://github.com/Lacrowx/smarttube-tvos/commit/edb1f16))
- The sound is no longer sometimes the version with levelled volume, and the player no longer
  picks audio your Apple TV can't play, such as Eclipsa Audio
  ([7d3f2d0](https://github.com/Lacrowx/smarttube-tvos/commit/7d3f2d0),
   [a25a1ed](https://github.com/Lacrowx/smarttube-tvos/commit/a25a1ed))
- VP9 videos cope with a slow connection: they adapt their quality to it and move to a faster
  server
  ([99eba06](https://github.com/Lacrowx/smarttube-tvos/commit/99eba06),
   [f34288b](https://github.com/Lacrowx/smarttube-tvos/commit/f34288b))
- Streams no longer fail now and then because another program used the same port
  ([bca7b6a](https://github.com/Lacrowx/smarttube-tvos/commit/bca7b6a))
- With a fixed quality, a video no longer loads up to a gigabyte that is never played
  ([e6e02bc](https://github.com/Lacrowx/smarttube-tvos/commit/e6e02bc))
- Auto quality no longer loads more than you can see: it ends at 4K, or at 1080p when your Apple TV
  sends 1080p to the TV
  ([596e7c6](https://github.com/Lacrowx/smarttube-tvos/commit/596e7c6),
   [6d09aeb](https://github.com/Lacrowx/smarttube-tvos/commit/6d09aeb),
   [dd31652](https://github.com/Lacrowx/smarttube-tvos/commit/dd31652))
- A paused video stays paused when a quality change fails, and a video playing in 360p goes on
  when switching to a better stream fails
  ([ab4f794](https://github.com/Lacrowx/smarttube-tvos/commit/ab4f794),
   [461170d](https://github.com/Lacrowx/smarttube-tvos/commit/461170d))
- A video no longer sometimes starts at the position of the one before
  ([1e4d26d](https://github.com/Lacrowx/smarttube-tvos/commit/1e4d26d))
- Audio-only starts where you left off in every video, keeps the quality after the video failed
  and keeps a Hebrew audio track
  ([b87c463](https://github.com/Lacrowx/smarttube-tvos/commit/b87c463),
   [8714dcf](https://github.com/Lacrowx/smarttube-tvos/commit/8714dcf),
   [2ec3821](https://github.com/Lacrowx/smarttube-tvos/commit/2ec3821))
- Shuffle respects Autoplay and shows the same countdown
  ([93874ec](https://github.com/Lacrowx/smarttube-tvos/commit/93874ec))
- No more loading spinner over an error message
  ([1bf03d7](https://github.com/Lacrowx/smarttube-tvos/commit/1bf03d7))

### Home and search
- A video you start shows in Continue Watching as soon as you close it, at the right position,
  also when you opened it from Search or the featured videos
  ([a528c07](https://github.com/Lacrowx/smarttube-tvos/commit/a528c07))
- Search, and Home without a sign-in, show results for your country instead of the US
  ([ff690b9](https://github.com/Lacrowx/smarttube-tvos/commit/ff690b9))
- Hide Video Premieres and Hide Live Shorts work everywhere. Upcoming videos show their start
  time, in your time zone
  ([0ecd0e1](https://github.com/Lacrowx/smarttube-tvos/commit/0ecd0e1),
   [fc6b388](https://github.com/Lacrowx/smarttube-tvos/commit/fc6b388))
- Live streams say how many people are watching, and view counts are shortened the way your
  language does it, such as 2 Mio. in German
  ([ec12006](https://github.com/Lacrowx/smarttube-tvos/commit/ec12006),
   [d0659b6](https://github.com/Lacrowx/smarttube-tvos/commit/d0659b6))
- Thumbnails no longer stay on the loading spinner
  ([b189e07](https://github.com/Lacrowx/smarttube-tvos/commit/b189e07))
- The Shorts filter on a channel page shows only Shorts
  ([a7dd780](https://github.com/Lacrowx/smarttube-tvos/commit/a7dd780))
- A channel's banner reaches the edges of the screen, and the buttons on channel pages and in
  search have more room, so a focused card no longer covers them
  ([f7aa7ce](https://github.com/Lacrowx/smarttube-tvos/commit/f7aa7ce),
   [f3c3233](https://github.com/Lacrowx/smarttube-tvos/commit/f3c3233))
- The duration and LIVE badges are readable in the light theme, and so are the main buttons in
  both themes, also with a yellow or mint accent colour
  ([df58308](https://github.com/Lacrowx/smarttube-tvos/commit/df58308),
   [4bca73b](https://github.com/Lacrowx/smarttube-tvos/commit/4bca73b))
- In Arabic, Left goes to the next featured video
  ([03d506c](https://github.com/Lacrowx/smarttube-tvos/commit/03d506c))

### Account and library
- The list of channels has all your subscriptions, not only those with a new video, and shows them
  as cards, like in search results
  ([c3c2295](https://github.com/Lacrowx/smarttube-tvos/commit/c3c2295),
   [7e7ca4c](https://github.com/Lacrowx/smarttube-tvos/commit/7e7ca4c))
- After a longer break, Home and the Library no longer load as if you were signed out
  ([cc641bb](https://github.com/Lacrowx/smarttube-tvos/commit/cc641bb))
- A video you move to another playlist leaves the open page of the old one
  ([df5bf18](https://github.com/Lacrowx/smarttube-tvos/commit/df5bf18))
- The sign-in screen fits on the screen, and its address is readable in the light theme
  ([1f5a42e](https://github.com/Lacrowx/smarttube-tvos/commit/1f5a42e))
- With a PIN for Settings, the channel switcher asks for it again after you leave the app
  ([6dc807e](https://github.com/Lacrowx/smarttube-tvos/commit/6dc807e))

### Language and settings
- The Player page is in groups, and When a Video Ends replaces the switches for Loop, Autoplay and
  Shuffle. If you had Shuffle on with Autoplay off, it is now Stop
  ([12e8b16](https://github.com/Lacrowx/smarttube-tvos/commit/12e8b16))
- Channel Settings lists the speeds saved per channel and the channels SponsorBlock leaves alone
  ([358175c](https://github.com/Lacrowx/smarttube-tvos/commit/358175c))
- Playback Check shows whether Match Content is on in your Apple TV's settings
  ([2039b28](https://github.com/Lacrowx/smarttube-tvos/commit/2039b28))
- The question before a reset names everything it removes
  ([c708fd7](https://github.com/Lacrowx/smarttube-tvos/commit/c708fd7))
- Back no longer leaves the app on settings pages without entries
  ([73e605a](https://github.com/Lacrowx/smarttube-tvos/commit/73e605a))
- The theme goes back to System without a restart
  ([a6292a1](https://github.com/Lacrowx/smarttube-tvos/commit/a6292a1))
- Playback Speed shows both decimals, such as 1.25×
  ([42881e5](https://github.com/Lacrowx/smarttube-tvos/commit/42881e5))

[All changes since 6.1.1](https://github.com/Lacrowx/smarttube-tvos/compare/v6.1.1...v6.2)

---

## [6.1.1] – 2026-12-20

SmartTube 6.1.1 puts DeArrow titles and thumbnails on every screen, makes the search filters work
and Liquid Glass consistent across the app, and fixes many bugs in the player, on Home and in the
Library. I also rebuilt the inside of the player and everything that reads YouTube's answers,
which makes the app easier to maintain and to add to.

### New
- DeArrow titles and thumbnails show everywhere: on Home, in search, channels, playlists and the
  Library, in Related and Up Next, on the end cards and in the player. Settings › SponsorBlock &
  DeArrow turns them on
  ([f14dc38](https://github.com/Lacrowx/smarttube-tvos/commit/f14dc38))
- Search filters are drop-downs above the results (Sort by, Upload date, Type, Duration). Picking
  one searches again at once
  ([3eb2961](https://github.com/Lacrowx/smarttube-tvos/commit/3eb2961))
- The screens that still used dark boxes now sit on Liquid Glass like the rest of the app: the
  player's title and Stats for Nerds, toasts, the end-screen bubble, the comments, description and
  related panels, the sign-in and update screens, the PIN keypad and the channel switcher.
  Captions use the caption style chosen in Settings › Accessibility
  ([d603688](https://github.com/Lacrowx/smarttube-tvos/commit/d603688))
- Each chapter in the player's Chapters tab has a preview image
  ([a35912d](https://github.com/Lacrowx/smarttube-tvos/commit/a35912d))
- Settings › Home & Feeds › Home Rows has a Featured Videos switch that takes the large video off
  the top of Home
  ([8c351f7](https://github.com/Lacrowx/smarttube-tvos/commit/8c351f7),
   [1f33723](https://github.com/Lacrowx/smarttube-tvos/commit/1f33723),
   closes [#22](https://github.com/Lacrowx/smarttube-tvos/issues/22))
- Shorts from channels you subscribe to come first in the Shorts row on Home
  ([f37bf7a](https://github.com/Lacrowx/smarttube-tvos/commit/f37bf7a))
- Hide Shorts is now the only switch for Shorts. If you had turned off only the Shorts row on
  Home, it is back until you turn on Hide Shorts
  ([9826f47](https://github.com/Lacrowx/smarttube-tvos/commit/9826f47))
- When YouTube sends something the app can't read, it keeps that answer on your Apple TV, without
  account names, session IDs or IP addresses. Settings › Playback Check › Record YouTube Answers
  keeps every answer, to find out why something went wrong
  ([06b9f7d](https://github.com/Lacrowx/smarttube-tvos/commit/06b9f7d),
   [7dc68e9](https://github.com/Lacrowx/smarttube-tvos/commit/7dc68e9))
- Stats for Nerds shows the last steps of a video's load: what was tried and how it ended
  ([514de2f](https://github.com/Lacrowx/smarttube-tvos/commit/514de2f))

### Playback
- The picture keeps moving while you fast-forward or rewind AV1 videos
  ([257bcda](https://github.com/Lacrowx/smarttube-tvos/commit/257bcda),
   closes [#21](https://github.com/Lacrowx/smarttube-tvos/issues/21))
- Some videos that stopped with "Unable to play this video" now play when you are signed in
  ([787b093](https://github.com/Lacrowx/smarttube-tvos/commit/787b093))
- The remote reacts at once after you leave a video, instead of holding presses back for a few
  seconds
  ([6028dbb](https://github.com/Lacrowx/smarttube-tvos/commit/6028dbb))
- The video's thumbnail fills the screen while it loads
  ([f2bec37](https://github.com/Lacrowx/smarttube-tvos/commit/f2bec37))
- When a stream fails, the next one starts clean and in the quality you picked, and no source is
  asked twice
  ([21fd6db](https://github.com/Lacrowx/smarttube-tvos/commit/21fd6db),
   [30b93bd](https://github.com/Lacrowx/smarttube-tvos/commit/30b93bd))
- Going back to a quality you picked before no longer reloads the video
  ([afeedc7](https://github.com/Lacrowx/smarttube-tvos/commit/afeedc7))
- A video you leave before it starts keeps its saved position, and so does one you start while
  another is still loading
  ([0a87ab1](https://github.com/Lacrowx/smarttube-tvos/commit/0a87ab1),
   [6c94c11](https://github.com/Lacrowx/smarttube-tvos/commit/6c94c11))
- A video goes on where it was after you open a page over it, and nothing starts playing under
  that page, not even after Siri or a call
  ([7ae11a1](https://github.com/Lacrowx/smarttube-tvos/commit/7ae11a1),
   [a48a22c](https://github.com/Lacrowx/smarttube-tvos/commit/a48a22c))
- A seek no longer moves the next video, and a reload no longer moves the same video when you open
  it again
  ([3ee35c3](https://github.com/Lacrowx/smarttube-tvos/commit/3ee35c3),
   [24fb49a](https://github.com/Lacrowx/smarttube-tvos/commit/24fb49a))
- Closing a video the moment you open it no longer keeps it from opening again
  ([c585c7f](https://github.com/Lacrowx/smarttube-tvos/commit/c585c7f))
- Audio-only keeps your position, stays paused when the video was paused and remembers a quality
  you pick meanwhile. When it fails at the start, the picture comes back at your saved position
  and in full quality
  ([1175810](https://github.com/Lacrowx/smarttube-tvos/commit/1175810),
   [77ed248](https://github.com/Lacrowx/smarttube-tvos/commit/77ed248))
- Turning audio-only off right before the next video no longer brings the last one back
  ([79eb96d](https://github.com/Lacrowx/smarttube-tvos/commit/79eb96d))
- Chapters are no longer listed twice, and new ones show right away when you open a video again
  ([a76fe65](https://github.com/Lacrowx/smarttube-tvos/commit/a76fe65),
   [9074b75](https://github.com/Lacrowx/smarttube-tvos/commit/9074b75),
   [0150b10](https://github.com/Lacrowx/smarttube-tvos/commit/0150b10))
- A video you open again keeps its related videos, description and skipped segments when a request
  fails
  ([0cb008b](https://github.com/Lacrowx/smarttube-tvos/commit/0cb008b))
- Videos from blocked channels stay out of Related and no longer play by themselves
  ([60e6024](https://github.com/Lacrowx/smarttube-tvos/commit/60e6024))
- Playing a video from the queue's page no longer deletes the queue's hidden Shorts
  ([e453589](https://github.com/Lacrowx/smarttube-tvos/commit/e453589))
- Now Playing no longer shows the last video's picture for the next one
  ([a4c4525](https://github.com/Lacrowx/smarttube-tvos/commit/a4c4525))
- Audio and subtitles are no longer picked in a language whose code only starts the same, and
  subtitles without a name show their language
  ([7006a31](https://github.com/Lacrowx/smarttube-tvos/commit/7006a31),
   [a44641a](https://github.com/Lacrowx/smarttube-tvos/commit/a44641a))
- Streams are no longer refused because their address was encoded a second time
  ([77a2710](https://github.com/Lacrowx/smarttube-tvos/commit/77a2710))
- Jumping around in some 4K videos no longer cancels a part that is still needed
  ([7b871c9](https://github.com/Lacrowx/smarttube-tvos/commit/7b871c9))
- Scrub previews keep loading when the clock is set back
  ([bb9da98](https://github.com/Lacrowx/smarttube-tvos/commit/bb9da98))
- Shorts stay paused when you leave the app
  ([afdb5c3](https://github.com/Lacrowx/smarttube-tvos/commit/afdb5c3))
- Up and Down switch Shorts opened from a channel
  ([c333e94](https://github.com/Lacrowx/smarttube-tvos/commit/c333e94))
- Closing the player during a swipe no longer loads the next Short
  ([87bb966](https://github.com/Lacrowx/smarttube-tvos/commit/87bb966))

### Player controls
- Back hides Stats for Nerds before it closes the player, and the stats name the stream that
  plays, not the one before it
  ([cb1fdc4](https://github.com/Lacrowx/smarttube-tvos/commit/cb1fdc4),
   [f052862](https://github.com/Lacrowx/smarttube-tvos/commit/f052862))
- Up and Down reach the end cards, and a click is no longer lost while a thumb rests on the touch
  surface
  ([3702e38](https://github.com/Lacrowx/smarttube-tvos/commit/3702e38))
- Long comments scroll with Down and Up instead of getting stuck
  ([37f65ae](https://github.com/Lacrowx/smarttube-tvos/commit/37f65ae))
- The player's menus always belong to the video that plays, and Shuffle Queue stays in the More
  menu
  ([3467fe7](https://github.com/Lacrowx/smarttube-tvos/commit/3467fe7))

### Home and search
- Channel and playlist searches show their results, in their own rows above the videos
  ([e3010d5](https://github.com/Lacrowx/smarttube-tvos/commit/e3010d5))
- The Duration filter finds the right videos again (under 3, 3 – 20, over 20 minutes), and Shorts
  is a new type
  ([e3010d5](https://github.com/Lacrowx/smarttube-tvos/commit/e3010d5),
   [b4a9d8e](https://github.com/Lacrowx/smarttube-tvos/commit/b4a9d8e))
- Search results no longer end early, for example with an upload date filter, and stay in place
  after a page that failed once
  ([25c0549](https://github.com/Lacrowx/smarttube-tvos/commit/25c0549),
   [8072760](https://github.com/Lacrowx/smarttube-tvos/commit/8072760),
   [085a211](https://github.com/Lacrowx/smarttube-tvos/commit/085a211))
- Try Again searches again when nothing was found, and a search of only spaces no longer shows an
  empty result
  ([710fd2b](https://github.com/Lacrowx/smarttube-tvos/commit/710fd2b),
   [f571222](https://github.com/Lacrowx/smarttube-tvos/commit/f571222))
- Videos you watched to the end stay out of Continue Watching
  ([3737c80](https://github.com/Lacrowx/smarttube-tvos/commit/3737c80))
- Home loads its feeds only once at launch and keeps the last feed on screen when a refresh finds
  no connection
  ([b159bf7](https://github.com/Lacrowx/smarttube-tvos/commit/b159bf7),
   [909dfa0](https://github.com/Lacrowx/smarttube-tvos/commit/909dfa0))
- The featured videos move on by themselves once they have loaded, and their artwork starts at the
  very top of Home
  ([76d6587](https://github.com/Lacrowx/smarttube-tvos/commit/76d6587),
   [5073c49](https://github.com/Lacrowx/smarttube-tvos/commit/5073c49))
- Feeds keep loading their own videos as you scroll, and some lists that ended early now load
  their next page
  ([6afed19](https://github.com/Lacrowx/smarttube-tvos/commit/6afed19),
   [e9061ab](https://github.com/Lacrowx/smarttube-tvos/commit/e9061ab))
- A channel's videos show the channel's name, views and date, and more videos elsewhere show their
  date
  ([b023c2c](https://github.com/Lacrowx/smarttube-tvos/commit/b023c2c),
   [9aea468](https://github.com/Lacrowx/smarttube-tvos/commit/9aea468),
   [72c7b32](https://github.com/Lacrowx/smarttube-tvos/commit/72c7b32),
   [6afed19](https://github.com/Lacrowx/smarttube-tvos/commit/6afed19))
- Channel pages show the subscriber count and description again
  ([72c7b32](https://github.com/Lacrowx/smarttube-tvos/commit/72c7b32))
- Skip Sponsors and Subscribe on a channel page sit next to the filter chips, where the remote
  reaches them, and choosing a chip keeps the focus on it
  ([9b92dd1](https://github.com/Lacrowx/smarttube-tvos/commit/9b92dd1),
   [0967020](https://github.com/Lacrowx/smarttube-tvos/commit/0967020))
- A channel without Shorts says so, and channels and playlists say when your settings hide every
  video
  ([0681e30](https://github.com/Lacrowx/smarttube-tvos/commit/0681e30),
   [a8ca5f7](https://github.com/Lacrowx/smarttube-tvos/commit/a8ca5f7))
- Leaving a channel page stops its loading, and Retry fetches the page that failed instead of
  starting over
  ([0d3c427](https://github.com/Lacrowx/smarttube-tvos/commit/0d3c427),
   [85090c6](https://github.com/Lacrowx/smarttube-tvos/commit/85090c6))
- Pictures that were missing in Now Playing, Up Next and on some pages are back
  ([6faa4ee](https://github.com/Lacrowx/smarttube-tvos/commit/6faa4ee),
   [860fb56](https://github.com/Lacrowx/smarttube-tvos/commit/860fb56))
- Not Interested no longer hides a related video instead of the one that plays, and an @ in a
  title is no longer taken for the channel
  ([860fb56](https://github.com/Lacrowx/smarttube-tvos/commit/860fb56))
- Blocking a channel no longer hides other channels with the same name
  ([c76946a](https://github.com/Lacrowx/smarttube-tvos/commit/c76946a))
- View counts of a billion and more show as B
  ([4c52804](https://github.com/Lacrowx/smarttube-tvos/commit/4c52804))

### Account and library
- Renewing your sign-in no longer ends the watch history of the video that plays, and no longer
  brings back an account you just left
  ([ead5289](https://github.com/Lacrowx/smarttube-tvos/commit/ead5289),
   [4abb713](https://github.com/Lacrowx/smarttube-tvos/commit/4abb713))
- A cancelled sign-in stays cancelled
  ([486f9a2](https://github.com/Lacrowx/smarttube-tvos/commit/486f9a2))
- Switching the account's channel closes the pages of the last one
  ([61521c3](https://github.com/Lacrowx/smarttube-tvos/commit/61521c3))
- Clearing the watch history empties Continue Watching and the History section at once
  ([b159bf7](https://github.com/Lacrowx/smarttube-tvos/commit/b159bf7),
   [13e0c15](https://github.com/Lacrowx/smarttube-tvos/commit/13e0c15))
- The Library says when a section failed to load and offers Try Again, and shows a spinner while
  the next page loads
  ([ab255b7](https://github.com/Lacrowx/smarttube-tvos/commit/ab255b7),
   [f04ed9f](https://github.com/Lacrowx/smarttube-tvos/commit/f04ed9f))
- Signed out, the Library shows the current queue, and channels you follow or unfollow at once
  ([a8ca5f7](https://github.com/Lacrowx/smarttube-tvos/commit/a8ca5f7),
   [13e0c15](https://github.com/Lacrowx/smarttube-tvos/commit/13e0c15))
- Subscribing to a channel loads its videos into Subscriptions, and a long channel list loads its
  pictures a few at a time
  ([227cd88](https://github.com/Lacrowx/smarttube-tvos/commit/227cd88))
- Long playlists keep loading after you come back from a video, and a playlist keeps its spinner
  while it reloads
  ([41101d8](https://github.com/Lacrowx/smarttube-tvos/commit/41101d8),
   [7c9957a](https://github.com/Lacrowx/smarttube-tvos/commit/7c9957a))
- A video you just added to Watch Later can be removed again
  ([1b1ccde](https://github.com/Lacrowx/smarttube-tvos/commit/1b1ccde))
- Move to Playlist shows only when the video can be moved, instead of leaving a copy behind, and
  copying or moving says how it went
  ([cc17420](https://github.com/Lacrowx/smarttube-tvos/commit/cc17420),
   [d95552f](https://github.com/Lacrowx/smarttube-tvos/commit/d95552f))
- The playlist picker offers Try Again when the playlists don't load, and Cancel no longer covers
  its title
  ([75d98ee](https://github.com/Lacrowx/smarttube-tvos/commit/75d98ee),
   [f123e3d](https://github.com/Lacrowx/smarttube-tvos/commit/f123e3d),
   [0793e48](https://github.com/Lacrowx/smarttube-tvos/commit/0793e48),
   [7903b19](https://github.com/Lacrowx/smarttube-tvos/commit/7903b19))
- Playlist cards no longer offer actions that only work for videos
  ([c410acc](https://github.com/Lacrowx/smarttube-tvos/commit/c410acc))

### Language and settings
- Texts that still showed in English are translated, such as the Home row titles, the Library
  chips, filters, codec and display choices, video ages, view counts and error messages
  ([021dcf4](https://github.com/Lacrowx/smarttube-tvos/commit/021dcf4),
   [e90efa6](https://github.com/Lacrowx/smarttube-tvos/commit/e90efa6),
   [d603688](https://github.com/Lacrowx/smarttube-tvos/commit/d603688))
- Corrected wrong translations, most of them in Croatian and Serbian
  ([bcf746f](https://github.com/Lacrowx/smarttube-tvos/commit/bcf746f))
- Back in the tab bar closes the open page first, in Settings, Home and Library, and leaves the
  app only from the top
  ([b62eeb5](https://github.com/Lacrowx/smarttube-tvos/commit/b62eeb5))
- Settings pickers open as a page, so Back returns to the category
  ([d603688](https://github.com/Lacrowx/smarttube-tvos/commit/d603688))
- With a PIN set, Settings locks again as soon as you leave the app
  ([e7fb9e4](https://github.com/Lacrowx/smarttube-tvos/commit/e7fb9e4))
- Labels in Settings stay readable with any accent colour
  ([fef9b4e](https://github.com/Lacrowx/smarttube-tvos/commit/fef9b4e))
- An update channel you pick while the last choice is still being sent is no longer lost
  ([aeb875c](https://github.com/Lacrowx/smarttube-tvos/commit/aeb875c))

### Stability
- Fixed four crashes: when one request failed just as another one started, on an invalid video
  date, on an unexpected answer to search suggestions, and when a better stream fails right after
  the start
  ([db8f940](https://github.com/Lacrowx/smarttube-tvos/commit/db8f940),
   [6afed19](https://github.com/Lacrowx/smarttube-tvos/commit/6afed19),
   [849c601](https://github.com/Lacrowx/smarttube-tvos/commit/849c601),
   [f9296c9](https://github.com/Lacrowx/smarttube-tvos/commit/f9296c9))
- Home and the player each keep their own session with YouTube, Home keeps its session from page
  to page, and both start new ones when the network comes back
  ([52106fa](https://github.com/Lacrowx/smarttube-tvos/commit/52106fa),
   [85259d4](https://github.com/Lacrowx/smarttube-tvos/commit/85259d4),
   [dbff0a6](https://github.com/Lacrowx/smarttube-tvos/commit/dbff0a6))
- Videos loaded ahead are no longer pushed out of the cache by lookups that find nothing
  ([1e300e4](https://github.com/Lacrowx/smarttube-tvos/commit/1e300e4))
- A stream that fails only clears the saved qualities of its own source
  ([26501c9](https://github.com/Lacrowx/smarttube-tvos/commit/26501c9))

### Under the hood
- The player is rebuilt from small, separate parts. YouTube offers a video in several formats, and
  the code for each used to be tangled up with the rest. Now I can fix or add one without breaking
  the others
  ([07b6efb](https://github.com/Lacrowx/smarttube-tvos/commit/07b6efb),
   [4e6fd27](https://github.com/Lacrowx/smarttube-tvos/commit/4e6fd27),
   [5bfdcc0](https://github.com/Lacrowx/smarttube-tvos/commit/5bfdcc0),
   [f1cdd31](https://github.com/Lacrowx/smarttube-tvos/commit/f1cdd31))
- Each video keeps its own state, which ends when the next one starts. Several of the player fixes
  above come from that
  ([dc38ffa](https://github.com/Lacrowx/smarttube-tvos/commit/dc38ffa),
   [ef80a43](https://github.com/Lacrowx/smarttube-tvos/commit/ef80a43),
   [6ae2d46](https://github.com/Lacrowx/smarttube-tvos/commit/6ae2d46),
   [7eaeb74](https://github.com/Lacrowx/smarttube-tvos/commit/7eaeb74),
   [8fb04c9](https://github.com/Lacrowx/smarttube-tvos/commit/8fb04c9))
- Everything that reads YouTube's answers uses one reader, with a file for each kind of card. When
  YouTube changes something, there is one place to fix it
  ([a915b4f](https://github.com/Lacrowx/smarttube-tvos/commit/a915b4f),
   [de04bfe](https://github.com/Lacrowx/smarttube-tvos/commit/de04bfe),
   [d154f47](https://github.com/Lacrowx/smarttube-tvos/commit/d154f47),
   [8a03925](https://github.com/Lacrowx/smarttube-tvos/commit/8a03925),
   [233437b](https://github.com/Lacrowx/smarttube-tvos/commit/233437b))
- Search, Library, channels and playlists load further pages with the same code instead of a copy
  each
  ([8596a00](https://github.com/Lacrowx/smarttube-tvos/commit/8596a00),
   [c682e58](https://github.com/Lacrowx/smarttube-tvos/commit/c682e58),
   [8483965](https://github.com/Lacrowx/smarttube-tvos/commit/8483965),
   [7535645](https://github.com/Lacrowx/smarttube-tvos/commit/7535645),
   [f10e174](https://github.com/Lacrowx/smarttube-tvos/commit/f10e174))
- Files are sorted into folders by what they do, and none is longer than 400 lines. The longest
  had 940
  ([0c529ec](https://github.com/Lacrowx/smarttube-tvos/commit/0c529ec),
   [913e605](https://github.com/Lacrowx/smarttube-tvos/commit/913e605),
   [27d9d48](https://github.com/Lacrowx/smarttube-tvos/commit/27d9d48),
   [2847dfc](https://github.com/Lacrowx/smarttube-tvos/commit/2847dfc))
- 282 more tests, 1,593 in all. They now run each way to play a video from start to finish and
  check the app against answers YouTube really sent
  ([625fccb](https://github.com/Lacrowx/smarttube-tvos/commit/625fccb),
   [e096cc5](https://github.com/Lacrowx/smarttube-tvos/commit/e096cc5),
   [41c5621](https://github.com/Lacrowx/smarttube-tvos/commit/41c5621))

[All changes since 6.1](https://github.com/Lacrowx/smarttube-tvos/compare/v6.1...v6.1.1)

---

## [6.1] – 2026-12-15

SmartTube 6.1 brings the creator's end cards, an Up Next countdown and the app in your own
language, and makes scrubbing, fast-forward, 4K playback and account switching more reliable.

### New
- End cards: the creator's suggested videos and playlists appear in a corner bubble at the end
  of a video. Settings › Player › End Cards turns them off
  ([635b2e3](https://github.com/Lacrowx/smarttube-tvos/commit/635b2e3),
   [6dc64ab](https://github.com/Lacrowx/smarttube-tvos/commit/6dc64ab),
   closes [#19](https://github.com/Lacrowx/smarttube-tvos/issues/19))
- Up Next counts down before the next video plays, and Select plays it at once
  ([c20a966](https://github.com/Lacrowx/smarttube-tvos/commit/c20a966))
- The player's bar is down to Like, Captions, Quality and More, with the rest inside More;
  notices show as short toasts instead of alerts
  ([c20a966](https://github.com/Lacrowx/smarttube-tvos/commit/c20a966))
- Subscribe and unsubscribe from a video's long-press menu
  ([c182a29](https://github.com/Lacrowx/smarttube-tvos/commit/c182a29))
- Settings › Playback Check shows what is wrong when videos don't play, or play below 4K
  ([991c472](https://github.com/Lacrowx/smarttube-tvos/commit/991c472),
   [f9d953c](https://github.com/Lacrowx/smarttube-tvos/commit/f9d953c),
   [5109a40](https://github.com/Lacrowx/smarttube-tvos/commit/5109a40))
- The app follows the language of your Apple TV, with 15 translations besides English
  ([dbd054c](https://github.com/Lacrowx/smarttube-tvos/commit/dbd054c))
- Settings › About › Update Channel: choose Beta to get new features earlier
  ([062f9a5](https://github.com/Lacrowx/smarttube-tvos/commit/062f9a5),
   [c8b195f](https://github.com/Lacrowx/smarttube-tvos/commit/c8b195f))
- DeArrow title lookups no longer reveal which video you are watching. Community thumbnails are
  now a separate setting, off by default
  ([13d8b48](https://github.com/Lacrowx/smarttube-tvos/commit/13d8b48))

### Playback
- The picture keeps moving when you fast-forward or rewind at top speed
  ([51d662d](https://github.com/Lacrowx/smarttube-tvos/commit/51d662d))
- Pausing, scrubbing or scanning no longer breaks playback partway through a video
  ([341953e](https://github.com/Lacrowx/smarttube-tvos/commit/341953e),
   [321cda5](https://github.com/Lacrowx/smarttube-tvos/commit/321cda5))
- When a stream fails, the player tries more sources, also in 4K, and stops after 90 seconds
  instead of loading for minutes
  ([eaee673](https://github.com/Lacrowx/smarttube-tvos/commit/eaee673),
   [162b9b7](https://github.com/Lacrowx/smarttube-tvos/commit/162b9b7),
   [a59009f](https://github.com/Lacrowx/smarttube-tvos/commit/a59009f))
- A paused video stays paused when its stream has to be reloaded
  ([ba06e4f](https://github.com/Lacrowx/smarttube-tvos/commit/ba06e4f))
- 1440p and 2160p stay in the quality menu, and a quality picked while the video is still
  loading no longer disturbs the start
  ([a17e605](https://github.com/Lacrowx/smarttube-tvos/commit/a17e605),
   [ce85a31](https://github.com/Lacrowx/smarttube-tvos/commit/ce85a31),
   [02a7c00](https://github.com/Lacrowx/smarttube-tvos/commit/02a7c00))
- A speed picked in the player stays until you change it
  ([732323d](https://github.com/Lacrowx/smarttube-tvos/commit/732323d))
- Turning audio-only off brings the picture back for every video
  ([6eb1a7c](https://github.com/Lacrowx/smarttube-tvos/commit/6eb1a7c),
   [1a6d0e9](https://github.com/Lacrowx/smarttube-tvos/commit/1a6d0e9))
- Coming back from a channel page returns to the video instead of a black or frozen screen
  ([c20a966](https://github.com/Lacrowx/smarttube-tvos/commit/c20a966),
   [8ef72f7](https://github.com/Lacrowx/smarttube-tvos/commit/8ef72f7))
- Previous Video steps back through everything you watched, not just between two videos
  ([e327172](https://github.com/Lacrowx/smarttube-tvos/commit/e327172))
- The Up Next countdown stops when you pick another video or leave the player
  ([acd39c9](https://github.com/Lacrowx/smarttube-tvos/commit/acd39c9))
- Menus stay open while the video moves on, and the controls always return after the comments
  ([c3044a8](https://github.com/Lacrowx/smarttube-tvos/commit/c3044a8),
   [b6c65c2](https://github.com/Lacrowx/smarttube-tvos/commit/b6c65c2))
- Select does the expected thing when a skip button and an end card show together
  ([2165e2f](https://github.com/Lacrowx/smarttube-tvos/commit/2165e2f))
- SponsorBlock skips a sponsor that lies inside another segment
  ([7317dad](https://github.com/Lacrowx/smarttube-tvos/commit/7317dad))
- A failed Like or Dislike no longer changes the next video's state
  ([cdab19e](https://github.com/Lacrowx/smarttube-tvos/commit/cdab19e))
- Titles and descriptions in the player are the English ones instead of a translation the
  uploader added
  ([06fec76](https://github.com/Lacrowx/smarttube-tvos/commit/06fec76),
   [c20a966](https://github.com/Lacrowx/smarttube-tvos/commit/c20a966))
- Related videos, chapters and comments still load when the request for your account fails, and
  no related video is listed twice
  ([5a3763b](https://github.com/Lacrowx/smarttube-tvos/commit/5a3763b),
   [6b15ce5](https://github.com/Lacrowx/smarttube-tvos/commit/6b15ce5))
- Shorts keep moving on when a video is waiting in Play Next
  ([c242064](https://github.com/Lacrowx/smarttube-tvos/commit/c242064))
- A video picked from a very long list stays in the queue
  ([3ae1a9d](https://github.com/Lacrowx/smarttube-tvos/commit/3ae1a9d))

### Home and search
- Recommended videos offer Open Channel and Don't Recommend Channel
  ([53e2711](https://github.com/Lacrowx/smarttube-tvos/commit/53e2711))
- A video's long-press menu opens right after you move to it, even while the list is still
  scrolling
  ([c168f16](https://github.com/Lacrowx/smarttube-tvos/commit/c168f16))
- A focused card no longer covers its own title, and the video's age is in the line below it
  ([b28c603](https://github.com/Lacrowx/smarttube-tvos/commit/b28c603))
- Save to Watch Later and Copy to Playlist work on channel and playlist pages opened from the
  player
  ([a5fca2a](https://github.com/Lacrowx/smarttube-tvos/commit/a5fca2a))
- See All on Home always opens the right Library list
  ([b17ac2b](https://github.com/Lacrowx/smarttube-tvos/commit/b17ac2b))
- Search and playlists no longer load the same page twice
  ([a905af8](https://github.com/Lacrowx/smarttube-tvos/commit/a905af8),
   [efa85ad](https://github.com/Lacrowx/smarttube-tvos/commit/efa85ad))
- A video uploaded minutes ago no longer shows millions of views
  ([89f4490](https://github.com/Lacrowx/smarttube-tvos/commit/89f4490))

### Account and library
- Switching accounts reloads Home and Library and clears the previous account's data
  ([9822978](https://github.com/Lacrowx/smarttube-tvos/commit/9822978),
   [4cfa0ed](https://github.com/Lacrowx/smarttube-tvos/commit/4cfa0ed),
   [b204a8b](https://github.com/Lacrowx/smarttube-tvos/commit/b204a8b),
   [3a47308](https://github.com/Lacrowx/smarttube-tvos/commit/3a47308))
- Signing in and staying signed in is more reliable
  ([9067aeb](https://github.com/Lacrowx/smarttube-tvos/commit/9067aeb),
   [a47a539](https://github.com/Lacrowx/smarttube-tvos/commit/a47a539),
   [6d7363d](https://github.com/Lacrowx/smarttube-tvos/commit/6d7363d))
- A video's history and position are kept when you go back from its end
  ([9f622d1](https://github.com/Lacrowx/smarttube-tvos/commit/9f622d1))
- Signed out, Subscriptions shows the channels that answered instead of staying empty
  ([6b83dcb](https://github.com/Lacrowx/smarttube-tvos/commit/6b83dcb))
- Library lists no longer jump back while you scroll
  ([afd975b](https://github.com/Lacrowx/smarttube-tvos/commit/afd975b))
- Saved lists and SponsorBlock choices survive a single entry the app can't read
  ([f2736ab](https://github.com/Lacrowx/smarttube-tvos/commit/f2736ab),
   [0fd3cfc](https://github.com/Lacrowx/smarttube-tvos/commit/0fd3cfc))

### Language and settings
- The update screen opens with a summary of the release, closes the app after 5 seconds instead
  of 30, and a short notice confirms the update on the next start
  ([c849505](https://github.com/Lacrowx/smarttube-tvos/commit/c849505),
   [ccbea47](https://github.com/Lacrowx/smarttube-tvos/commit/ccbea47),
   [57afc67](https://github.com/Lacrowx/smarttube-tvos/commit/57afc67))
- Install Update installs exactly the version shown
  ([2dbc398](https://github.com/Lacrowx/smarttube-tvos/commit/2dbc398))
- Wrong PINs lead to a growing wait, and the keypad keeps working after a second wrong PIN
  ([f9d7943](https://github.com/Lacrowx/smarttube-tvos/commit/f9d7943),
   [1845bd9](https://github.com/Lacrowx/smarttube-tvos/commit/1845bd9))

### Stability
- Unusual durations, bitrates and stream links no longer crash the app
  ([25f7405](https://github.com/Lacrowx/smarttube-tvos/commit/25f7405),
   [9c04b9b](https://github.com/Lacrowx/smarttube-tvos/commit/9c04b9b),
   [1fa7d3d](https://github.com/Lacrowx/smarttube-tvos/commit/1fa7d3d))
- Less disk work while videos load once the cache is full
  ([cbac21f](https://github.com/Lacrowx/smarttube-tvos/commit/cbac21f))

[All changes since 6.0.1](https://github.com/Lacrowx/smarttube-tvos/compare/v6.0.1...v6.1)

---

## [6.0.1] – 2026-12-14

### Fixed
- Watch history reaches your YouTube account: videos you watch in the app show up in your
  history on other devices
  ([6c5e9dd](https://github.com/Lacrowx/smarttube-tvos/commit/6c5e9dd),
   [b5dea4d](https://github.com/Lacrowx/smarttube-tvos/commit/b5dea4d))
- Play Next on a video started from Home or Subscriptions plays that pick next instead of the
  first related video
  ([d25d8df](https://github.com/Lacrowx/smarttube-tvos/commit/d25d8df))
- Audio-only mode starts within seconds on long videos instead of taking a minute or more, and
  continues where the video was instead of starting over
  ([98dca19](https://github.com/Lacrowx/smarttube-tvos/commit/98dca19),
   [55004b5](https://github.com/Lacrowx/smarttube-tvos/commit/55004b5))
- Audio-only mode and stall recovery work on every playback route, not only the main one
  ([aa110ba](https://github.com/Lacrowx/smarttube-tvos/commit/aa110ba))
- A video that never finishes loading no longer leaves the spinner or a quality change hanging:
  after 30 seconds the player reloads or goes back to what was playing
  ([7896d6f](https://github.com/Lacrowx/smarttube-tvos/commit/7896d6f))
- Switching videos quickly no longer carries over the last video's quality, captions, related
  videos or Next
  ([6f67d8f](https://github.com/Lacrowx/smarttube-tvos/commit/6f67d8f),
   [820d84b](https://github.com/Lacrowx/smarttube-tvos/commit/820d84b))
- The sign-in is kept when saving a refreshed token fails, and waking the TV sends one token
  refresh instead of several
  ([5266893](https://github.com/Lacrowx/smarttube-tvos/commit/5266893),
   [53cd712](https://github.com/Lacrowx/smarttube-tvos/commit/53cd712),
   [cbbff3d](https://github.com/Lacrowx/smarttube-tvos/commit/cbbff3d))
- Search uses your account when you are signed in
  ([8cf53c8](https://github.com/Lacrowx/smarttube-tvos/commit/8cf53c8))
- Signed-out Home shows its own videos as well as the shelves, and a reload or account switch
  no longer mixes in videos from the earlier feed
  ([7ce312a](https://github.com/Lacrowx/smarttube-tvos/commit/7ce312a),
   [d22993d](https://github.com/Lacrowx/smarttube-tvos/commit/d22993d))
- Mixes and playlists no longer appear as single videos in Related and Search
  ([0665560](https://github.com/Lacrowx/smarttube-tvos/commit/0665560))
- Channels and playlists keep loading more videos with Hide Shorts on, and Search, channels and
  playlists no longer show the same video twice
  ([e7d2fdb](https://github.com/Lacrowx/smarttube-tvos/commit/e7d2fdb),
   [1bb9df6](https://github.com/Lacrowx/smarttube-tvos/commit/1bb9df6))
- A failed SponsorBlock or DeArrow lookup no longer turns segment skipping off for that video
  for hours
  ([10c186c](https://github.com/Lacrowx/smarttube-tvos/commit/10c186c))
- The device log no longer contains stream addresses, which held your IP address
  ([f0dc0ca](https://github.com/Lacrowx/smarttube-tvos/commit/f0dc0ca))
- The update screen on the TV leaves out the changelog's links, the Library shows a spinner
  instead of "nothing here" while it first loads, and the remote's play and pause keep working
  when a second player closes
  ([7f3b148](https://github.com/Lacrowx/smarttube-tvos/commit/7f3b148),
   [3217ba1](https://github.com/Lacrowx/smarttube-tvos/commit/3217ba1),
   [37b476f](https://github.com/Lacrowx/smarttube-tvos/commit/37b476f))

### Changed
- Home scrolls and loads faster: thumbnails are decoded at the size they are shown and shared
  between cards, and only rows that changed are redrawn
  ([3505011](https://github.com/Lacrowx/smarttube-tvos/commit/3505011),
   [6746d2c](https://github.com/Lacrowx/smarttube-tvos/commit/6746d2c),
   [3a6b686](https://github.com/Lacrowx/smarttube-tvos/commit/3a6b686))
- Videos and comments open with fewer requests, and AV1 videos start without stalling the
  interface
  ([c8a362d](https://github.com/Lacrowx/smarttube-tvos/commit/c8a362d),
   [b3fdc1b](https://github.com/Lacrowx/smarttube-tvos/commit/b3fdc1b),
   [f56d7ec](https://github.com/Lacrowx/smarttube-tvos/commit/f56d7ec),
   [68523bc](https://github.com/Lacrowx/smarttube-tvos/commit/68523bc))

### Under the hood
- The player keeps each video's load in one PlaybackSession and records what plays it as one
  PlaybackRoute, so a slow load can no longer write over the next one
  ([a6545bf](https://github.com/Lacrowx/smarttube-tvos/commit/a6545bf),
   [8cd86e4](https://github.com/Lacrowx/smarttube-tvos/commit/8cd86e4),
   [0e75384](https://github.com/Lacrowx/smarttube-tvos/commit/0e75384),
   [edcdfa8](https://github.com/Lacrowx/smarttube-tvos/commit/edcdfa8))
- Every feed uses one video grid, one filter and one long-press menu; navigation and the player
  go through one route and presenter; every YouTube client sends through one request path
  ([afd1d96](https://github.com/Lacrowx/smarttube-tvos/commit/afd1d96),
   [04332fc](https://github.com/Lacrowx/smarttube-tvos/commit/04332fc),
   [babf0c3](https://github.com/Lacrowx/smarttube-tvos/commit/babf0c3),
   [c49c4da](https://github.com/Lacrowx/smarttube-tvos/commit/c49c4da),
   [b53f9f1](https://github.com/Lacrowx/smarttube-tvos/commit/b53f9f1),
   [dbe6f7b](https://github.com/Lacrowx/smarttube-tvos/commit/dbe6f7b))
- Tests wait for what they check instead of sleeping, and CI builds pushes to dev and a Release
  build with warnings as errors
  ([56ddaf5](https://github.com/Lacrowx/smarttube-tvos/commit/56ddaf5),
   [a536c14](https://github.com/Lacrowx/smarttube-tvos/commit/a536c14),
   [9377ecc](https://github.com/Lacrowx/smarttube-tvos/commit/9377ecc),
   [7ab495d](https://github.com/Lacrowx/smarttube-tvos/commit/7ab495d))

---

## [6.0] – 2026-12-13

### Added
- Comments open from a Comments button in the player and show in a glass panel beside the video,
  with their replies. Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([6751beb](https://github.com/Lacrowx/smarttube-tvos/commit/6751beb),
   [c195a1c](https://github.com/Lacrowx/smarttube-tvos/commit/c195a1c),
   [f6363e1](https://github.com/Lacrowx/smarttube-tvos/commit/f6363e1),
   [799f496](https://github.com/Lacrowx/smarttube-tvos/commit/799f496))
- Subscribe and unsubscribe from a channel page and from the player's More menu (signed in).
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([105c026](https://github.com/Lacrowx/smarttube-tvos/commit/105c026))
- Save the playing video to Watch Later or a playlist from the player's More menu (signed in).
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([febb62e](https://github.com/Lacrowx/smarttube-tvos/commit/febb62e))
- The playback speed is remembered per channel.
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([77e23c4](https://github.com/Lacrowx/smarttube-tvos/commit/77e23c4))
- The player shows the like count, and the video's title, channel and age with its controls.
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([0573f9d](https://github.com/Lacrowx/smarttube-tvos/commit/0573f9d),
   [e7a1178](https://github.com/Lacrowx/smarttube-tvos/commit/e7a1178))
- Settings › Home & Feeds › Blocked Channels lists the channels you chose not to see and can
  unblock them
  ([034969b](https://github.com/Lacrowx/smarttube-tvos/commit/034969b))

### Changed
- Settings choices open as a full-screen list, and their rows look like the toggles around them.
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([401f511](https://github.com/Lacrowx/smarttube-tvos/commit/401f511),
   [0d642b0](https://github.com/Lacrowx/smarttube-tvos/commit/0d642b0),
   [786cc00](https://github.com/Lacrowx/smarttube-tvos/commit/786cc00))
- Watch Later shows the videos added last first.
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([e94d4f9](https://github.com/Lacrowx/smarttube-tvos/commit/e94d4f9))
- The Description tab is readable and scrollable, and starts with the title, channel, views, age,
  length and likes
  ([1930437](https://github.com/Lacrowx/smarttube-tvos/commit/1930437))
- Videos you have finished are left out of Recommended and the featured strip
  ([b0f69f9](https://github.com/Lacrowx/smarttube-tvos/commit/b0f69f9))
- Reset All Settings asks first
  ([47397d0](https://github.com/Lacrowx/smarttube-tvos/commit/47397d0))
- Fewer requests while scrolling: cards are no longer loaded ahead, DeArrow and SponsorBlock are
  contacted only while they are turned on, and YouTube's homepage is no longer downloaded again
  and again
  ([2535a71](https://github.com/Lacrowx/smarttube-tvos/commit/2535a71),
   [6dd37ff](https://github.com/Lacrowx/smarttube-tvos/commit/6dd37ff),
   [bbc9556](https://github.com/Lacrowx/smarttube-tvos/commit/bbc9556))
- Searches and account details are kept out of the device log
  ([8711ab6](https://github.com/Lacrowx/smarttube-tvos/commit/8711ab6))
- Without a connection, screens show an error within seconds instead of minutes
  ([257c9ec](https://github.com/Lacrowx/smarttube-tvos/commit/257c9ec))

### Removed
- RSS Feeds in the Library: a channel's Follow button covers it
  ([c983122](https://github.com/Lacrowx/smarttube-tvos/commit/c983122))
- The website sign-in sent from the iPhone app
  ([ddf317d](https://github.com/Lacrowx/smarttube-tvos/commit/ddf317d))
- The Hide Watched Videos, Background Playback and Sync to iCloud settings, which did nothing
  ([e780d56](https://github.com/Lacrowx/smarttube-tvos/commit/e780d56),
   [883934b](https://github.com/Lacrowx/smarttube-tvos/commit/883934b))

### Fixed
- A video whose stream fails during playback, or while paused in the background, reloads and
  continues instead of freezing
  ([3830243](https://github.com/Lacrowx/smarttube-tvos/commit/3830243),
   [9813ce0](https://github.com/Lacrowx/smarttube-tvos/commit/9813ce0))
- The end of a video is detected on every playback route, so autoplay and the queue continue
  ([ca25860](https://github.com/Lacrowx/smarttube-tvos/commit/ca25860))
- Play Next puts the video right after the current one instead of at the end of the queue
  ([d36c39b](https://github.com/Lacrowx/smarttube-tvos/commit/d36c39b))
- Channels chosen with Don't Recommend Channel stay hidden on Home, in Subscriptions and in Search
  ([034969b](https://github.com/Lacrowx/smarttube-tvos/commit/034969b))
- Home keeps loading more videos past the first pages, and reloads when you switch accounts
  ([1316a43](https://github.com/Lacrowx/smarttube-tvos/commit/1316a43),
   [10219bd](https://github.com/Lacrowx/smarttube-tvos/commit/10219bd))
- The sign-in survives a failed token refresh and installing the app another way
  ([60ba431](https://github.com/Lacrowx/smarttube-tvos/commit/60ba431),
   [3ffca1c](https://github.com/Lacrowx/smarttube-tvos/commit/3ffca1c),
   [3a65e24](https://github.com/Lacrowx/smarttube-tvos/commit/3a65e24))
- Watch history keeps saving the position after seeking backwards, and Continue Watching shows a
  part-watched video first
  ([8654cb6](https://github.com/Lacrowx/smarttube-tvos/commit/8654cb6),
   [d298473](https://github.com/Lacrowx/smarttube-tvos/commit/d298473))
- Coming back from a channel page keeps the video that was playing
  ([93ae16b](https://github.com/Lacrowx/smarttube-tvos/commit/93ae16b))
- Opening a channel no longer shows it in another tab later; the tab behind no longer shows
  through the channel page
  ([c60fa5b](https://github.com/Lacrowx/smarttube-tvos/commit/c60fa5b),
   [173917a](https://github.com/Lacrowx/smarttube-tvos/commit/173917a))
- The original audio track is chosen on multi-language videos
  ([14fcc87](https://github.com/Lacrowx/smarttube-tvos/commit/14fcc87))
- Focused rows in lists are no longer cut off, and the Accent Color picker shows its colours.
  Contributed by [dmarjoram](https://github.com/dmarjoram)
  ([c663c80](https://github.com/Lacrowx/smarttube-tvos/commit/c663c80),
   [2c46e6e](https://github.com/Lacrowx/smarttube-tvos/commit/2c46e6e),
   [3a3c33c](https://github.com/Lacrowx/smarttube-tvos/commit/3a3c33c))
- Members-only videos are recognised in more places.
  Contributed by [lupomancer](https://github.com/lupomancer)
  ([a15aba0](https://github.com/Lacrowx/smarttube-tvos/commit/a15aba0))
- Playlist Retry, Shorts paging, the featured carousel, and smaller playback slips around quality,
  audio and timers
  ([47397d0](https://github.com/Lacrowx/smarttube-tvos/commit/47397d0),
   [efe4ebd](https://github.com/Lacrowx/smarttube-tvos/commit/efe4ebd))

### Under the hood
- The code is tvOS only now: what was left of the iPhone, iPad and Mac app, its screens, the
  iPhone pairing and iCloud sync is gone. With the clean-ups below, the project is about 35,000
  lines smaller than 5.9
  ([afd4c3d](https://github.com/Lacrowx/smarttube-tvos/commit/afd4c3d),
   [ce1b015](https://github.com/Lacrowx/smarttube-tvos/commit/ce1b015),
   [d2ae91f](https://github.com/Lacrowx/smarttube-tvos/commit/d2ae91f),
   [883934b](https://github.com/Lacrowx/smarttube-tvos/commit/883934b))
- The code is split into two packages: SmartTubeCore (models, YouTube API, stores; Foundation
  only, tested on the Mac) and SmartTubeTV (screens, view models, services)
  ([ebd9409](https://github.com/Lacrowx/smarttube-tvos/commit/ebd9409),
   [6c4bb23](https://github.com/Lacrowx/smarttube-tvos/commit/6c4bb23))
- Playback tries fewer fallback clients, only those that still return playable streams
  ([f1455d4](https://github.com/Lacrowx/smarttube-tvos/commit/f1455d4),
   [13fe628](https://github.com/Lacrowx/smarttube-tvos/commit/13fe628))
- Settings, player state, tests and translations nothing used anymore are removed, and the
  build has no warnings
  ([2126923](https://github.com/Lacrowx/smarttube-tvos/commit/2126923),
   [f8bef57](https://github.com/Lacrowx/smarttube-tvos/commit/f8bef57),
   [36159d7](https://github.com/Lacrowx/smarttube-tvos/commit/36159d7),
   [1e031bf](https://github.com/Lacrowx/smarttube-tvos/commit/1e031bf),
   [77aed7b](https://github.com/Lacrowx/smarttube-tvos/commit/77aed7b))

---

## [5.9] – 2026-12-11

### Added
- SmartTube looks for a new release once a day, shows what changed and can have
  [atvloadly](https://github.com/bitxeno/atvloadly) install it. The README's
  [Updates](https://github.com/Lacrowx/smarttube-tvos#updates) section explains the set-up
- Check for Updates in Settings

---

## [5.8] – 2026-12-11

### Added
- Preview pictures while scrubbing through a video
- Videos show their original titles instead of machine-translated English ones
- Button next to Home's Recommended for You that limits it to the last 7 days, 30 days, 3 months
  or year

### Changed
- Recommended for You now mixes YouTube's picks with videos related to the last 10 you watched.
  It replaces the Because You Watched row, leaves out videos you have already watched and no
  longer leaves out channels you subscribe to

### Fixed
- When one connection to YouTube gets stuck slow and the picture quality drops, the player
  switches to a faster one and continues at the same position
- The remote keeps working while the SponsorBlock Skip button is on screen; Select skips the
  segment
- Related videos show how old they are

---

## [5.7] – 2026-12-10

### Added
- Related tab in the player: swipe down during playback to see the video's related videos and
  play one in the same player. Contributed by [lupomancer](https://github.com/lupomancer)
- SponsorBlock segments are drawn in their colours inside the progress bar
- Setting "Up Button Skips to Next Chapter" (off by default): with the controls hidden, Up jumps
  to the next chapter

### Changed
- Home's Recommended row continues with videos related to your recommendations before trending
  ones. Contributed by [lupomancer](https://github.com/lupomancer)
- When signed in, the player script some videos need is prepared at launch, so those start sooner
- yt-dlp's ejs solver updated to 0.9.0
- New README and screenshots

### Fixed
- When a video fails or keeps stalling and reloads, it continues where it stopped instead of
  starting over

---

## [5.6] – 2026-12-10 – SmartTube for Apple TV

The project is now its own tvOS-only app, based on SmartTubeIOS 4.5.

### Added
- 4K playback, including VP9 4K
- Home built from subscriptions, recommendations and history, with a featured video and "See All" rows
- Native tvOS search, Settings as categories, channel banner, Liquid Glass chips, cards and buttons

### Changed
- Playback uses Apple's native tvOS player; the classic player is removed
- tvOS minimum raised to 26
- The iOS, iPadOS and macOS code is no longer supported

### Fixed
- Videos that stopped with "Stream URLs require decryption" play again, in 4K where available

### Removed
- Firebase Analytics and Crashlytics, the "Disable Analytics & Crash Reporting" toggle and the
  "Send Diagnostic Report" button. The app now sends no analytics or crash reports at all

---

_Everything below is the history of upstream [SmartTubeIOS](https://github.com/milika/SmartTubeIOS)
before the fork._

---

## [4.5] – 2026-06-11

### Added
- **TOS-compliant player is now the default on iOS** — playback uses an embedded YouTube IFrame player (WKWebView) with native SwiftUI controls, replacing the AVPlayer-based stream-extraction pipeline on iOS. Removes the entire class of playback failures caused by CDN/geo blocks, BotGuard/PO-token issues, and HLS/DASH manifest-parsing errors
- **Comments** added to the player's "..." overflow menu on iOS

### Changed
- Existing iOS installs are migrated automatically to the new default player; the experimental `useTOSPlayerOnIOS` toggle has been removed
- Video quality/ABR on iOS is now controlled entirely by YouTube's own player — manual quality and "max resolution" selection no longer apply on iOS
- Speed and "..." menu controls repositioned next to the back button on iOS

### Fixed
- **Mini-player** — video now keeps playing when minimized instead of stopping
- Playback speed pill stuck showing "Normal (1x)" after a speed change
- Audio occasionally cutting to silent shortly after auto-unmute
- Full-screen player no longer lingers after minimize/stop
- Safe-area inset double-counted on the back button

---

## [4.1] – 2026-05-27

### Added
- **BotGuard PO token pipeline** — complete WKWebView-based `pot=` token extraction with websafe base64 fallback; token injected into adaptive streaming requests to satisfy YouTube's enhanced bot-detection
- **AVC-only codec pinning** — "Prefer H.264" toggle in player settings pins DASH and HLS streams to AVC variants for maximum compatibility (#206)
- **Serbian & Croatian localizations** — two new languages added; 19 missing translation keys filled across all existing languages
- **HLS audio rendition proxying** — `#EXT-X-MEDIA` audio playlist URLs rewritten to `ytwebhls://` so the local proxy correctly forwards cookies to rendition segments

### Fixed
- **60 s `loadTracks` stall on SABR streams** — SABR stream detection added; `c=TVHTML5` URLs bypass the stall-prone audio-track load path (#204)
- **Dubbed audio broken via WKWebView** — HLS proxy now fetches the per-quality master URL rather than the generic master, restoring dubbed tracks (#205, #205b)
- **WKWebView cookies not forwarded to HLS proxy** — all `WKWebView` cookies, including the `googlevideo.com` domain, are now included in local proxy requests (#207)
- **8 s `loadTracks` stall** — `rqh=1` adaptive composition skipped when no `googlevideo.com` cookies are present, eliminating the hang (#208)
- **WKWebView HLS proxy silently skipped** — early `rqh=1` guard removed; proxy is now attempted regardless of cookie state at startup (#209)
- **Quality switch failed after muxed fallback** — fresh WKWebView extraction is now triggered whenever a quality change follows a muxed-only fallback (#210)
- **Stale WKWebView HLS URL used** — cached URL validity probed before constructing `AVPlayerItem`; expired URLs trigger immediate re-extraction (#211)
- **Quality button always visible** — changed from hidden-when-empty to disabled-when-empty; button remains visible but non-interactive when no quality options are available (#186)
- **Audio tracks not loaded after WKWebView HLS** — `loadAudioTracks(from:)` now called inside the `tryWebViewHLS` `readyToPlay` handler

---

## [3.0] – 2026-05-22

### Added
- **DASH adaptive quality switching** — selecting a quality tier for DASH streams rebuilds `AVMutableComposition` with the matching video track; a pending quality label is shown during the switch; the initial load is capped to the display's native resolution; VP9 variants excluded for device compatibility
- **macOS (Mac Catalyst) support** — `NSViewRepresentable` AVPlayerLayer renders in the macOS window; App Sandbox, Hardened Runtime, and `PrivacyInfo.xcprivacy` (network/API usage declarations) added; `SUPPORTED_PLATFORMS` updated; macOS build succeeds
- **TV client attestation token** — `fetchAttestationToken` injected into the TVHTML5 client authentication payload to satisfy YouTube's enhanced bot-detection for signed-in sessions
- **"Remove from Watch Later" action** — video cards inside the Watch Later playlist show a destructive remove option in the context menu; cards outside the playlist continue to show "Save to Watch Later"
- **Stats for Nerds** added to the player overflow menu on all platforms

### Fixed
- **tvOS settings tab required double-click to open** — `MainTVTabView` `TabView` now uses a selection binding; a single remote press selects the tab
- **tvOS video description and comments panels could not be closed** — `isAnyOverlayVisible` now includes both panel states so the player no longer intercepts the Menu button; each panel has its own `.focusScope` + `.onExitCommand`
- **tvOS quality preference reset to Auto on every launch** — `SettingsStore.init()` was unconditionally overwriting `preferredQuality` at startup
- **tvOS overflow menu text low contrast** — focused row highlight changed from `white.opacity(0.15)` to `gray.opacity(0.35)`
- **Playlist auto-advance not working from Search results** — `SearchView` now populates `CurrentQueueStore` before starting playback; macOS compact-grid path also fixed
- **HLS manifest cache** TTL raised from 5 min to 30 min; cache entry correctly invalidated on a 403 recovery path to prevent stale variant URLs

---

## [2.8] – 2026-05-19

### Added
- **Audio language selector in iOS fullscreen player** — speed, quality, and audio-track pill buttons in the quick-access row below the scrub bar for one-tap access without opening the overflow menu
- **tvOS player overflow menu expanded** — Captions and Audio Track rows added; Audio Only toggle available on tvOS; picker overlays no longer restricted to iOS
- **tvOS UI test coverage** — six new test suites: Settings (7 tests), Home Feed (5 tests), Library Navigation (8 tests), Player Controls (9 tests), Playback Regression (5 tests), Audio & Caption Pickers (6 tests)
- Library Subscriptions chip shortened to **"Subs"**

### Fixed
- **No audio after quality change in fullscreen** — quality-reload paths now call `loadAudioTracks(from:)` on every new `AVPlayerItem`
- **No audio when quality is not set to Auto** — audio track configuration was bypassed in manual quality selection paths
- **All audio tracks showing as "Original"** — `isOriginal` detection uses `hasMediaCharacteristic(.isMainProgramContent)` with `DEFAULT=YES` as fallback; per-track logging added
- **Caption track not remembered between videos** — last selected caption language persisted in `AppSettings` and re-applied on load
- **Captions obscuring the scrub bar** — caption overlay repositioned above the progress bar
- **Player controls hiding too quickly in fullscreen** — auto-hide timeout increased by 50%
- **Play/pause and navigation button tap targets too small** — enlarged from 44 pt to 68 pt
- **1440p quality not applied on initial load** — HLS variant fetch and `applyQualityPreference` added to all fallback entry points
- **tvOS settings missing seek-interval picker and preferred audio language selector** — `#if !os(tvOS)` guard removed from both pickers
- **tvOS long-press triggering both context menu and playback** — `onSelect` closure added to `VideoCardView`; `.onTapGesture` co-located with `.contextMenu` so the gesture arbiter suppresses playback on long-press
- **tvOS settings navigation bar hidden after scroll-down-then-up** — `.toolbar(.hidden)` guard changed from `#if os(iOS)` to `#if !os(macOS)`
- **tvOS SponsorBlock skip button not focusable** — `isSkipToastActive` gate routes focus to the skip button when a segment is detected and restores player focus on dismiss
- **Audio track selector missing from iOS overflow menu** — `moreMenuAudioTrackRow` restored (accidentally removed in a prior refactor)
- **Watch Later playlist playing videos in wrong order** — `CurrentQueueStore.replaceAll(with:)` now called before starting playback in all playlist entry points
- **Hide Shorts not filtering Subscriptions feed** — three detection gaps fixed: `parseVideoRenderer` Shorts signals, RSS feed detection via playlist enrichment, History view was incorrectly filtering non-Shorts
- **Intermittent "first video cannot be played" on launch** — stale iOS-client preload cache now invalidated before a fresh client fetch in the muxed-only fallback path
- **"Original Track" missing from tvOS preferred audio language picker**
- **Firebase network hardening**: VPN/IP-block banner suppresses "Try Again" button; Android muxed-only fallthrough no longer records a non-fatal; `NSURLError -999` (cancelled) added to transient-suppression list; request timeout raised from 20 s to 30 s

---

## [2.7] – 2026-05-16

### Added
- **Quick-access player controls** (iOS) — speed, quality, audio-track, and sleep-timer pill buttons below the scrub bar for one-tap access without opening the overflow menu
- **iCloud sync for local data** — subscriptions, watch state, current queue, and RSS feeds sync via `NSUbiquitousKeyValueStore`; opt-in toggle in Settings → General
- **Video publish date in search results** — upload age label shown in grid and compact card layouts for search results and playlist views
- **Shorts auto-pagination** — the home feed Shorts section automatically loads a second page when the initial batch is below 6 (iPhone) or 8 (tvOS)
- **Downloads screen** — Library → Downloads lists locally downloaded videos; tap to play offline, swipe to delete

### Fixed
- **OrientationManager crash on iOS 26** (EXC_BREAKPOINT, Crashlytics 1bce7ef1) — `requestGeometryUpdate` error handler was inheriting `@MainActor` isolation and invoked on a background GCD queue on iOS 26+; extracted as an explicit `nonisolated` file-scope function
- **Watch history not updating for signed-in users** — `PlaybackViewModel`'s own `InnerTubeAPI` instance was not receiving token refreshes; `WatchtimeTracker` was sending anonymous pings
- **Streaming spinner not dismissing after video loads** — `isLoading = false` moved into the `.readyToPlay` observer; audio-only path also fixed
- **App launch interrupting background audio** — premature `AVAudioSession.setActive(true)` removed from `PlaybackViewModel.init()`
- **Shorts not loading on cold launch** — `fetchShorts` and `fetchShortsMore` now use `postTV()` (TVHTML5 client) to match the TV OAuth token scope; WEB client was returning HTTP 400
- **Mini-player overlapping bottom tab bar** (iPhone portrait) — mini-player now rendered as `overlay(alignment: .bottom)` above the `TabView` safe area; `TabBarBottomInsetKey` preference captures the actual tab bar height
- **16 QPB-identified bugs**: `extractNumber` undercounting K/M/B view-count suffixes; `viewCount` always `nil` in all renderers; fallback paths (`retryWithFallbackPlayer`, `retryWith403Recovery`, `retryWithAdaptiveComposition`) dropping `playerInfo` / `availableFormats` / `availableCaptions`; `loadAsync` race on superseded tasks; `pingTrackingURL` silently discarding errors; `evictAuthSensitiveData` skipping `VideoDiskCache`; auth token captured at prefetch-task creation time (stale after refresh); `WatchtimeTracker` using stale URLs post-eviction; `phase2Task` skipped in all fallback paths; `tryLoadAudioURL` unconditionally resetting audio-only mode on any error; `itemObserverTask` race on item replacement; `endObserverTask` not restarted in audio-only mode; `parsePlaylistVideoRenderer` not implemented

---

## [2.6] – 2026-05-14

### Added
- **Safari Web Extension** — new `SafariExtension` target (`manifest.json` + `content.js`) intercepts YouTube watch, Shorts, youtu.be, and Music URLs in Safari and redirects them to `smarttube://video/<id>` without any user tap; `YouTubeLinkHandler` extended to recognise `music.youtube.com/watch?v=` URLs so the extension and the app URL handler stay in sync; `SafariExtensionURLCoverageTests` (7 tests) verify every manifest match pattern
- **Auto quality caps at display native resolution** — when `preferredQuality == .auto`, `PlaybackViewModel+Fallback.qualityCapVideoURL` now calls `displayMaxVideoHeight()` (returns `min(nativeBounds.width, nativeBounds.height)` on UIKit, 1080 on tvOS) and passes the result as `preferredMaxHeight` to `selectBestVideoFormat`; initial DASH composition and HLS `preferredMaximumResolution` hints use the same value; previously Auto unconditionally picked the highest available format regardless of screen pixel density

### Fixed
- **DASH manual quality switching broken for many videos** — `PlaybackQualityManager.reloadDASHItem` was resolving the video URL from `availableFormats` (populated by the TV auth / TVHTML5 client), whose adaptive entries use SABR-protocol URLs that `AVURLAsset.loadTracks` cannot open (AVFoundation error −11828); quality switches now resolve the video URL from `playerInfo.formats` (populated by the AndroidVR client, which returns standard CDN MPEG-4 URLs); a `selectBestVideoFormat(from:preferredMaxHeight:)` helper matches the requested quality tier to the closest available itag; the TVAuth `availableFormats` set is retained for the picker display only
- **DASH quality switch silently rebuilding at wrong resolution** — `reloadDASHItem` used `selectBestVideoFormat` without verifying the resolved height satisfied the request; when the requested tier (e.g. 480p) was absent from `playerInfo.formats`, `selectBestVideoFormat` fell back to the highest available format (e.g. 720p) and `AVMutableComposition` succeeded at that height while `selectedFormat` still reflected 480p; a `matchedFmt.height <= fmt.height` guard now rejects the fallback result and falls through to the `availableFormats` URL for proper error-recovery when the tier is absent from `playerInfo.formats`
- **Quality picker showing 144p/240p only for DASH videos** — TVAuth adaptive format entries had `height = 0` because TVHTML5 SABR responses omit the `height` field; `parseFormats` now extracts the height from the `qualityLabel` string (e.g. `"720p"` → 720) when `height == 0`, so all adaptive tiers appear correctly in the picker
- **AndroidVR client returning `LOGIN_REQUIRED` bot-detection error** — `postAndroidVR` now includes the `X-Goog-Visitor-Id` header populated from the `visitorData` field of the preceding TVAuth `/player` response; the shared `URLSession` (carrying YouTube authentication cookies from TV sign-in) is used instead of an ephemeral session; together these signals satisfy YouTube's bot-detection check for the AndroidVR client
- **Crash on age-restricted / region-locked videos** (1,048 iOS + 130 tvOS events, issue NW-3) — TV authenticated client sometimes returns a `PlayerInfo` with `hlsURL = nil` and no usable adaptive streams (muxed-only TVHTML5 URL); `PlaybackViewModel+Loading` now checks `tvInfo.hlsURL == nil && bestAdaptiveVideoURL == nil` immediately after the TV fetch and falls straight to `fetchPlayerInfoAndroid` before creating an `AVPlayerItem`, eliminating the `AVFoundationErrorDomain -11828` crash; `TVClientHLSNilFallbackTests` (8 tests) added
- **Audio-only mode silently stalling on playback start** — `tryLoadAudioURL(_:userAgent:)` now calls `setupAudioItemObserver(_:)` before `player.replaceCurrentItem(with:)`, wiring up `itemObserverTask` to catch `.failed` status (resets `isAudioOnlyMode = false` and propagates the error) and `.readyToPlay` (calls `loadAudioTracks(from:)`); previously a failed audio item had no observer and the player hung silently; `AudioOnlyModeUITests` (`testAudioOnlyModeOpensVideoWithoutError`) added
- **Mini player X button sometimes restoring fullscreen** — `fullScreenBinding` setter in `RootView` was calling `playerState.minimize()` whenever `currentVideo` cleared to `nil`; because `stop()` sets `presentation = .hidden` asynchronously, the setter raced and re-promoted state to `.miniPlayer`; setter is now a no-op (the `LandscapeFullScreenCover` UIKit coordinator already manages dismissal)
- **Audio track selection not working after fallback recovery** — `audioSelectionGroup` and `audioOptionsByID` were never refreshed when the Android fallback player, adaptive composition fallback, or 403-recovery path created a new `AVPlayerItem`; `retryWithFallbackPlayer`, `retryWithAdaptiveComposition`, and `retryWith403Recovery` in `PlaybackViewModel+Fallback` now call `loadAudioTracks(from:)` in their `.readyToPlay` observers, matching the existing pattern in the normal load and quality-change paths
- **More menu overflowing and unusable in landscape mode** (GitHub issue #45, contributor say4n) — `.frame(maxHeight: 520)` was too tall for compact vertical size class; `moreMenuOverlay` now uses 320 pt max-height in `verticalSizeClass == .compact`, adds `.safeAreaPadding(.horizontal)` plus 36 pt extra horizontal padding when landscape, keeping the menu within the live area and scrollable to the Cancel row; `player.moreMenu.scrollView` accessibility identifier added
- **"Hide Shorts" setting not filtering Shorts in Search, Library, and Channel views** (GitHub issue #41) — `AppSettings.hideShorts` was applied only in `HomeView` and `BrowseView`; `SearchView` and `LibraryView` now inject `SettingsStore` via `@Environment` and filter results before passing to `VideoGridSection`; `ChannelView.filteredVideos` extended to apply the same predicate; `RSSFeedsView.videoList` also updated for consistency; `HideShortsFilterTests` (6 tests) added
- **Audio-only mode silently stalling on playback start** — `tryLoadAudioURL(_:userAgent:)` now calls `setupAudioItemObserver(_:)` before `player.replaceCurrentItem(with:)`, wiring up `itemObserverTask` to catch `.failed` status (resets `isAudioOnlyMode = false` and propagates the error) and `.readyToPlay` (calls `loadAudioTracks(from:)`); previously a failed audio item had no observer and the player hung silently; `AudioOnlyModeUITests` (`testAudioOnlyModeOpensVideoWithoutError`) added
- **Mini player X button sometimes restoring fullscreen** — `fullScreenBinding` setter in `RootView` was calling `playerState.minimize()` whenever `currentVideo` cleared to `nil`; because `stop()` sets `presentation = .hidden` asynchronously, the setter raced and re-promoted state to `.miniPlayer`; setter is now a no-op (the `LandscapeFullScreenCover` UIKit coordinator already manages dismissal)
- **Audio track selection not working after fallback recovery** — `audioSelectionGroup` and `audioOptionsByID` were never refreshed when the Android fallback player, adaptive composition fallback, or 403-recovery path created a new `AVPlayerItem`; `retryWithFallbackPlayer`, `retryWithAdaptiveComposition`, and `retryWith403Recovery` in `PlaybackViewModel+Fallback` now call `loadAudioTracks(from:)` in their `.readyToPlay` observers, matching the existing pattern in the normal load and quality-change paths
- **More menu overflowing and unusable in landscape mode** (GitHub issue #45, contributor say4n) — `.frame(maxHeight: 520)` was too tall for compact vertical size class; `moreMenuOverlay` now uses 320 pt max-height in `verticalSizeClass == .compact`, adds `.safeAreaPadding(.horizontal)` plus 36 pt extra horizontal padding when landscape, keeping the menu within the live area and scrollable to the Cancel row; `player.moreMenu.scrollView` accessibility identifier added
- **"Hide Shorts" setting not filtering Shorts in Search, Library, and Channel views** (GitHub issue #41) — `AppSettings.hideShorts` was applied only in `HomeView` and `BrowseView`; `SearchView` and `LibraryView` now inject `SettingsStore` via `@Environment` and filter results before passing to `VideoGridSection`; `ChannelView.filteredVideos` extended to apply the same predicate; `RSSFeedsView.videoList` also updated for consistency; `HideShortsFilterTests` (6 tests) added

---

## [2.5] – 2026-05-12

### Added
- **Landscape lock button** (iOS) — rotation icon in the player top bar locks orientation in landscape; the "Landscape Always Play" toggle was removed from Settings
- **Audio-only button in player controls** (iOS) — waveform icon in the bottom player bar toggles audio-only mode; the Settings toggle was removed; tvOS retains the overflow menu row
- **Toast on mode switches** — "Audio-Only Mode" / "Video Mode" notification shown when toggling playback mode
- **DeArrow titles and thumbnails** — cached branding applied in `VideoCardView` grid and compact layouts and to `currentVideo` on load; respects the `deArrowEnabled` setting

### Fixed
- **Mini player "X" button not stopping audio** — `AVAudioSession.setActive(false)` called in `PlaybackViewModel.stop()` on dismiss
- **Overflow menu too wide and large in portrait** — `.font(.subheadline)` applied to all rows; max width constrained to 80% of screen width
- **Portrait player next/back buttons had small tap targets** — enlarged to 68 pt with circular background matching other control buttons
- **Shorts incorrectly included in playlists** — `displayVideos` filter added to `PlaylistView`
- **Video not reloading after stop and replay** — `itemObserverTask` and `endObserverTask` now cancelled in `stop()`
- **Preferred audio language ignored on AI-dubbed videos** — `DEFAULT=YES` HLS track priority corrected; device language preference evaluated before YouTube's marked default
- **Shorts visible despite "Hide Shorts" being enabled** — `parseLockupViewModel` guard relaxed to correctly detect `reelWatchEndpoint` as `isShort = true`
- **Pagination failing on transient network errors** — all 5 pagination entry points wrapped with `retryWithBackoff` (up to 3 attempts, 1–2 s exponential delay)

---

## [2.4] – 2026-05-10

### Fixed
- **Audio cutting out when manually changing video resolution** — `reloadHLSItem` and `reloadHLSItemH264Capped` in `PlaybackViewModel+Quality` created a new `AVPlayerItem` on quality switch but never called `loadAudioTracks(from:)`; `audioSelectionGroup` and `audioOptionsByID` stayed stale from the old item so `selectAudioTrack()` silently no-opped and AVPlayer fell back to muted defaults; one-line fix adds `loadAudioTracks(from: item)` in both `.readyToPlay` handlers
- **Audio quality improved to match official YouTube app** — `AVPlayerItem.audioTimePitchAlgorithm` defaulted to `.timeDomain` which introduces subtle artefacts at normal playback speeds; changed to `.spectral` in `PlaybackViewModel+Loading` when the `AVPlayerItem` is created (both HLS and adaptive paths)
- **tvOS video quality stuck at perceived ~420p despite 2160p setting** — `fetchHLSVariantURLs()` unconditionally replaced HEVC variants with H.264 for all platforms (added originally for Simulator compatibility); on tvOS HEVC is fully supported and YouTube lists it first in the manifest, so H.264 selection forced lower perceived quality; codec preference is now guarded `#if !os(tvOS)` so tvOS keeps the first (HEVC) variant while iOS/macOS still prefer H.264; `preferredPeakBitRate` hints added alongside `preferredMaximumResolution` in `reloadHLSItem` and initial load; `PlaybackQualityTests` (10 tests) added
- **Duplicate video cards causing blank cells in Home and Subscriptions feeds** — four separate deduplication gaps allowed duplicate `Video.id` values into `ForEach` arrays: (1) `fetchMoreVideos(.home)` returned `flatMap(\.videos)` with no dedup; (2) `HomeViewModel.loadMore` captured `existingIds` once before the append loop so intra-`newVideos` duplicates slipped through; (3) `BrowseViewModel.mergeIntoFirstGroup` had the same static-set gap; (4) `fetchNextPage(.home)` appended new groups without cross-group ID filtering; all four fixed with a growing-set pattern (`var seen = Set<String>(); filter { seen.insert($0.id).inserted }`); `mergedVideos` computed property gains a safety-net pass; `HomeFeedNoDuplicatesUITests` (3 tests) added
- **tvOS centre-zone double-tap and d-pad focus failures in player UI tests** — five UI tests were failing: `ToastModifier` had no accessibility identifier so toast queries raced against 2 s expiry; `ProgressView` spinner absorbed tap gestures; `SettingsStore` leaked persisted UserDefaults state between tests; SponsorBlock auto-seek disrupted player gesture tests; `testLandscapeAlwaysPlayBackButtonReturnsHome` used `guard` inside `defer` (compile-valid but never ran on error path); fixes: `.accessibilityIdentifier("player.toast")` on toast text; `.allowsHitTesting(false)` on spinner overlay; `--uitesting-reset-settings` launch-arg handler in `SettingsStore.init`; accessibility identifiers on SponsorBlock picker/NavigationLink; `testDoubleTapCentreZoneTogglesFitFill` converted from live Home feed to `--uitesting-deeplink-video=` fixed video ID to eliminate feed-timing flakiness; `guard`→`if` in defer block

---

## [2.3] – 2026-05-10

### Added
- **Shorts section on home screen** — `ShortsCardView` (portrait 9:16 thumbnail with dark gradient title overlay and duration badge) and `ShortsRowView` (horizontal `LazyHStack`, ~120 pt wide on iPhone) render above the main grid; `HomeViewModel` partitions `mergedVideos` into `homeVideos` (non-Shorts) and `homeShortsVideos` at the computed-property level with no extra network call; Shorts are identified by `Video.isShort` set at parse time from `reelWatchEndpoint`, `TILE_STYLE_YTLR_SHORTS`, or `parseReelItemRenderer`
- **Per-device YouTube recommendations setting** — `InnerTubeAPI.visitorData` (previously declared but never populated) is now extracted from `responseContext` on each browse/search response and injected into subsequent requests via `makeBody(includeVisitorData: true)`; different `visitorData` per device produces different recommendation graphs per device; toggle in Settings → Interface; disabled resets `visitorData = nil` on the next browse call

---

## [2.2] – 2026-05-06/07

### Added
- **Local Subscription Management** — follow/unfollow channels without a Google account; feeds backed by `LocalSubscriptionStore` (actor, UserDefaults persistence) and `LocalSubscriptionFeedService` (RSS fetch with InnerTube fallback); channels sorted alphabetically, feed videos sorted newest-first
- `YouTubeRSSParser` — XML-based RSS parser for YouTube channel feeds (`https://www.youtube.com/feeds/videos.xml?channel_id=CHANNEL_ID`) using Foundation `XMLParser`; background refresh via `LocalSubscriptionFeedCache`
- **RSS Feeds feature** — users can add arbitrary YouTube channel RSS feed URLs; `RSSFeedInfo` model + `RSSFeedStore` actor (JSON in UserDefaults); `RSSFeedsViewModel` fetches all active feeds concurrently with `withTaskGroup`, deduplicates by video ID, sorts newest-first; `RSSFeedsView` (list with toolbar add button), `AddRSSFeedView` (sheet), `ManageRSSFeedsView` (delete/toggle); Share Extension detects RSS URLs and writes `pendingRSSFeedURLs` to shared UserDefaults app group for `AppEntry` to drain on launch; `RSSFeedStoreTests` unit tests
- **Audio-only playback mode** — `PlaybackViewModel+AudioOnly` provides `loadAudioOnlyItemIfEnabled()` with a three-step chain: (1) iOS-client `bestAdaptiveAudioURL` (zero extra network cost), (2) `fetchPlayerInfoAndroidVR()` using `ANDROID_VR` client (nameID 28, version 1.65.10, Oculus UA, no PO Token required), (3) silent HLS fallback with `isAudioOnlyMode = false` reset; live streams excluded; thumbnail overlay shown via `audioOnlyThumbnailOverlay` in `PlayerView+Lifecycle`; quality picker hidden in audio-only mode; "Audio Only" toggle in Settings (iOS)
- **Preferred Audio Language setting** — `Picker` in Settings → Player (iOS only) with options: System Default, English, Spanish, French, German, Japanese, Korean, Portuguese, Chinese (Simplified), Original Track; `autoSelectAudioTrack()` priority updated: saved explicit language → `"original"` sentinel selects HLS `DEFAULT=YES` track → exact language code match → prefix match (e.g. `"en"` matches `"en-US"`) → English fallback → tracks.first; `AudioTrackSelectionTests` extended (6 new tests)
- **Picture-in-Picture** (iOS) — PiP session management in `PlaybackViewModel`; toggle in Settings
- "Landscape Always Play" setting — auto-rotate to landscape when a video starts on iPhone
- **poToken groundwork** — `PoTokenProvider` protocol; `PlayerInfo.applyingPoToken(_:)` appends `&pot=<token>` to all format/HLS/DASH URLs; `InnerTubeAPI` stores `poToken`/`poTokenVideoId`/`poTokenExpiry`; `makeBody(includePoToken:)` injects `serviceIntegrityDimensions.poToken`; `ServerPoTokenProvider` (developer tool, hidden behind `poTokenServiceURL` setting) POSTs `{"videoId":"..."}` and expects `{"token":"..."}`; `PoTokenInjectionTests` (6 tests)
- **VPN "cannot play video" hardening** — `APIError.ipBlocked(String)` added; `InnerTubeAPI+Player.parsePlayerInfo` detects VPN/proxy/bot keywords in `playabilityStatus.reason` and throws `.ipBlocked` instead of `.unavailable`; `PlaybackViewModel+Loading` short-circuits the retry storm on `.ipBlocked` (one TV-auth attempt for signed-in users; Android fallback skipped); `NWPathMonitor` in `InnerTubeAPI` resets `visitorData = nil` on VPN connect/disconnect; inert "Force IPv4 (VPN users)" toggle in Settings; `CrashlyticsLogger` records `vpn_ip_block = true` non-fatal; `IPBlockDetectionTests` (12 tests)
- **VideoPreloadCache — advanced caching (Phases E–K)**:
  - *Phase E — Progressive `loadAsync`*: `loadAsync` split into Phase 1 (critical path: cache consume → `fetchPlayerInfo` retry chain → AVPlayer setup → `isLoading = false`) and Phase 2 (`.utility` Task running concurrently: SponsorBlock cache-miss fetch, `nextInfo`, `endCards`, `trackingURLs`, neighbour prefetch); `phase2Task` cancelled in `load()` and `stop()`; `ProgressiveLoadPhase2Tests` (7 tests)
  - *Phase F — Stale-while-revalidate (SWR)*: `CachedVideoData.DataType` enum (`.nextInfo`, `.endCards`, `.sponsorSegments`, `.deArrowBranding`); `staleFields: Set<DataType>` returned by `consume()`; stale values returned immediately (non-nil) while Phase 2 revalidates in background; `VideoPreloadCacheTTLTests` (16 tests)
  - *Phase G — Priority prefetch queue*: `PrefetchPriority` enum (`.speculative`, `.visible`, `.immediate`, `.userFocused`); `[PrefetchRequest]` queue bounded at 20 items; overflow evicts lowest-priority item; worker pool of 5 slots (WiFi) / 2 (cellular); `VideoCardView` passes `.visible`; neighbour prefetch passes `.speculative`; `PrefetchQueueTests` (5 tests)
  - *Phase H — In-flight coalescing*: `inFlightPlayerFetches: [String: Task<PlayerInfo?, Never>]` on `VideoPreloadCache`; `getOrFetchPlayerInfo(videoId:)` returns existing in-flight task or creates a new one; `loadAsync` coalesces against in-flight prefetch before falling to its own fetch; `InFlightCoalescingTests` (4 tests)
  - *Phase I — TTL tuning*: `nextInfoTTL` 5 min → 20 min; `sponsorTTL` 1 h → 2 h; `deArrowTTL` 1 h → 4 h; `endCardsTTL` 1 h → 4 h
  - *Phase J — Disk persistence*: `VideoDiskCache` writes `nextInfo`, `endCards`, `sponsorSegments`, `deArrowBranding` as JSON under `Caches/st-video-cache/<videoId>-<dataType>.json`; LRU eviction at 20 MB; `playerInfo` and `trackingURLs` never written (CDN/auth-sensitive); `Codable` added to `NextInfo`, `EndCard`, `EndCard.Style`, `Chapter`, `DeArrowService.BrandingInfo`; `VideoDiskCacheTests` (7 tests)
  - *Phase K — Network-aware throttling*: `NWPathMonitor` in `VideoPreloadCache`; offline → 0 workers (pauses all prefetches); cellular/constrained → 2 workers, `playerInfo`+`nextInfo`+`sponsorSegments` only; WiFi → 5 workers, all data types; `networkCap` and `allowedPrefetchDataTypes` computed properties
- `YouTubeRSSParserTests`, `LocalSubscriptionStoreTests`, `LocalSubscriptionFeedServiceTests` unit tests

### Fixed
- Shorts player section feed sometimes not visible when test starts — added explicit wait for section feed before asserting

---

## [2.1] – 2026-05-04/05

### Added
- **Landscape playback for iOS** — `OrientationManager` + `LandscapeAwareHostingController` replace SwiftUI's portrait-locked hosting controller so UIKit accepts `requestGeometryUpdate(.landscape)` while the player is on screen
- **tvOS PlayerView** (`PlayerView+tvOS`) — full d-pad navigation with `TVPlayerControl` focus model; Siri Remote play/pause, seek, menu/back handling
- **Now Playing** — lock screen and Dynamic Island metadata, artwork, and transport controls via `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter`
- **Playback quality selection** — manual format override with `PlaybackViewModel+Quality`; HLS variant URL fetching; toast confirmation via `ToastModifier`
- **Previous/next video navigation** — history stack in `PlaybackViewModel+Navigation`; `playNext()` / `playPrevious()`
- **Caption track selection** — VTT fetch and live cue overlay in `PlaybackViewModel+Captions`
- **Sleep timer** — countdown task in `PlaybackViewModel+SleepTimer`
- **Like/Dislike actions** — `PlaybackViewModel+LikeDislike`
- **Stats for Nerds** overlay — `PlaybackViewModel+StatsForNerds`
- `PlayerView+Overlays` and `PlayerView+PickerOverlays` — player UI extracted into focused extension files
- `ToastModifier` — self-dismissing pill message (auto-clears binding after 2 s)
- `ScrollOffsetPreserver` — saves and restores LibraryView scroll position across tab switches
- `VideoDownloadUITests` — UI test for both download methods: (A) player more menu → "Download to Gallery" using `--uitesting-deeplink-video=JhCjw57u8mQ` launch arg; (B) video card long-press context menu → "Download to Gallery"; `player.moreMenu.downloadButton` accessibility identifier added to download button in `PlayerView+Overlays`
- Updated app icon (dark variant added)

### Changed
- `PlaybackViewModel` split into 14 focused extensions (Auth, AudioTracks, Captions, Controls, ControlsVisibility, Fallback, LikeDislike, Loading, Navigation, NowPlaying, Observers, Quality, SleepTimer, SponsorBlock, StatsForNerds)
- `InnerTubeAPI+VideoRenderers.swift` (~1,100 lines) split into `InnerTubeAPI+VideoGroupRows.swift` (multi-shelf home row parsing), `InnerTubeAPI+VideoRendererParsers.swift` (individual renderer parsers: `parseTileRenderer`, `parseLockupViewModel`, `parseReelItemRenderer`, `parseVideoRenderer`), and `InnerTubeAPI+VideoGroupFlat.swift` (flat video group fallback parsing); all other files kept under 1,000 lines
- Enhanced error handling and retry logic for failed stream requests
- BrowseViewModel recommended-video fetch deduplicates results
- Improved focus management for picker overlays on tvOS

### Fixed
- **Subscriptions feed not strictly sorted in chronological order** — YouTube returns each page sorted newest-first, but `BrowseViewModel.mergeIntoFirstGroup` and `HomeViewModel.loadMore` appended pages without global re-sort, so videos from page 2 appeared out of position relative to page 1; `videoGroups[0].videos` is now re-sorted by `publishedAt` descending after each `mergeIntoFirstGroup` call (subscriptions case) and after each `loadMore` append in `HomeViewModel`; `SubscriptionsSortTests` (pagination merge test) added

---

## [2.0] – 2026-05-03/04

### Added
- **Localisation** — `Localizable.xcstrings` string catalog covering the full app
- `InnerTubeAPIProtocol` — protocol abstraction over `InnerTubeAPI` enabling mock injection in tests
- `ViewModelLogger` — structured per-category logging routed to Crashlytics
- Sign-in UI: one-tap "Open Activation Page" button (opens pre-filled URL); "Or scan from another device" QR divider section
- Sign-in progress guard in `AuthService` — prevents concurrent device-code flows
- Comprehensive unit tests: `WebVTTParserTests`, `VideoStateStoreTests`, `ViewModelTests`, `VideoPreloadCacheTTLTests`, `SearchFilterUITests`, `YouTubeLinkHandlerTests`
- UI test suites: Channel, Library (History / Playlists / Subscriptions), Player controls, Recommended chip pagination, Search, Settings, Shorts, Audio track selection
- GitHub issue templates (bug report, feature request)

### Changed
- Updated Privacy Policy
- Various internal refactors for readability and maintainability

### Fixed
- **Login failures requiring multiple retries on iPhone** — `AuthService` gained `retryWithBackoff<T>()`: up to 3 attempts with 1–10 s exponential delay on transient `URLError` codes (timeout, connection lost, offline, SSL); `requestDeviceCode`, `fetchUserInfo`, `validAccessToken`, `refreshAccessToken` all wrapped; permanent OAuth errors (`invalid_grant`, `invalid_client`, `unauthorized_client`) are still propagated immediately without retry; `YouTubeClientCredentialsFetcher.fetchFromYouTube` retries twice before falling back to hardcoded credentials; `URLSession` in `InnerTubeAPI.init` now uses `waitsForConnectivity = true`, 20 s request timeout, 60 s resource timeout
- **SponsorBlock causing video playback to stall** — race condition between time observer ticks and async seek callback; debounce guard (`sponsorSkipDebounceTask`) prevents redundant seeks when multiple ticks fire on the same segment; seek-in-flight guard skips sponsor check while a seek is pending; exact seek (tolerance = zero) used for segment endpoints instead of fuzzy tolerance; segment-near-end threshold widened from 0.5 s to 2.0 s of video duration to prevent clamping to last frame; buffer-status verification logs warning when player is `.waiting` for >2 s after seek
- **Subscriptions feed showing videos out of chronological order** — `InnerTubeAPI+Browse.fetchSubscriptions()` now sorts each page's videos by `publishedAt` descending on arrival; `parseGuideChannels()` and `parseSubscribedChannels()` now sort channels alphabetically, matching `LocalSubscriptionStore`'s existing order
- **Apple TV fast-forward and rewind buttons showing white squares and not responding** — SF Symbol images in `seekButton` and `playPauseButton` rendered as white-on-white on tvOS focus engine due to `scaleEffect` + `shadow` + `buttonStyle(.plain)` interaction; fixed with `.renderingMode(.original)` + `.foregroundStyle(.white)`; reduced shadow intensity; Siri Remote gen 1 edge-tap left/right swipe gestures wired to `seekRelative` when controls are visible
- **Audio track language defaulting to wrong language for AI-dubbed videos** — when no `DEFAULT=YES` track is present in the HLS manifest, `index == 0` was incorrectly marked `isOriginal = true`; for AI-dubbed videos YouTube often lists the dubbed track first, causing the wrong track to be auto-selected; `isOriginal` is now only set when `group.defaultOption == option` (explicit HLS `DEFAULT=YES`); auto-selection waterfall reordered: (1) user's saved language preference, (2) HLS `DEFAULT=YES` original, (3) English track, (4) device locale, (5) first track
- **Videos unable to play / "reload page" error on iOS 18.7.2 and iOS 26** — hardcoded `"iOS 18_3_2"` User-Agent and client version string caused YouTube to detect a version mismatch on newer OS versions and return `UNPLAYABLE` or cipher-protected streams; User-Agent now uses `UIDevice.systemVersion` dynamically; SponsorBlock segment fetch moved to a detached background `Task` after `AVPlayerItem` is `.readyToPlay` so it no longer blocks stream setup on slow connections

---

## [1.9] – 2026-05-02

### Added
- Home feed staleness check — `HomeViewModel.refreshIfStale(threshold:)` reloads shelves when content is older than 15 minutes
- `InnerTubeAPI`: authenticated playback tracking URLs (`fetchAuthenticatedTrackingURLs`), TV-client endpoint (`postTV`), section-date and relative-date parsing
- Home feed fallback to popular videos when watch history is empty

### Changed
- HomeView replaced shelf rows with `VideoGridSection` grid layout
- `VideoCardView` layout and thumbnail improvements

---

## [1.8] – 2026-05-01

### Added
- Android-client HLS fallback in `PlaybackViewModel` — retries with Android credentials when the iOS HLS manifest returns a 404 due to IP-binding; last attempted URL stamped into Crashlytics non-fatal reports
- `VideoPlaybackRegressionUITests` — UI test coverage for core playback flows

### Changed
- `VideoPreloadCache` keeps its `InnerTubeAPI` access-token in sync with the signed-in session

---

## [1.7] – 2026-04-30

### Added
- `VideoPreloadCache` — background prefetch and cache of video stream data keyed by video ID
- `WatchtimeTracker` — reports playback position metrics to YouTube's watchtime endpoint
- `InnerTubeAPIKey` SwiftUI environment key — all views receive `InnerTubeAPI` via `@Environment(\.innerTubeAPI)` instead of constructor injection

### Changed
- Updated InnerTube client version strings

---

## [1.6] – 2026-04-28/29 — Initial Open Source Release

### Added
- Initial open source release of SmartTube for iPhone, iPad, macOS, and Apple TV
- **Audio track selection** — loads alternate HLS renditions (dubbed/translated tracks) from the manifest; auto-selects by device locale; persisted in `AppSettings`
- tvOS d-pad navigation in the player — custom `TVPlayerControl` enum; directional seek, play/pause, and back without SwiftUI focus engine
- tvOS Settings: Ko-fi and GitHub QR code sheets
- Firebase dSYM copy script for crash symbolication
- `CrashlyticsLogger` integration

### Changed
- `AuthService`: concurrent sign-in guard; automatic sign-out on permanent OAuth failures (`invalid_grant`, `invalid_client`, `unauthorized_client`); device code expiration clamped at server-reported `expiresIn`
- `VideoDownloadService` download-session and background-task code restricted to iOS with `#if os(iOS)` guards
- `PlaybackViewModel`: foreground/background audio session handling (`handleForeground()` / `handleBackground()`)
