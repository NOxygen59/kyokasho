#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Refuse un paquet iPad contenant ce que seule la version Mac utilise (docs/VERSIONS-PLATEFORMES.md)."""
import argparse
from pathlib import Path
import plistlib


def problems(app, public=False):
    """Liste des défauts du dossier `Kyokasho.app`, vide si le paquet convient à l'iPad. `public` : paquet d'une release GitHub."""
    found = [f"Chinois présent : {path.relative_to(app)}" for path in app.rglob("zh-Hans.lproj")]
    for name in ("llama-server", "lexique-interieur-zh-Hans.zip"):
        found += [f"Réservé au Mac : {path.relative_to(app)}" for path in app.rglob(name)]
    for name in ("lexique-interieur.zip", "lexique-interieur-en.zip"):
        if not (app / name).is_file():
            found.append(f"Lexique absent : {name}")
    for name in ("grammaire-ninjal.json", "fiches-ninjal.json"):
        if not (app / name).is_file():
            found.append(f"Grammaire absente : {name}")
    if not (app / "kanjivg.tsv").is_file():
        found.append("Tracés des kanji absents : kanjivg.tsv")
    if not (app / "accents.tsv").is_file():
        found.append("Accents des mots absents : accents.tsv")
    for name in ("base-etude.zip", "base-etude.json"):
        if public and list(app.rglob(name)):
            found.append(f"Texte de manuels dans un paquet public : {name}")
        elif not public and not (app / name).is_file():
            found.append(f"Base des manuels absente : {name}")
    if public and list(app.rglob("listes.sqlite")):
        found.append("Listes à usage privé dans un paquet public : listes.sqlite")
    elif not public and not (app / "listes.sqlite").is_file():
        found.append("Listes absentes : listes.sqlite")
    with (app / "Info.plist").open("rb") as source:
        info = plistlib.load(source)
    if "zh-Hans" in info.get("CFBundleLocalizations", []):
        found.append("Chinois déclaré dans Info.plist")
    return found


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--public", action="store_true", help="paquet d'une release : la base des manuels n'y est pas")
    args = parser.parse_args()
    defects = problems(args.app, args.public)
    for defect in defects:
        print(defect)
    raise SystemExit(1 if defects else 0)
