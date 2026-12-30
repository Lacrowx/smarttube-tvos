# Domain glossary

One line per term, with rejected synonyms in parens where a wrong word has been used before.
Naming a new module after a concept not listed here requires adding the term in the same PR
(`docs/README.md`).

## Domain terms

- **Video** — a single YouTube video, the base content unit.
- **Short** — a vertical, short-form video; recognised by the renderer parsers (reel endpoints,
  vertical thumbnails) plus a `duration <= 180` heuristic.
- **Feed / Feed row / Continuation** — a screen section (Home, Subscriptions, Search results, …)
  is a *feed*; a horizontal group within it is a *row*; the pagination token to fetch more of a
  feed is a *continuation*.
- **Top Shelf** — the area above the top row of the Apple TV's Home Screen. The app leaves it a
  snapshot of the Home rows its `TopShelfLayout` chooses (`TopShelfSnapshot`), which the extension `TopShelf` shows.
- **Feed filter** — which videos a feed leaves out (`FeedFilter`), from Settings › Feeds;
  every feed filters through it.
- **Stream source / Stream method** — one way of resolving a playable stream for a video: an HLS
  manifest, a DASH composition of separate video and audio streams, or a progressive (muxed) file.
  *Rejected*: "playback method", "fallback path" — both blur the distinction between a method and
  the cascade that orders them.
- **Client profile** — one InnerTube client identity (`InnerTubeClients`, sent as a
  `ClientProfile`), each with its own host, API key, headers and sign-in rule. Signed-in requests
  use TVHTML5, signed-out feeds, search and channels WEB.
- **SABR stream** — YouTube's own way of streaming, with a request per segment instead of an address per file
  (`SABRStream`). Every video starts with it; the other stream sources are the backup.
- **Fallback cascade** — the order in which other clients are asked for a stream when the first
  answer doesn't play (`FallbackCascade`).
- **AVPlayer path** — how every video plays: resolve a raw stream URL and hand it to AVPlayer,
  shown in AVKit's native tvOS player.
- **Playback session** — the state of one load of a video (`PlaybackSession`): its generation,
  answers, stream, menus, position and running work. The next load replaces it whole.
- **Playback route** — what plays the current video (`PlaybackRoute`): the load's own answer, a
  stream attempt, or one of the AV1 and VP9 routes. Set when its item starts.
- **Stream route** — a way to play an answer (`StreamRoute`): it prepares the item and whatever serves it
  as a *prepared stream* (`PreparedStream`), which the player then installs.
- **Stream plan** — which stream routes are tried for an answer, best first, and why others are left
  out (`StreamPlan`).
- **Stream attempt** — one try at playing a client's answer (`StreamAttempt`): the client, why it
  was asked and the stream method; its label is what the device log shows.
- **Queue** — the ordered list of upcoming videos (`CurrentQueueStore`), independent of any one
  feed.
- **Watch state / Watch history / Watchtime reporting** — *watch state* is per-video playback
  position (`VideoStateStore`); *watch history* is the list of previously-watched videos reported
  to YouTube; *watchtime reporting* is the periodic InnerTube checkpoint call
  (`WatchtimeTracker`) that attributes viewing time to a signed-in account.
- **SponsorBlock segment / Skip decision** — a *segment* is a timestamped range from the
  SponsorBlock API (sponsor, intro, outro, …); a *skip decision* is what
  `SponsorBlockDecisionEngine.decide` returns for a given playback position (skip / show toast /
  do nothing). A *skipped range* (`SkippedRange`) is what was skipped and Undo Skip
  goes back to.
- **DeArrow branding** — community-submitted alternative titles/thumbnails from the DeArrow API.
- **AI channels** — the channels on the community list AiSList (`AIChannelStore`), which publish
  AI-generated videos; Hide AI Channels leaves them out of what YouTube suggests.
- **Local subscription** — a followed channel that doesn't require Google sign-in (as opposed to
  a YouTube-account subscription).
- **Quality (ABR hint, cap, override)** — *ABR hint* nudges adaptive bitrate selection; a *cap*
  is a hard ceiling (e.g. "never above 1080p"); an *override* is a per-video manual quality pin.
- **Audio track / Caption track** — a selectable dubbed-audio or subtitle track on a video.
- **Live suite / Smoke suite** — a *Live* UI-test suite hits real YouTube over the network; a
  *Smoke* suite (not yet implemented) is hermetic and stubbed, safe to run on every PR.
- **App services** — the composition root (`AppServices`): the app's one InnerTubeAPI, auth,
  settings and app-long view models, built once and handed to views through the environment.

## Architecture vocabulary

From the `improve-codebase-architecture` skill's `LANGUAGE.md` — use these exactly; never
substitute "component," "service," "API," or "boundary."

- **Module** — anything with an interface and an implementation (function, class, package, or a
  tier-spanning slice).
- **Interface** — everything a caller must know to use a module correctly: type signature, plus
  invariants, ordering constraints, error modes, required configuration, performance.
- **Seam** — a place where behaviour can be altered without editing in that place (Feathers).
- **Adapter** — a concrete thing that satisfies an interface at a seam.
- **Depth** — leverage at the interface: how much behaviour a caller gets per unit of interface
  they have to learn. Deep = small interface, large behaviour. Shallow = the opposite.
- **Leverage** — what callers get from depth: one implementation paying back across many call
  sites and tests.
- **Locality** — how close together the pieces someone needs to understand or change a behaviour
  live, versus scattered across the codebase.
