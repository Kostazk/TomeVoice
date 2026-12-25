#!/usr/bin/env python3
"""Call the app by its own name wherever a reader can see it.

    python tools/brand/our_name.py            # from the repo root
    python tools/brand/our_name.py --check    # says what it would change

Anagnost is made from TomeVoice, whose changes are still merged in. Its
strings say TomeVoice; this turns them into ours, and is run again after each
merge. Comments, logs and names only the code sees stay as they are, so that
merges stay small. So does what older files and TomeVoice itself know us by
(KEPT): a backup, a sync folder or a shared list goes either way.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
THEIRS, OURS = "TomeVoice", "Anagnost"

PLACES = (
    ("app/lib", "*.dart"),
    ("app/test", "*.dart"),
    ("app/android_overlay/app/src/main/kotlin", "*.kt"),
    ("packages/tomevoice_document/lib", "*.dart"),
)

KEPT = re.compile(
    r"debugPrint\(|LOG_TAG|\bLog\.[a-z]\(|newWakeLock|MediaSession\("  # seen by nobody
    r"|'app': 'TomeVoice'"  # what a backup and a synced file say they are
    r"|TomeVoice/(books|stats|')|a folder called TomeVoice"  # the sync folder
    r"|# TomeVoice pronunciations"  # the first line of a shared list
    r"|github\.com/|github\.io/|Kostazk/TomeVoice"
    r"|Anagnost or TomeVoice|or from TomeVoice|[Mm]ade from TomeVoice|TomeVoice’s"
    r"|var home = 'TomeVoice'|TomeVoice\\?'s (numbers|folder)"  # where TomeVoice itself is meant
)


def ours(line: str) -> str:
    if THEIRS.lower() not in line.lower() or line.lstrip().startswith(("//", "*", "/*", "#")) or KEPT.search(line):
        return line
    line = re.sub(rf"\b([Aa]) {THEIRS}\b", rf"\1n {OURS}", line)
    line = re.sub(rf"\b{THEIRS.upper()}\b", OURS.upper(), line)
    return re.sub(rf"\b{THEIRS}\b", OURS, line)


def main() -> None:
    check = "--check" in sys.argv[1:]
    changed = 0
    for place, pattern in PLACES:
        for path in sorted((ROOT / place).rglob(pattern)):
            text = path.read_bytes().decode("utf-8")
            new = "".join(ours(line) for line in text.splitlines(keepends=True))
            if new == text:
                continue
            for a, b in zip(text.splitlines(), new.splitlines()):
                if a != b:
                    changed += 1
                    if check:
                        print(f"{path.relative_to(ROOT).as_posix()}: {b.strip()}")
            if not check:
                path.write_bytes(new.encode("utf-8"))
    print(f"{changed} lines {'to change' if check else 'changed'}")


if __name__ == "__main__":
    main()
