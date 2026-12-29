#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Accents de hauteur (japonais de Tokyo) : UniDic 2.1.2, complété par Kanjium.

Les sources et le résultat restent hors du dépôt ; `packaging/accents-attendus.txt` porte l'empreinte du résultat, et `build_ipa.sh` le
range dans le paquet. Une ligne par mot, triées par octets pour que l'app cherche sans tout lire :

    écriture <tab> lecture en hiragana <tab> places de la chute, la plus courante d'abord (« 0 » : pas de chute)

Un accent n'est jamais deviné : rien si les deux sources se contredisent, ni si plusieurs mots s'écrivent pareil avec des accents
différents, sauf si Kanjium tranche pour une écriture en kanjis (en kana, il ne dit pas lequel des mots il décrit). Quand l'accent
dépend de l'emploi (多分, nom ou adverbe), il ne reste que celui qui va à tous. Un mot dit en deux groupes (内閣総理大臣) n'en a pas non plus.
"""
import argparse
import csv
import hashlib
from pathlib import Path
import re
import struct

# `sys.dic` d'unidic-lite 1.0.8, celui que l'app télécharge ; `accents.txt` de Kanjium, commit 9ebca458.
UNIDIC_SHA256 = "122c4c91f026bf4b65bbe2dfd8b9f8eeb6ab56d8eb2a7287a68bca75708ba513"
KANJIUM_SHA256 = "8bd0dd127dab32ceec94cb03ab1ba6b68858ea73421dfa1731af2f373deb4f20"
CREDIT = ("# Accents : Kanjium © Uros O., https://github.com/mifunetoshiro/kanjium ; UniDic 2.1.2 © The UniDic Consortium (BSD) ; "
          "fichier fusionné sous CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/")
WORDS = {"名詞", "代名詞", "動詞", "形容詞", "形状詞", "副詞", "連体詞", "接続詞", "感動詞"}
SMALL = set("ぁぃぅぇぉゃゅょゎ")


def hiragana(text):
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヴ" else c for c in text)


def places(text, reading):
    """« 3,0 » : 3 puis 0, sans ce qui dépasse le mot. « (名)3,0,(副)3 » : 3, le seul bon pour tous les emplois."""
    count = sum(c not in SMALL for c in reading)
    parts = re.split(r"\([^)]*\)", text)
    # Un emploi dont aucune place ne tient dans le mot compte quand même : rien n'est alors commun à tous.
    uses = [[int(n) for n in re.findall(r"\d+", part) if int(n) <= count] for part in (parts if parts[0] else parts[1:])]
    return [n for n in dict.fromkeys(uses[0]) if all(n in found for found in uses)] if uses else []


def features(data):
    """Descriptions de `sys.dic` (MeCab) : en-tête de 72 octets, index, mots, puis textes séparés par un octet nul."""
    index, tokens, size = struct.unpack("<10I", data[:40])[6:9]
    start = 72 + index + tokens
    return sorted({text for text in data[start:start + size].decode("utf-8").split("\0") if text})


def in_two_groups(word, reading, accents, known):
    """意気消沈 : Kanjium écrit « 1,0 », l'accent de 意気 puis celui de 消沈, comme si c'étaient deux accents du mot entier.

    Un vrai composé perd l'accent de sa première moitié ; s'il le garde devant un groupe d'au moins trois sons, il se dit en deux fois."""
    def is_kanji(letter):
        return "一" <= letter <= "鿿" or letter == "々"

    for cut in range(1, len(word)):
        if not (is_kanji(word[cut]) or is_kanji(word[cut - 1]) and "ァ" <= word[cut] <= "ヶ"):
            continue
        for end in range(1, len(reading)):
            count = sum(c not in SMALL for c in reading[:end])
            if reading[end] in SMALL or sum(c not in SMALL for c in reading[end:]) < 3:
                continue
            first = known.get((word[:cut], reading[:end]), ())
            # Sur le dernier son de la première moitié (一休み, ひと[2]), c'est aussi un accent courant de composé.
            if any(place in first and (place == 1 or 0 < place < count) for place in accents):
                return True
    return False


def merge(rows, kanjium):
    words, towns = {}, {}
    for row in csv.reader(rows):
        # Forme du dictionnaire seulement ; un nom de personne n'est pas le mot qui s'écrit comme lui.
        if row[0] not in WORDS or row[8] != row[10] or row[1] == "固有名詞" and row[2] != "地名":
            continue
        reading = hiragana(row[18])
        if found := places(row[23], reading):
            (towns if row[1] == "固有名詞" else words).setdefault((row[10], reading), []).append(found)
    listed, uses = {}, set()
    for line in kanjium.splitlines():
        word, reading, accents = line.split("\t")
        reading = hiragana(reading or word)
        if "(" in accents:
            uses.add((word, reading))
        if found := places(accents, reading):
            listed.setdefault((word, reading), found)
    result = {}
    for key in {**towns, **words, **listed}:
        found, other = words.get(key) or towns.get(key) or [], listed.get(key)
        agreed = len({frozenset(accents) for accents in found}) == 1
        # Un accent qui dépend de l'emploi (多分) : seul Kanjium le dit.
        if agreed and key not in uses and not (other and set(found[0]).isdisjoint(other)):
            result[key] = found[0]
        elif other and (not found or (agreed or hiragana(key[0]) != key[1]) and any(set(accents) & set(other) for accents in found)):
            result[key] = other
    # UniDic décrit des mots d'un seul tenant : le doute ne porte que sur ceux de Kanjium seul.
    for key in [key for key in listed if key in result and key not in words and key not in towns and in_two_groups(*key, result[key], result)]:
        del result[key]
    return sorted((f"{word}\t{reading}\t{','.join(map(str, accents))}" for (word, reading), accents in result.items()), key=str.encode)


def build(unidic, kanjium, unidic_sha256=UNIDIC_SHA256, kanjium_sha256=KANJIUM_SHA256):
    sources = [Path(unidic).read_bytes(), Path(kanjium).read_bytes()]
    for data, expected, name in zip(sources, (unidic_sha256, kanjium_sha256), ("UniDic", "Kanjium")):
        if expected and hashlib.sha256(data).hexdigest() != expected:
            raise ValueError(f"{name} : ce n'est pas la version attendue")
    return "\n".join([CREDIT, *merge(features(sources[0]), sources[1].decode("utf-8"))]) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--unidic", required=True, help="sys.dic d'unidic-lite 1.0.8")
    parser.add_argument("--kanjium", required=True, help="accents.txt")
    parser.add_argument("--out", required=True)
    arguments = parser.parse_args()
    data = build(arguments.unidic, arguments.kanjium).encode("utf-8")
    Path(arguments.out).write_bytes(data)
    print(f"Accents : {data.count(10) - 1} mots, {len(data) / 1e6:.1f} Mo, SHA-256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
