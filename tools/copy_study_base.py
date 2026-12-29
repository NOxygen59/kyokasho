#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Met la base des manuels de NOxygen59 dans le paquet, avec la fiche que l'app lit sans ouvrir l'archive.

La base contient le texte de ses manuels : elle reste hors du dépôt, et un paquet qui la contient ne se publie jamais
(docs/CI-ET-LIVRAISON.md). L'empreinte attendue est versionnée : une ancienne base ne part pas par erreur.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import zipfile


def manuals(archive_path):
    """Ce que l'app compare à ses manuels : numéro, titre, niveau et contrôle."""
    with zipfile.ZipFile(archive_path) as archive:
        # Au dossier près : `match` acceptait aussi un dossier de trop devant, que l'app ne lit pas.
        names = [name for name in archive.namelist() if re.fullmatch(r"livres/[A-Za-z0-9_-]{1,80}/livre\.json", name)]
        books = [json.loads(archive.read(name)) for name in sorted(names)]
        # L'app passe sans le dire un manuel sans ses pages : la fiche l'annoncerait, et « Compléter » ne pourrait rien.
        inside = set(archive.namelist())
        for name, book in zip(sorted(names), books):
            folder = name.removesuffix("livre.json")
            if folder != f"livres/{book['id']}/":
                raise SystemExit(f"Base des manuels : {folder} n'est pas le dossier de {book['id'][:8]}")
            missing = [part for part in ("pages.json", "lecons.jsonl", "phrases.jsonl") + (("mots.jsonl",) if book.get("layout") == "mots" else ()) if folder + part not in inside]
            if missing:
                raise SystemExit(f"Base des manuels incomplète : {book['id'][:8]} sans {', '.join(missing)}")
            try:
                readable = isinstance(json.loads(archive.read(folder + "pages.json")), dict)
            except ValueError:
                readable = False
            if not readable:
                raise SystemExit(f"Base des manuels : pages illisibles dans {book['id'][:8]}")
    if not books:
        raise SystemExit("Base des manuels vide")
    return [{"id": b["id"], "title": b["title"], "level": b["level"], "control": b.get("control", 0)} for b in books]


def copy(source, expected, app):
    data = Path(source).read_bytes()
    if hashlib.sha256(data).hexdigest() != expected:
        raise SystemExit("La base des manuels n'est pas celle attendue par packaging/base-etude-attendue.txt")
    found = manuals(source)
    (Path(app) / "base-etude.zip").write_bytes(data)
    (Path(app) / "base-etude.json").write_text(json.dumps({"manuals": found}, ensure_ascii=False), encoding="utf-8")
    return found


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--app", type=Path, required=True)
    args = parser.parse_args()
    print(f"Base des manuels : {len(copy(args.source, args.sha256.strip(), args.app))} manuels, paquet privé")
