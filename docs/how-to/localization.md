> status: current (2026-12-14)

# Localisation

## Current State (as of December 2026)

### Languages
| Code | Language | Coverage |
|------|----------|----------|
| `ar` | Arabic | 100% |
| `de` | German | 100% |
| `en` | English (source) | — |
| `es` | Spanish | 100% |
| `fr` | French | 100% |
| `hi` | Hindi | 100% |
| `id` | Indonesian | 100% |
| `it` | Italian | 100% |
| `ja` | Japanese | 100% |
| `ko` | Korean | 100% |
| `pt-BR` | Portuguese (Brazil) | 100% |
| `ru` | Russian | 100% |
| `sr` | Serbian | 100% |
| `hr` | Croatian | 100% |
| `tr` | Turkish | 100% |
| `zh-Hans` | Chinese (Simplified) | 100% |

**Total keys: 407** (plus the empty key). All 406 that need translating are translated in all 15 languages. Check with
the coverage snippet at the end.

The strings file lives in the app target, not in the SmartTubeTV package:
```
SmartTubeApp/SmartTube tvOS/Localizable.xcstrings
```
SwiftUI's `Text("…")` looks its key up in the app's main bundle, and iOS picks the app's language
from the languages the main bundle has. With the catalog in the package, the app shipped no
languages and showed English everywhere. So in package code write `String(localized: "…")` without
`bundle: .module`, and never pass UI text to UIKit or SwiftUI as a plain `String` variable: a
`String` is shown as it is, untranslated.

---

## Adding or Fixing Translations

The automation script lives in `scripts/` and finds the strings file relative to the repository root:
```
scripts/translate_strings.py
```

It uses Google Translate (via `deep-translator`, no API key required) and correctly protects `%@`, `%lld`, `%d`, `%.2g` format specifiers from being translated or transliterated.

### One-time setup

```bash
python3 -m venv /tmp/loctranslate_venv
/tmp/loctranslate_venv/bin/pip install deep-translator
```

The venv lives in `/tmp/` so it is wiped on reboot. Re-run the two commands above whenever needed.

---

### Dry run — preview what would be translated without writing anything

```bash
/tmp/loctranslate_venv/bin/python3 scripts/translate_strings.py --dry-run
```

---

### Fill missing translations — any new keys added by a developer

Run with no flags. The script is **additive only** — it skips any key/language pair that already has a translation.

```bash
/tmp/loctranslate_venv/bin/python3 scripts/translate_strings.py
```

---

### Re-translate an entire language — e.g. after discovering bad output

Overwrites every entry for that language, even ones that already exist.

```bash
/tmp/loctranslate_venv/bin/python3 scripts/translate_strings.py --fix-lang sr
/tmp/loctranslate_venv/bin/python3 scripts/translate_strings.py --fix-lang hr
```

---

### Adding a new language

1. Open `scripts/translate_strings.py` and add an entry to the `LANG_MAP` dict:
   ```python
   LANG_MAP = {
       ...
       "nl": "nl",   # Dutch — xcstrings code : GoogleTranslator code
   }
   ```
   Use the [xcstrings language code](https://developer.apple.com/documentation/xcode/choosing-localization-regions-and-scripts) as the key and the [Google Translate language code](https://py-googletrans.readthedocs.io/en/latest/#googletrans-languages) as the value. Usually they match; notable exceptions are `pt-BR → pt` and `zh-Hans → zh-CN`.

2. Add the language in Xcode: open `SmartTubeApp/SmartTubeApp.xcodeproj`, select the project,
   then Info › Localizations › +. Do not edit `project.pbxproj` by hand (a hook blocks it).

3. Run the script:
   ```bash
   /tmp/loctranslate_venv/bin/python3 scripts/translate_strings.py
   ```

4. Commit both `Localizable.xcstrings` and `project.pbxproj`.

---

### Adding new localised strings (developer workflow)

New strings use the English text itself as the key: a literal in `Text("My New Feature")` or
`String(localized: "My New Feature")`.

Xcode only adds keys from the app target's own sources to the catalog, so it doesn't pick up new
strings in the packages. The build still writes what it extracts from SmartTubeTV to `.stringsdata`
files; after `just build-tvos`, this lists the keys the catalog lacks:

```bash
python3 - <<'EOF'
import glob, json, os
derived = os.path.expanduser("~/DevTemp/smarttube/derived-data/xcode/Build/Intermediates.noindex")
catalog = json.load(open("SmartTubeApp/SmartTube tvOS/Localizable.xcstrings"))["strings"]
found = set()
for f in glob.glob(f"{derived}/SmartTubeTV.build/**/*.stringsdata", recursive=True):
    for entries in json.load(open(f)).get("tables", {}).values():
        found.update(e["key"] for e in entries)
for key in sorted(found - set(catalog)):
    print(key)
EOF
```

Add each one to the catalog with its translations, review them and commit the strings file. The
script only fills missing languages of keys that are already in the catalog.

---

## Checking coverage

```bash
python3 - <<'EOF'
import json
with open('SmartTubeApp/SmartTube tvOS/Localizable.xcstrings') as f:
    data = json.load(f)
strings = data['strings']
total = len(strings)
langs = sorted({l for v in strings.values() for l in v.get('localizations', {})})
print(f'Total keys: {total}\n')
for lang in langs:
    count = sum(1 for v in strings.values() if lang in v.get('localizations', {}))
    print(f'{lang:10} {count:4}/{total}  ({count/total*100:.0f}%)')
EOF
```

---

## Known limitations

- **Machine translation quality** — Google Translate is used for all strings. Translations are generally good for UI labels and short phrases, but long or idiomatic strings may need native review before a public release.
- **Cyrillic/non-Latin script caution** — Format specifiers (`%@`, `%lld`, etc.) are protected by `⟪0⟫` / `⟪1⟫` symbol brackets before translation and restored afterwards. This avoids the transliteration bug where Cyrillic engines turned `FMTSPEC0END` into `ФМТСПЕЦ0ЕНД`.
- **Plural forms** — The xcstrings file currently has no plural entries (all entries are `stringUnit`). If a string needs plural handling (e.g. "1 video / 2 videos"), add it manually in Xcode using the plural editor, then mark it `extractionState: manual` so the script does not overwrite it.
- **The `en` column shows 1%** — This is expected. In xcstrings, English strings are the *key*, so they are not duplicated in a `localizations.en` entry. The 3 explicit `en` entries in the file are Xcode-managed stubs.
