#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Tracés et composants des kanji, tirés de KanjiVG (© Ulrich Apel, CC BY-SA 3.0, http://kanjivg.tagaini.net).

L'archive (https://github.com/KanjiVG/kanjivg, version 20260714) n'est jamais versionnée : elle est gardée à côté des lexiques
construits, et `build_ipa.sh` range l'extrait dans le paquet. Une ligne par kanji, que l'app cherche sans tout lire :

    kanji <tab> composants séparés par une espace <tab> traits séparés par « | », dans l'ordre

Un composant déformé est suivi de sa forme d'origine : « ⻏邑 ». L'extrait garde la licence de KanjiVG, dite dans sa première ligne.
"""
import argparse
import gzip
import hashlib
from pathlib import Path
import re
import xml.etree.ElementTree as ET

SHA256 = "d4a8e5e11533fe6a5d81a158b2c153964322641d2982c90a919461f3c06dca6b"
CREDIT = "# KanjiVG © Ulrich Apel, CC BY-SA 3.0, http://kanjivg.tagaini.net ; extrait : composants et tracés"
KVG = "{http://kanjivg.tagaini.net}"
# Seul ce qu'un tracé SVG peut contenir : la ligne est posée telle quelle dans une page de l'app.
PATH = re.compile(r"[MmLlHhVvCcSsQqTtAaZz0-9 ,.\-]+")


def is_kanji(character):
    return "\u3400" <= character <= "\u9fff" or "\uf900" <= character <= "\ufaff" or character >= "\U00020000"


def parts(group):
    """Premiers composants nommés. Un groupe sans nom ne fait que ranger des traits : on regarde dedans."""
    found = []
    for child in group.findall("g"):
        element = child.get(KVG + "element")
        found += [element + (child.get(KVG + "original") or "")] if element else parts(child)
    return list(dict.fromkeys(found))   # 囗, en deux morceaux autour de 玉, n'est qu'un composant


def build(archive_path, sha256=SHA256):
    data = Path(archive_path).read_bytes()
    if hashlib.sha256(data).hexdigest() != sha256:
        raise ValueError("Archive de KanjiVG inattendue : ce n'est pas la version 20260714")
    lines = [CREDIT]
    for kanji in ET.fromstring(gzip.decompress(data)):
        code = kanji.get("id").split("_")[1]
        # « 05f8a-Kaisho » : une variante d'écriture du même caractère.
        if "-" in code or not is_kanji(chr(int(code, 16))):
            continue
        character = chr(int(code, 16))
        strokes = [path.get("d") for path in kanji.iter("path")]
        if not strokes or not all(PATH.fullmatch(stroke) for stroke in strokes):
            raise ValueError(f"Tracé inattendu : {character}")
        elements = [part for part in parts(kanji[0]) if part != character]
        lines.append("\t".join([character, " ".join(elements), "|".join(strokes)]))
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, help="kanjivg-20260714.xml.gz")
    parser.add_argument("--out", required=True)
    arguments = parser.parse_args()
    text = build(arguments.source)
    Path(arguments.out).write_text(text, encoding="utf-8")
    print(f"KanjiVG : {text.count(chr(10)) - 1} kanji, {len(text.encode()) / 1e6:.1f} Mo")


if __name__ == "__main__":
    main()
