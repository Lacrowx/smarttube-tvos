#!/usr/bin/env python3
"""Turns a recorded YouTube answer into a test fixture that names nobody.

Usage: scripts/make-fixture.py <journal entry> <fixture name>

Reads the entry `just pull-journal` unpacked to ~/DevTemp/smarttube/journal and writes
SmartTubeCore/Tests/SmartTubeCoreTests/Fixtures/<fixture name>.json. The structure stays. Every
text becomes a made-up one unless its key is listed below or it is only a duration, a count, a
relative date or one of the words the parsers look for. Numbers among those get other digits: a
video's exact length, views and age together would tell which one it was. Equal strings stay equal, and video,
channel and playlist IDs keep their form, so references inside the answer still work. Long lists
keep a few items of each kind. The texts that were kept are printed: read them, and the file,
before committing a signed-in answer.
"""
import json
import random
import re
import sys
from pathlib import Path

JOURNAL = Path.home() / "DevTemp/smarttube/journal"
FIXTURES = Path(__file__).resolve().parent.parent / "SmartTubeCore/Tests/SmartTubeCoreTests/Fixtures"

# Left out: large, and read by no parser (checked at every run).
DROPPED_KEYS = {
    "trackingParams", "clickTrackingParams", "loggingDirectives", "serviceTrackingParams", "attestation",
    "playerConfig", "mainAppWebResponseContext", "webResponseContextExtensionData", "adPlacements", "adSlots",
    "playerAds", "topbar", "serializedShareEntity", "survey", "themedPalette",
    "lightThemePalette", "darkThemePalette", "colorData", "saturatedColorPalettes", "expandableMetadata",
    "commandMetadata", "sharePanel", "lastModified", "initRange", "indexRange", "bitrateAvg",
}
# Kept as they are: names of kinds, not content.
KEPT_KEYS = {
    "style", "iconType", "icon", "iconName", "contentType", "type", "tileType", "status", "mimeType", "quality",
    "qualityLabel", "audioQuality", "projectionType", "primaries", "transferCharacteristics", "matrixCoefficients",
    "languageCode", "audioSampleRate", "kind", "webPageType", "apiUrl",
    "imageName", "badgeStyle", "thumbnailOverlayStyle", "layoutType", "format",
    "displayState", "vssId", "xtags", "likeStatus", "itemType", "position",
}
# Kept when the value is a plain name such as `comment-item-section`; otherwise it can hold an ID.
NAME_KEYS = {"targetId", "sectionIdentifier", "panelIdentifier", "itemSectionIdentifier", "key"}
PLAIN_NAME = re.compile(r"(?:PA)?[a-z]+(?:[-_][a-z]+)*")
# Never kept, whatever they look like.
TEXT_KEYS = {"text", "content", "simpleText", "label", "title", "description", "name", "author"}
LISTS_KEPT_WHOLE = {"formats", "adaptiveFormats", "runs", "parts", "metadataRows", "metadataParts", "sources"}
KEPT_PER_KIND = 3

# Numbers that aren't written as text.
COUNTED_KEYS = re.compile(r"duration|length|seconds|timestamp|viewCount", re.IGNORECASE)

WORDS = {
    "shorts", "videos", "live", "live now", "upcoming", "new", "4k", "cc", "hd", "today", "yesterday", "this week",
    "this month", "earlier", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "home",
    "watch later", "liked videos", "members only", "members first", "subscribe", "subscribed", "playlist", "mix",
    "subscriptions", "chapters", "comments", "show more", "premiere", "true", "false",
}
NUMBER = r"(?!\d{14})[\d.,]{1,20}\s?(?:[KMB]|bn|thousand|million|billion)?"
UNIT = r"(?:second|minute|hour|day|week|month|year)s?"
PLAIN_TEXTS = [
    r"-?[\d.,]{1,13}",
    r"\d+(?::\d\d)+",
    NUMBER,
    rf"(?:{NUMBER}|No) (?:views?|watching|waiting|subscribers?|videos?|episodes?|comments?|replies|likes?)(?: now)?",
    rf"(?:Streamed |Premiered |Updated )?\d+ {UNIT} ago",
    r"\d+\s?(?:s|m|min|h|d|w|mo|y|yr) ago",
    rf"(?:\d+ {UNIT}(?:, )?)+",
    rf"like this video along with {NUMBER} other people",
    r"Updated (?:today|yesterday)",
    r"[^\w]+",
    r"#\w{0,3}",
]
PLAIN_TEXT = re.compile("|".join(f"(?:{p})" for p in PLAIN_TEXTS), re.IGNORECASE)
CONSTANT = re.compile(r"[A-Z]+(?:_[A-Z0-9]+)+")
AUDIO_TRACK_ID = re.compile(r"[a-z]{2,3}(?:-[A-Za-z0-9]{2,4})?\.\d+")
DATE = re.compile(r"\d{4}-\d\d-\d\d(?P<time>T[\d:.+-]+Z?)?")
WRITTEN_DATE = re.compile(r"(?P<lead>(?:\w+ (?:on )?)?)(?:[A-Z][a-z]{2} \d{1,2}, \d{4})")

VIDEO_ID = re.compile(r"[A-Za-z0-9_-]{11}")
CHANNEL_ID = re.compile(r"UC[A-Za-z0-9_-]{22}")
PLAYLIST_ID = re.compile(r"(VL)?(PL|UU|UULF|UUSH|OLAK5uy_|RD[A-Z]*|FL)([A-Za-z0-9_-]{8,})")
BUILT_IN_ID = re.compile(r"FE[a-z_]+|SP[a-z_]+|(?:VL)?(?:WL|LL|HL)")
STREAM_PARAMETERS = ("itag", "c", "rqh", "mime", "dur", "clen", "source", "lang", "name")


class Cleaner:
    def __init__(self):
        self.replacements = {}
        self.counts = {}
        self.kept_texts = set()

    def replaced(self, kind, original, make):
        if (kind, original) not in self.replacements:
            self.counts[kind] = self.counts.get(kind, 0) + 1
            self.replacements[kind, original] = make(self.counts[kind])
        return self.replacements[kind, original]

    # IDs

    def video(self, value):
        return self.replaced("video", value, lambda n: f"video{n:06d}")

    def channel(self, value):
        return self.replaced("channel", value, lambda n: f"UCchannel{n:015d}")

    def playlist(self, value):
        prefix, kind, rest = PLAYLIST_ID.fullmatch(value).groups()
        if kind.startswith("RD") and VIDEO_ID.fullmatch(rest):
            return (prefix or "") + kind + self.video(rest)
        made_up = self.replaced("playlist", kind + rest, lambda n: f"{kind}playlist{n:012d}")
        return (prefix or "") + made_up

    def handle(self, value):
        return self.replaced("handle", value, lambda n: f"@handle{n}")

    def identifier(self, value):
        if BUILT_IN_ID.fullmatch(value):
            return value
        if CHANNEL_ID.fullmatch(value):
            return self.channel(value)
        if PLAYLIST_ID.fullmatch(value):
            return self.playlist(value)
        return None

    def number(self, value):
        return self.replaced("number", value, lambda _: other_digits(value))

    # URLs

    def url(self, value):
        stream = re.search(r"googlevideo\.com|/api/stats/|/videoplayback", value)
        if stream:
            path = re.sub(r"^https?://[^/]+|\?.*", "", value)
            kept = dict(re.findall(r"[?&/]([a-z]+)[=/]([^&/]+)", value))
            kept = {k: self.number(v) if k in ("dur", "clen") else v for k, v in kept.items() if k in STREAM_PARAMETERS}
            if docid := re.search(r"docid=([\w-]{11})", value):
                kept["docid"] = self.video(docid[1])
            name = path if "/api/stats/" in path else "/hls/index.m3u8" if "/manifest/" in path else "/videoplayback"
            number = self.replaced("stream", value, str)
            return f"https://stream.example.invalid{name}?" + "&".join(f"{k}={v}" for k, v in kept.items()) + f"&n={number}"
        if picture := re.match(r"((?:https?:)?//i\d?\.ytimg\.com/(?:vi|vi_webp|an_webp)/)([\w-]{11})/([\w.]+)", value):
            return f"{picture[1]}{self.video(picture[2])}/{picture[3]}"
        if watch := re.search(r"/(?:watch\?v=|shorts/)([\w-]{11})", value):
            return value[: watch.start(1)].split("?")[0].replace("/watch", "/watch?v=") + self.video(watch[1])
        if channel := re.search(r"/channel/(UC[\w-]{22})", value):
            return value[: channel.start(1)] + self.channel(channel[1])
        if handle := re.match(r"((?:https?://(?:www\.)?youtube\.com)?/)(@[^/?]+)", value):
            return handle[1] + self.handle(handle[2])
        lead = re.match(r"https?://|//|/", value)[0]
        host = "" if lead == "/" else "example.invalid/"
        return f"{lead}{host}{self.replaced('link', value, str)}"

    # Strings

    def string(self, key, value):
        if not value or value == "removed":
            return value
        # First: PLAYLIST_ADD would pass for a playlist's ID.
        if key not in TEXT_KEYS and not key.lower().endswith("id") and CONSTANT.fullmatch(value):
            return value
        if identifier := self.identifier(value):
            return identifier
        if key.lower().endswith("videoid") and VIDEO_ID.fullmatch(value):
            return self.video(value)
        if ("video", value) in self.replacements:
            return self.video(value)
        if re.match(r"https?://|//|/[\w@]", value) and key not in KEPT_KEYS:
            return self.url(value)
        if key in KEPT_KEYS and len(value) <= 80 or key in NAME_KEYS and PLAIN_NAME.fullmatch(value):
            return value
        if key not in TEXT_KEYS and (CONSTANT.fullmatch(value) or AUDIO_TRACK_ID.fullmatch(value)):
            return value
        if date := DATE.fullmatch(value):
            return "2026-01-02" + ("T03:04:05-08:00" if date["time"] else "")
        if date := WRITTEN_DATE.fullmatch(value):
            return f"{date['lead']}Jan 2, 2026"
        if value.startswith("@") and " " not in value:
            return self.handle(value)
        if len(value) <= 60 and (PLAIN_TEXT.fullmatch(value.strip()) or value.strip().lower() in WORDS):
            kept = self.number(value)
            self.kept_texts.add(kept)
            return kept
        return self.replaced("text", value, lambda n: f"{key} {letters(n)}")

    def clean(self, value, key=""):
        if isinstance(value, dict):
            return {self.key(k): self.clean(v, k) for k, v in value.items() if k not in DROPPED_KEYS}
        if isinstance(value, list):
            return [self.clean(v, key) for v in (value if key in LISTS_KEPT_WHOLE else self.shortened(value))]
        if isinstance(value, str):
            return self.string(key, value)
        if isinstance(value, int) and not isinstance(value, bool) and COUNTED_KEYS.search(key):
            return int(self.number(str(value)))
        return value

    def key(self, key):
        """A key can be an ID itself."""
        return key if re.fullmatch(r"[A-Za-z_$][A-Za-z0-9_$]{0,79}", key) and not re.search(r"\d{4}", key) else self.string("key name", key)

    @staticmethod
    def shortened(values):
        """The first few of each kind, where the kind is the renderer an item is wrapped in."""
        seen = {}
        result = []
        for value in values:
            kind = kind_of(value)
            seen[kind] = seen.get(kind, 0) + 1
            if seen[kind] <= KEPT_PER_KIND:
                result.append(value)
        return result


def other_digits(text):
    """`text` with other digits in the same format; a lone 0 or 1 stays, as "1 month" has no s."""

    def other(match):
        digits, before = match[0], text[: match.start()][-1:]
        if before == ":" and len(digits) == 2:
            return f"{random.randrange(60):02d}"
        if before in (".", ",") and before:
            return "".join(random.choice("0123456789") for _ in digits)
        if digits in ("0", "1"):
            return digits
        first = random.choice("23456789")
        return first + "".join(random.choice("0123456789") for _ in digits[1:])

    return re.sub(r"\d+", other, text)


def letters(number):
    """1 → A, 27 → AA: a made-up text must not hold a number a parser could read."""
    result = ""
    while number:
        number, rest = divmod(number - 1, 26)
        result = chr(65 + rest) + result
    return result


def kind_of(value, depth=0):
    if not isinstance(value, dict) or depth == 4:
        return type(value).__name__
    names = sorted(k for k in value if k not in DROPPED_KEYS)
    if len(names) == 1:
        return f"{names[0]}/{kind_of(value[names[0]], depth + 1)}"
    return " ".join([*names, str(value.get("contentType", "")), kind_of(value.get("payload"), depth + 1)])


def collect_video_ids(value, cleaner, key=""):
    """First, so that an ID is recognised where its key doesn't say what it is."""
    if isinstance(value, dict):
        for k, v in value.items():
            collect_video_ids(v, cleaner, k)
    elif isinstance(value, list):
        for v in value:
            collect_video_ids(v, cleaner, key)
    elif isinstance(value, str) and key.lower().endswith("videoid") and VIDEO_ID.fullmatch(value):
        cleaner.video(value)


def read_keys():
    """Every key-like string in the app's sources."""
    sources = (p.read_text() for p in (FIXTURES.parents[2] / "Sources").rglob("*.swift"))
    return {key for source in sources for key in re.findall(r'"([A-Za-z]+)"', source)}


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    if wanted := DROPPED_KEYS & read_keys():
        sys.exit(f"the app reads keys that DROPPED_KEYS leaves out: {sorted(wanted)}")
    number, name = int(sys.argv[1]), sys.argv[2]
    files = list(JOURNAL.glob(f"{number:06d}-*.json"))
    if len(files) != 1:
        sys.exit(f"no kept answer {number} in {JOURNAL}: run `just pull-journal` and pick an entry marked `kept`")
    answer = json.loads(files[0].read_text())
    cleaner = Cleaner()
    collect_video_ids(answer, cleaner)
    target = FIXTURES / f"{name}.json"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(cleaner.clean(answer), indent=1, ensure_ascii=False) + "\n")
    print(f"{target.relative_to(Path.cwd()) if target.is_relative_to(Path.cwd()) else target}: {target.stat().st_size // 1000} KB from {files[0].name}")
    print("kept texts:", ", ".join(sorted(cleaner.kept_texts)))


main()
