#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""E4 L10 (contrat r7 § 6) : effets de `PageShift` comparés à la base fixe `ea5c8fe`.

Joue `PageShiftBaseEffectsTests.swift` (API de la base seulement) dans une copie de travail Git détachée de la base,
puis le même fichier et `PageShiftBaseEffectsContextTests.swift` ici. Chaque scénario laisse trois instantanés
(action, reprise, seconde reprise) : fichiers du dossier temporaire, bases SQLite lues table par table, PDF, journal,
message de reprise, lectures IA lancées, bras réellement atteint, lignes E3 et (ici seulement) racines E4.

Normalisation **sans perdre les liens** : une empreinte SHA-256 est remplacée par l'étiquette du fichier qui la porte
(contenu normalisé), `<sha-inconnu>` sinon ; un UUID par une étiquette tirée de tous ses emplois dans l'instantané
(chemins, contenus, colonnes SQL), si bien qu'une carte ou un dossier rattaché au mauvais identifiant change
l'instantané. Dates, `guid` des cartes, ordre des clés JSON et dates des PDF sont neutralisés. Deux fichiers qui
tombent sur le même nom normalisé sont gardés tous les deux (liste), jamais écrasés.

Règles : `contexte-X` (ici) est comparé à `X` (base). Lignes E3 : ici = base moins, au plus, les lignes que le contrat
remplace par l'issue (« modification des pages à reprendre », « Remplacement suspendu », et en retrait/restauration les
replis `brouillons_lecture` / `brouillons_illisibles`) ; aucune ligne en plus. Racines E4 (ici) : chacune vidée, close,
sans fin en trop, une seule issue. Octets du journal : comparés d'une phase à la suivante dans la même exécution.

Usage : python3 -I scripts/comparer_effets_pageshift.py [--base ea5c8fe] [--sortie DOSSIER] [--comparer-seulement]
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
from collections import Counter
from pathlib import Path

DEPOT = Path(__file__).resolve().parent.parent
ESSAIS = Path("Packages/KyokashoKit/Tests/PageShiftTests")
FICHIER = "PageShiftBaseEffectsTests.swift"
FILTRE = "PageShiftRecoveryTests/testEffets"
PHASES = ("1-action", "2-reprise", "3-reprise")

UUID = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
SHA = re.compile(r"\b[0-9a-f]{64}\b")
RACINE = re.compile(r"(?:file://)?/[^\s\"'<>]*?page-shift-test-[0-9A-Fa-f-]{36}")
DATE_ISO = re.compile(r"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?")
DATE_NUM = re.compile(r"\b\d{9,10}\.\d+\b")
PDF_META = re.compile(rb"/(?:CreationDate|ModDate)\s*\([^)]*\)|/ID\s*\[[^\]]*\]")
E3_REMPLACEES = ("ligne modification des pages à reprendre", "ligne Remplacement suspendu")
E3_BROUILLONS = ("repli brouillons_lecture ", "repli brouillons_illisibles ")


def court(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()[:12]


def etiquette(f: Path, brut: bytes) -> bytes:
    """Contenu qui nomme un fichier porteur d'empreinte : PDF sans dates ; texte (JSON trié) sans dates, racine, UUID
    ni empreintes. Deux générations équivalentes d'un même fichier reçoivent la même étiquette."""
    if f.suffix == ".pdf":
        return PDF_META.sub(b"", brut)
    try:
        t = brut.decode("utf-8")
    except UnicodeDecodeError:
        return brut
    try:
        t = json.dumps(json.loads(t), sort_keys=True, ensure_ascii=False)
    except ValueError:
        pass
    for motif, rempl in ((RACINE, "<racine>"), (UUID, "<uuid>"), (SHA, "<sha>"), (DATE_ISO, "<date>"), (DATE_NUM, "<date>")):
        t = motif.sub(rempl, t)
    return t.encode()


class Instantane:
    """Un instantané normalisé ; les étiquettes d'empreinte et d'UUID sont propres à cet instantané."""

    def __init__(self, phase: Path):
        self.phase = phase
        self.racine = phase / "racine"
        self.fichiers = sorted(p for p in self.racine.rglob("*")
                               if p.is_file() and not p.name.endswith(("-wal", "-shm")))
        self.sha: dict[str, str] = {}
        for f in self.fichiers:
            brut = f.read_bytes()
            self.sha[hashlib.sha256(brut).hexdigest()] = "f-" + court(etiquette(f, brut))
        self.elements: list[tuple[str, str]] = []  # (contexte, texte avant étiquetage des UUID)
        self.etat_brut: dict[str, list] = {}
        self._lire()
        self.uuid = self._etiqueter_uuid()

    def pre(self, s: str) -> str:
        """Racine, empreintes (étiquette du fichier porteur), dates ; les UUID restent pour l'étiquetage final."""
        s = RACINE.sub("<racine>", s)
        s = SHA.sub(lambda m: self.sha.get(m.group(0), "<sha-inconnu>"), s)
        s = DATE_ISO.sub("<date>", s)
        return DATE_NUM.sub("<date>", s)

    def contenu(self, donnees: bytes) -> str:
        try:
            t = donnees.decode("utf-8")
        except UnicodeDecodeError:
            return "bin:" + court(donnees)
        try:
            t = json.dumps(json.loads(t), sort_keys=True, ensure_ascii=False)
        except ValueError:
            pass
        return self.pre(t)

    def valeur(self, colonne: str, v):
        if colonne == "guid":  # tiré au hasard à chaque création de carte, comme un UUID
            return "<guid>"
        if isinstance(v, bytes):
            return self.contenu(v)
        if isinstance(v, float) and 5e8 < abs(v) < 2e9:
            return "<date>"
        if isinstance(v, str):
            return self.pre(v)
        return v

    def ajouter(self, cle: str, contexte: str, texte: str) -> None:
        self.elements.append((contexte, texte))
        self.etat_brut.setdefault(cle, []).append(texte)

    def _lire(self) -> None:
        for nom in ("issue.txt", "e3.txt"):
            if (self.phase / nom).exists():
                self.ajouter(nom, nom, self.pre((self.phase / nom).read_text(encoding="utf-8")))
        for f in self.fichiers:
            chemin = self.pre(str(f.relative_to(self.racine)))
            self.elements.append(("chemin", chemin))
            donnees = f.read_bytes()
            if donnees[:16] == b"SQLite format 3\x00":
                for table, ligne in self._sqlite(f):
                    self.ajouter(chemin, f"sql:{UUID.sub('<uuid>', chemin)}:{table}", ligne)
            elif f.suffix == ".pdf":
                self.ajouter(chemin, "pdf", "pdf:" + court(PDF_META.sub(b"", donnees)))
            else:
                self.ajouter(chemin, "fichier:" + UUID.sub("<uuid>", chemin), self.contenu(donnees))

    def _sqlite(self, chemin: Path):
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
                    for r in cur:
                        sortie.append((t, repr(tuple(self.valeur(n, v) for n, v in zip(noms, r)))))
                return sortie
            finally:
                con.close()

    def _etiqueter_uuid(self) -> dict[str, str]:
        emplois: dict[str, list[str]] = {}
        for contexte, texte in self.elements:
            for u in set(UUID.findall(texte)):
                masque = UUID.sub(lambda m: "<moi>" if m.group(0) == u else "<uuid>", texte)
                emplois.setdefault(u, []).append(contexte + "|" + masque)
        return {u: "u-" + court("\n".join(sorted(e)).encode()) for u, e in emplois.items()}

    def final(self, s: str) -> str:
        return UUID.sub(lambda m: self.uuid.get(m.group(0), "<uuid>"), s)

    def etat(self) -> dict:
        etat: dict = {}
        for cle, textes in self.etat_brut.items():
            # Collision de noms normalisés : tous les contenus sont gardés, jamais écrasés.
            etat.setdefault(self.final(cle), []).extend(self.final(t) for t in textes)
        return {k: sorted(v) for k, v in etat.items()}


def jouer(copie: Path, sortie: Path) -> None:
    sortie.mkdir(parents=True, exist_ok=True)
    cmd = ["swift", "test", "--package-path", str(copie / "Packages/KyokashoKit"), "--filter", FILTRE]
    r = subprocess.run(cmd, env={**os.environ, "KYOKASHO_EFFETS_DIR": str(sortie)}, capture_output=True, text=True)
    (sortie.parent / f"{sortie.name}.log").write_text(r.stdout + r.stderr, encoding="utf-8")
    if r.returncode != 0 or "testEffetsComparesALaBase]' passed" not in r.stdout + r.stderr:
        raise SystemExit(f"panne : essais de {copie} (journal {sortie.name}.log)")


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


def scenario(dossier: Path) -> list[dict]:
    etats, precedent = [], None
    for phase in PHASES:
        etat = Instantane(dossier / phase).etat()
        journal = dossier / phase / "racine" / "page-shift.json"
        octets = journal.read_bytes() if journal.exists() else None
        if precedent is not None and octets is not None:
            etat["journal_octets_identiques_a_la_phase_precedente"] = [str(int(octets == precedent))]
        precedent = octets
        etats.append(etat)
    return etats


def ecarts_e3(nom: str, base: list[str], tete: list[str]) -> list[str]:
    lignes_b = [l for t in base for l in t.splitlines() if l.strip()]
    lignes_t = [l for t in tete for l in t.splitlines() if l.strip()]
    pages = nom.removeprefix("contexte-").startswith(("retrait-", "restauration-"))
    manquantes = Counter(lignes_b) - Counter(lignes_t)
    en_plus = Counter(lignes_t) - Counter(lignes_b)
    def admise(l: str) -> bool:
        return l.startswith(E3_REMPLACEES) or (pages and l.startswith(E3_BROUILLONS))
    out = [f"E3 en plus : {l}" for l in en_plus]
    out += [f"E3 manquante non admise : {l}" for l in manquantes if not admise(l)]
    return out


def bloc_defauts(phase: str, bloc: list[str]) -> list[str]:
    tete, lignes = bloc[0], bloc[1:]
    issues = [l for l in lignes if l.split(" ")[1:2] != ["debut"]]
    ok = "videe=1 fermee=1 fins_en_trop=0" in tete and len(lignes) == 2 and len(issues) == 1
    return [] if ok else [f"{phase} E4 {tete} : {lignes}"]


def verifier_e4(dossier: Path) -> tuple[int, list[str]]:
    racines, defauts = 0, []
    for phase in PHASES:
        f = dossier / phase / "e4.txt"
        if not f.exists():
            defauts.append(f"{phase} : e4.txt absent")
            continue
        bloc = None
        for ligne in f.read_text(encoding="utf-8").splitlines():
            if ligne.startswith("racine "):
                if bloc:
                    defauts += bloc_defauts(phase, bloc)
                bloc = [ligne]
                if phase == PHASES[-1]:
                    racines += 1
            elif ligne.strip() and bloc is not None:
                bloc.append(ligne.strip())
        if bloc:
            defauts += bloc_defauts(phase, bloc)
    return racines, defauts


def comparer(sortie: Path, base_sha: str) -> int:
    base, tete = sortie / "base", sortie / "tete"
    noms_base = sorted(s.name for s in base.iterdir() if s.is_dir())
    noms_tete = sorted(s.name for s in tete.iterdir() if s.is_dir())
    paires = [(n, n) for n in noms_base]
    paires += [(n, n.removeprefix("contexte-")) for n in noms_tete if n.startswith("contexte-")]
    differents, compares, racines, non_atteints, atteints = [], 0, 0, [], 0
    for n in sorted(set(noms_tete) - {t for t, _ in paires}):
        differents.append(f"{n} : absent de la base")
    for nom_tete, nom_base in paires:
        if not (tete / nom_tete).is_dir() or not (base / nom_base).is_dir():
            differents.append(f"{nom_tete} : absent d'un côté")
            continue
        eb, et = scenario(base / nom_base), scenario(tete / nom_tete)
        for phase, a, b in zip(PHASES, eb, et):
            compares += 1
            e3a, e3b = a.pop("e3.txt", []), b.pop("e3.txt", [])
            e = [k for k in sorted(set(a) | set(b)) if a.get(k) != b.get(k)]
            if e:
                differents.append(f"{nom_tete} {phase} : {', '.join(e)}")
            differents += [f"{nom_tete} {phase} : {x}" for x in ecarts_e3(nom_tete, e3a, e3b)]
        n, defauts = verifier_e4(tete / nom_tete)
        racines += n
        differents += [f"{nom_tete} : {d}" for d in defauts]
        if nom_tete == nom_base:
            issue = (base / nom_base / "1-action" / "issue.txt").read_text(encoding="utf-8")
            m = re.search(r"^bras_atteint (\d+)$", issue, re.M)
            if m and not re.search(r"-nominal$|^entrelacement-|^journal-", nom_base):
                if m.group(1) == "0":
                    non_atteints.append(nom_base)
                else:
                    atteints += 1
    print(f"Base {base_sha} ; {len(paires)} scénarios ({len(noms_base)} base, {len(noms_tete) - len(noms_base)} avec "
          f"contexte), {compares} instantanés comparés ; {racines} racines E4 vérifiées ; sortie {sortie}")
    print(f"Bras programmés réellement atteints : {atteints} ; non atteints (équivalents au nominal, ne prouvent "
          f"rien de plus) : {len(non_atteints)}")
    for n in non_atteints:
        print("NON ATTEINT", n)
    for d in differents:
        print("ÉCART", d)
    print("RESULTAT", "OK" if not differents else f"ÉCARTS {len(differents)}")
    return 0 if not differents else 1


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--base", default="ea5c8fe")
    p.add_argument("--sortie", type=Path, default=None)
    p.add_argument("--comparer-seulement", action="store_true", help="relit base/ et tete/ déjà produits")
    args = p.parse_args()
    sortie = (args.sortie or Path(tempfile.mkdtemp(prefix="effets-pageshift-"))).resolve()
    if not args.comparer_seulement:
        produire(sortie, args.base)
    return comparer(sortie, args.base)


if __name__ == "__main__":
    sys.exit(main())
