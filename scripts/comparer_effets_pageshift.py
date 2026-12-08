#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""E4 L10 (contrat r7 § 6) : effets de `PageShift` comparés à la base fixe `ea5c8fe`.

Joue `PageShiftBaseEffectsTests.swift` (API de la base seulement) dans une copie de travail Git détachée de la base,
puis le même fichier et `PageShiftBaseEffectsContextTests.swift` ici. Chaque scénario laisse trois instantanés
(action, reprise, seconde reprise) : fichiers du dossier temporaire, bases SQLite lues table par table, PDF,
journal, message de reprise et nombre de lectures IA lancées. Seuls les UUID, empreintes, dates, chemins du dossier
temporaire et métadonnées de date des PDF sont neutralisés. `drive-contexte-*` (ici) est comparé à `drive-*` (base).

Usage : python3 -I scripts/comparer_effets_pageshift.py [--base ea5c8fe] [--sortie DOSSIER]
Code 0 : effets identiques partout ; 1 : écarts (listés) ; 2 : panne de l'outil.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

DEPOT = Path(__file__).resolve().parent.parent
ESSAIS = Path("Packages/KyokashoKit/Tests/PageShiftTests")
FICHIER = "PageShiftBaseEffectsTests.swift"
FILTRE = "PageShiftRecoveryTests/testEffets"

UUID = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
SHA = re.compile(r"\b[0-9a-f]{64}\b")
RACINE = re.compile(r"(?:file://)?/[^\s\"'<>]*?page-shift-test-<uuid>")
DATE_ISO = re.compile(r"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?")
DATE_NUM = re.compile(r"\b\d{9,10}\.\d+\b")
PDF_META = re.compile(rb"/(?:CreationDate|ModDate)\s*\([^)]*\)|/ID\s*\[[^\]]*\]")


def texte(s: str) -> str:
    s = UUID.sub("<uuid>", s)
    s = SHA.sub("<sha>", s)
    s = RACINE.sub("<racine>", s)
    s = DATE_ISO.sub("<date>", s)
    return DATE_NUM.sub("<date>", s)


def contenu(donnees: bytes) -> str:
    """Texte normalisé ; JSON relu et réécrit clés triées (l'ordre d'encodage n'est pas un effet)."""
    try:
        t = donnees.decode("utf-8")
    except UnicodeDecodeError:
        return "bin:" + hashlib.sha256(donnees).hexdigest()[:16]
    try:
        t = json.dumps(json.loads(t), sort_keys=True, ensure_ascii=False)
    except ValueError:
        pass
    return texte(t)


def valeur(v):
    if isinstance(v, bytes):
        return contenu(v)
    if isinstance(v, float) and 5e8 < abs(v) < 2e9:
        return "<date>"
    if isinstance(v, str):
        return texte(v)
    return v


def base_sqlite(chemin: Path) -> list:
    with tempfile.TemporaryDirectory() as tmp:
        copie = Path(tmp) / chemin.name
        for suffixe in ("", "-wal", "-shm"):
            source = Path(str(chemin) + suffixe)
            if source.exists():
                shutil.copy2(source, Path(str(copie) + suffixe))
        con = sqlite3.connect(copie)
        try:
            tables = [r[0] for r in con.execute(
                "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")]
            sortie = []
            for t in tables:
                cur = con.execute(f'SELECT * FROM "{t}"')
                noms = [d[0] for d in cur.description]
                # `guid` des cartes : tiré au hasard à chaque création, comme un UUID.
                lignes = [tuple("<guid>" if n == "guid" else valeur(v) for n, v in zip(noms, r)) for r in cur]
                sortie.append([t, sorted(map(repr, lignes))])
            return sortie
        finally:
            con.close()


def instantane(phase: Path) -> dict:
    etat = {"issue": texte((phase / "issue.txt").read_text(encoding="utf-8"))}
    racine = phase / "racine"
    # Plusieurs dossiers nommés par UUID (archive du retrait, travail de la restauration) : comparés comme un
    # ensemble, sans ordre, pour ne pas les confondre une fois les noms neutralisés.
    groupes: dict[str, dict] = {}
    for f in sorted(p for p in racine.rglob("*") if p.is_file()):
        if f.name.endswith(("-wal", "-shm")):
            continue
        brut = str(f.relative_to(racine))
        m = UUID.search(brut)
        cible = etat
        if m:
            cle = brut[:m.end()]
            cible = groupes.setdefault(cle, {})
            brut = "<uuid>" + brut[m.end():]
        nom = texte(brut)
        donnees = f.read_bytes()
        if donnees[:16] == b"SQLite format 3\x00":
            cible[nom] = base_sqlite(f)
        elif f.suffix == ".pdf":
            cible[nom] = "pdf:" + hashlib.sha256(PDF_META.sub(b"", donnees)).hexdigest()[:16]
        else:
            cible[nom] = contenu(donnees)
    for prefixe in sorted({texte(k) for k in groupes}):
        etat[prefixe + "/*"] = sorted(json.dumps(v, sort_keys=True, ensure_ascii=False)
                                      for k, v in groupes.items() if texte(k) == prefixe)
    return etat


def jouer(copie: Path, sortie: Path) -> None:
    sortie.mkdir(parents=True, exist_ok=True)
    cmd = ["swift", "test", "--package-path", str(copie / "Packages/KyokashoKit"), "--filter", FILTRE]
    r = subprocess.run(cmd, env={**os.environ, "KYOKASHO_EFFETS_DIR": str(sortie)},
                       capture_output=True, text=True)
    (sortie.parent / f"{sortie.name}.log").write_text(r.stdout + r.stderr, encoding="utf-8")
    if r.returncode != 0 or "testEffetsComparesALaBase]' passed" not in r.stdout + r.stderr:
        raise SystemExit(f"panne : essais de {copie} (journal {sortie.name}.log)")


def ecarts(a: dict, b: dict) -> list[str]:
    cles = sorted(set(a) | set(b))
    return [c for c in cles if a.get(c) != b.get(c)]


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--base", default="ea5c8fe")
    p.add_argument("--sortie", type=Path, default=Path(tempfile.mkdtemp(prefix="effets-pageshift-")))
    p.add_argument("--comparer-seulement", action="store_true", help="relit base/ et tete/ déjà produits")
    args = p.parse_args()
    sortie = args.sortie.resolve()
    if not args.comparer_seulement:
        produire(sortie, args.base)
    return comparer(sortie, args.base)


def produire(sortie: Path, base_sha: str) -> None:
    copie = sortie / "copie-base"
    subprocess.run(["git", "-C", str(DEPOT), "worktree", "add", "--detach", str(copie), base_sha], check=True,
                   capture_output=True)
    try:
        shutil.copy2(DEPOT / ESSAIS / FICHIER, copie / ESSAIS / FICHIER)
        jouer(copie, sortie / "base")
        jouer(DEPOT, sortie / "tete")
    finally:
        # Copie jetable mise à la corbeille (jamais effacée), puis oubliée par Git.
        subprocess.run(["trash", str(copie)], capture_output=True)
        subprocess.run(["git", "-C", str(DEPOT), "worktree", "prune"], capture_output=True)



def comparer(sortie: Path, base_sha: str) -> int:
    base, tete = sortie / "base", sortie / "tete"
    paires = [(s.name, s.name) for s in sorted(base.iterdir())]
    paires += [(s.name, "drive-" + s.name.removeprefix("drive-contexte-")) for s in sorted(tete.iterdir())
               if s.name.startswith("drive-contexte-")]
    manquants = sorted({s.name for s in tete.iterdir()} - {t for t, _ in paires})
    differents, compares = [], 0
    for nom_tete, nom_base in paires:
        if not (tete / nom_tete).is_dir():
            differents.append(f"{nom_tete} : absent ici")
            continue
        for phase in ("1-action", "2-reprise", "3-reprise"):
            compares += 1
            e = ecarts(instantane(base / nom_base / phase), instantane(tete / nom_tete / phase))
            if e:
                differents.append(f"{nom_tete} {phase} : {', '.join(e)}")
    for m in manquants:
        differents.append(f"{m} : absent de la base")
    print(f"Base {base_sha} ; {len(paires)} scénarios, {compares} instantanés comparés ; sortie {sortie}")
    for d in differents:
        print("ÉCART", d)
    print("RESULTAT", "OK" if not differents else f"ÉCARTS {len(differents)}")
    return 0 if not differents else 1


if __name__ == "__main__":
    sys.exit(main())
