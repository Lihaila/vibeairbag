#!/usr/bin/env python3
"""Lists every UI string key in Sources/ (L("…") calls and SwiftUI string literals), so the
Localizable.strings files can be checked for missing translations.

    python3 tools/extract-strings.py            # print keys
    python3 tools/extract-strings.py --check    # report keys missing from each .lproj
"""
import glob, os, re, sys

ROOT = os.path.join(os.path.dirname(__file__), "..")
LIT = r'"((?:[^"\\]|\\.)*)"'
PATTERNS = [
    r'\bL\(\s*' + LIT,
    r'\b(?:Text|Button|Label|Section|TableColumn|Toggle|LabeledContent|Picker|Link|CommandMenu|Window)\(\s*' + LIT,
    r'\.(?:help|navigationTitle)\(\s*' + LIT,
    r'\b(?:title|text|label|action|help|prompt|note|trailing):\s*' + LIT,
    r'\brow\(\s*L\(\s*' + LIT,
]
SKIP_FILES = {"AgentLogos.swift", "UIRender.swift"}
# Keys that reach L() through a variable (enum raw values).
EXTRA = ["Monitor", "Rewind", "Setup"]

def keys():
    found = {}
    for path in sorted(glob.glob(os.path.join(ROOT, "Sources/VibeAirbag/**/*.swift"), recursive=True)):
        if os.path.basename(path) in SKIP_FILES:
            continue
        src = open(path).read()
        for pat in PATTERNS:
            for m in re.finditer(pat, src):
                k = m.group(1)
                if not k or "\\(" in k or not re.search(r"[A-Za-z]", k):
                    continue
                if k in ("VibeAirbag", "vibeairbag.http", "github.com/Lihaila/vibeairbag") or k.startswith(("http", "/", "~", "com.")):
                    continue
                found.setdefault(k.replace('\\"', '"'), os.path.basename(path))
    for k in EXTRA:
        found.setdefault(k, "enum")
    return found

def parse_strings(path):
    out = {}
    for m in re.finditer(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', open(path).read(), re.M):
        out[m.group(1).replace('\\"', '"')] = m.group(2)
    return out

if __name__ == "__main__":
    ks = keys()
    if "--check" in sys.argv:
        bad = 0
        for lproj in sorted(glob.glob(os.path.join(ROOT, "Resources/Localizations/*.lproj"))):
            lang = os.path.basename(lproj)[:-6]
            if lang == "en":
                continue
            have = parse_strings(os.path.join(lproj, "Localizable.strings"))
            missing = [k for k in ks if k not in have]
            print(f"{lang}: {len(have)} strings, {len(missing)} missing")
            for k in missing:
                print("   ", repr(k))
            bad += len(missing)
        sys.exit(1 if bad else 0)
    for k, f in ks.items():
        print(f"{f:22} {k}")
    print(len(ks), "keys", file=sys.stderr)
