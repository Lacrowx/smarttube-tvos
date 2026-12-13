> status: current (2026-12-13)

# Localisation

## Current State (as of December 2026)

### Languages
| Code | Language | Coverage |
|------|----------|----------|
| `ar` | Arabic | 95% |
| `de` | German | 95% |
| `en` | English (source) | — |
| `es` | Spanish | 95% |
| `fr` | French | 95% |
| `hi` | Hindi | 95% |
| `id` | Indonesian | 95% |
| `it` | Italian | 95% |
| `ja` | Japanese | 95% |
| `ko` | Korean | 95% |
| `pt-BR` | Portuguese (Brazil) | 95% |
| `ru` | Russian | 95% |
| `sr` | Serbian | 95% |
| `hr` | Croatian | 95% |
| `tr` | Turkish | 95% |
| `zh-Hans` | Chinese (Simplified) | 95% |

**Total keys: 186** (plus the empty key). 176 are translated in all 15 languages; the 10 keys
added in December 2026 (blocked channels, the settings reset and the Stats for Nerds hint) are
English-only until the script below is run. Check with the coverage snippet at the end.

The strings file lives at:
```
SmartTubeTV/Sources/SmartTubeTV/Localizable.xcstrings
```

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
`String(localized: "My New Feature", bundle: .module)`.

Xcode extracts it into `Localizable.xcstrings` with an empty `localizations` dict when it builds the
package. New keys stay English-only until the script is run, so run it once after adding strings
(it fills only the missing key/language pairs), review the result and commit the strings file:

```bash
/tmp/loctranslate_venv/bin/python3 scripts/translate_strings.py
```

---

## Checking coverage

```bash
python3 - <<'EOF'
import json
with open('SmartTubeTV/Sources/SmartTubeTV/Localizable.xcstrings') as f:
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
