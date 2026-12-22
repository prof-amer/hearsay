#!/usr/bin/env python3
"""Show this fork's name instead of TypeWhisper in the app's string catalog.

The keys stay as they are, because the Swift sources look texts up by them; only the
displayed values change. Which texts keep the upstream name is decided by `ForkBranding`
in AppLanguageText.swift. Running the script again changes nothing, so after merging
upstream just run it once more. `--check` only reports whether a run is needed.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
BRANDING = REPO_ROOT / "TypeWhisper/ViewModels/AppLanguageText.swift"
CATALOG = REPO_ROOT / "TypeWhisper/Resources/Localizable.xcstrings"

ENTRY = re.compile(r'^    ("(?:[^"\\]|\\.)*") ?: \{$')
VALUE = re.compile(r'^(\s*"value" ?: )("(?:[^"\\]|\\.)*")(,?)$')
LOCALIZATIONS = re.compile(r'^      "localizations" ?: \{$')


def load_branding() -> tuple[str, str, list[str]]:
    source = BRANDING.read_text(encoding="utf-8")
    name = re.search(r'static let appName = "([^"]+)"', source)
    upstream = re.search(r'static let upstreamName = "([^"]+)"', source)
    kept = re.search(r"static let keptPhrases = \[(.*?)\n    \]", source, re.S)
    if not (name and upstream and kept):
        raise SystemExit(f"error: ForkBranding was not found in {BRANDING}")
    return name[1], upstream[1], re.findall(r'"([^"]+)"', kept[1])


def rebrand(catalog: str) -> str:
    name, upstream, kept = load_branding()
    strings = json.loads(catalog)["strings"]
    lines = catalog.split("\n")
    result: list[str] = []
    index = 0

    def replaced(text: str) -> str:
        return text.replace(f"{upstream} Dev", name).replace(upstream, name)

    while index < len(lines):
        match = ENTRY.match(lines[index])
        if not match:
            result.append(lines[index])
            index += 1
            continue
        end = index
        while not re.match(r"^    \},?$", lines[end]):
            end += 1
        block = lines[index : end + 1]
        index = end + 1

        key = json.loads(match[1])
        localizations = strings[key].get("localizations", {})
        source = localizations.get("en", {}).get("stringUnit", {}).get("value", key)
        # The key counts too: once a value is rebranded, only the key names upstream.
        if any(phrase.lower() in text.lower() for phrase in kept for text in (key, source)):
            result.extend(block)
            continue

        for line in block:
            value = VALUE.match(line)
            if value and upstream in value[2]:
                text = json.dumps(replaced(json.loads(value[2])), ensure_ascii=False)
                line = f"{value[1]}{text}{value[3]}"
            result.append(line)
            if LOCALIZATIONS.match(line) and upstream in key and "en" not in localizations:
                # Without an English value the app would show the key itself.
                result.extend([
                    '        "en" : {',
                    '          "stringUnit" : {',
                    '            "state" : "translated",',
                    f'            "value" : {json.dumps(replaced(key), ensure_ascii=False)}',
                    "          }",
                    "        },",
                ])
        if upstream in key and not localizations:
            print(f"warning: no localizations to extend for {key!r}", file=sys.stderr)

    text = "\n".join(result)
    json.loads(text)
    return text


def main() -> int:
    before = CATALOG.read_text(encoding="utf-8")
    after = rebrand(before)
    if after == before:
        print("fork branding is up to date")
        return 0
    if "--check" in sys.argv[1:]:
        print("error: run scripts/apply_fork_branding.py", file=sys.stderr)
        return 1
    CATALOG.write_text(after, encoding="utf-8")
    print(f"rebranded {CATALOG.relative_to(REPO_ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
