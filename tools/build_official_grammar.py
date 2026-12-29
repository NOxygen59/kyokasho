#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Explications officielles et fiches traduites, tirées de la 日本語文型データベース du NINJAL (CC BY 4.0).

L'archive (https://doi.org/10.15084/0002000610, version 2026.01.26) n'est jamais versionnée : elle est gardée à côté des lexiques
construits, et `build_ipa.sh` range l'extrait dans le paquet. `packaging/grammaire-officielle-liens.json` dit quel sens officiel
(`fichier#rang du sens`) correspond à quelle fiche. Les fiches `nj-…` sont ces sens traduits en français : leur fichier, lui aussi hors
du dépôt, doit avoir l'empreinte notée dans `packaging/grammaire-fiches-attendues.txt`.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
import zipfile

SHA256 = "21db3087c49c9e05eaf50f735d5c704b971df20d206b56a079dee1f50bf3a6a9"
# Assez pour montrer chaque construction, sans faire défiler des pages d'exemples.
EXAMPLES = 3


def plain(text):
    """Texte sans ses lectures : « 〓漢字〔かんじ〕 » devient « 漢字 ». L'app calcule les siennes."""
    return re.sub(r"〓([^〔〓]*)〔[^〕]*〕", r"\1", text or "").replace("～", "〜").strip()


def form(text):
    """Construction : « Ｖ<s>ます</s>＋たい », la partie qui tombe, devient « Ｖ~~ます~~＋たい », que l'app barre."""
    return re.sub(r"</?s/?>", "~~", plain(text))


def sense(entry, rank):
    node = entry.findall("Sense")[rank]
    forms = []
    for connection in node.findall("Connection"):
        examples = [plain(e.findtext("Example")) for e in connection.findall("ExampleSet")]
        # ｛…｝ entoure la tournure ; un exemple sans elle ne montrerait rien.
        examples = [e for e in examples if "｛" in e][:EXAMPLES]
        forms.append({"form": form(connection.findtext("ConnectionType")), "examples": examples})
    return {"title": plain(entry.findtext("SentencePattern")), "usage": plain(node.findtext("Usage")), "notes": plain(node.findtext("UsageNotes")),
            "style": plain(node.findtext("Style")), "forms": forms}


def build(archive_path, links, sha256=SHA256):
    data = Path(archive_path).read_bytes()
    if hashlib.sha256(data).hexdigest() != sha256:
        raise ValueError("Archive du NINJAL inattendue : ce n'est pas la version 2026.01.26")
    with zipfile.ZipFile(archive_path) as archive:
        return {point: [sense(ET.fromstring(archive.read(name)), int(rank)) for name, rank in (link.rsplit("#", 1) for link in wanted)]
                for point, wanted in links.items()}


def translated(path, links, sha256):
    """Fiches traduites, telles quelles : refusées si ce n'est pas le fichier relu, ou s'il ne va pas avec les liens."""
    data = Path(path).read_bytes()
    if hashlib.sha256(data).hexdigest() != sha256:
        raise ValueError(f"Fiches traduites inattendues : {path} n'est pas le fichier relu")
    if {point["id"] for point in json.loads(data)} != {point for point in links if point.startswith("nj-")}:
        raise ValueError("Les fiches traduites et leurs liens ne vont pas ensemble")
    return data


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source", required=True, type=Path)
    p.add_argument("--links", required=True, type=Path)
    p.add_argument("--points", required=True, type=Path, help="fiches traduites")
    p.add_argument("--points-sha256", required=True)
    p.add_argument("--out", required=True, type=Path)
    args = p.parse_args()
    links = json.loads(args.links.read_text())
    found = build(args.source, links)
    args.out.with_name("fiches-ninjal.json").write_bytes(translated(args.points, links, args.points_sha256))
    args.out.write_text(json.dumps(found, ensure_ascii=False, separators=(",", ":")))
    print(f"Grammaire officielle : {len(found)} fiches, {args.out.stat().st_size} octets")
