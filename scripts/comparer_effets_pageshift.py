#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""E4 L10 (contrat r8 § 6 bis, P1) : effets de `PageShift` comparés à la base fixe `ea5c8fe`, **effets seulement**.

Aucune lecture E4 : les issues E4 sont prouvées par des essais Swift nommés (P2). Le harnais (`PageShiftBaseEffectsTests
.swift` et `Adapters.swift`, superposés à une copie Git détachée de la base) écrit, par scénario et par phase (`0-avant`,
`1-action`, `2-reprise`, `3-reprise`) : la racine du scénario (fichiers, SQLite), les dossiers `PageEdit-*` apparus
(`temporaires`), `issue.txt` (racine exacte, erreur reçue, message, relances par document avec réservation, identifiant
ouvert, compteurs par crochet, mode par rôle, résultat par appel, montages), `e3.txt` (flux E3 cumulatif **ordonné**) et
`empreintes.txt` (noms déclarés).

Deux temps (P1.11) :
- `--reference` : joue la base seule, contrôle le relevé contre le temps 1 (inventaire = annexe normative : erreur,
  cause, message, lignes E3 nouvelles en multiensemble, montages, profils, résultat par appel, contraintes B), contrôle
  la tenue du relevé (témoin du centre, témoin d'ordre, zone/niveau/référence) et écrit `scripts/reference_base_l10.txt`
  (issues, flux E3 ordonnés, table des retraits). Le relevé est relu par Codex puis accepté dans l'inventaire (ligne
  `acceptation`).
- défaut : joue base et tête, exige l'acceptation (empreintes du relevé, des retraits, du harnais), compare les états
  normalisés base/tête, l'E3 de la tête au relevé moins la table des retraits, les issues au relevé, et vérifie modes,
  montages, compteurs, profils, inventaire et provenance.

Usage : python3 -I scripts/comparer_effets_pageshift.py [--base ea5c8fe] [--sortie DOSSIER] [--reference]
        [--comparer-seulement] [--sous-ensemble CLE,CLE] [--annexe ANNEXE.md]
Code 0 : OK complet ; 1 : écarts (listés) ; 2 : panne de l'outil.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import secrets
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

DEPOT = Path(__file__).resolve().parent.parent
ESSAIS = Path("Packages/KyokashoKit/Tests/PageShiftTests")
HARNAIS_BASE = ("PageShiftBaseEffectsTests.swift", "Adapters.swift")
HARNAIS_TETE = HARNAIS_BASE + ("PageShiftBaseEffectsContextTests.swift",)
PRODUCTION = ("App", "Packages/KyokashoKit/Sources")
INVENTAIRE = DEPOT / "scripts/inventaire_effets_l10.txt"
OBLIGATIONS = DEPOT / "scripts/obligations_l10.txt"
REFERENCE = DEPOT / "scripts/reference_base_l10.txt"
CONSERVATION = frozenset({"reprise-repetee-refus"})  # journal conservé sans réécriture (P3, octets identiques)
BASE_FIXE = "ea5c8fe"  # r8.1 point 6 : seule base admise (P1.11)
ACCEPTATION = re.compile(r"base=ea5c8fe harnais=[0-9a-f]{64} reference=[0-9a-f]{64} retraits=[0-9a-f]{64}")
FILTRE = "PageShiftRecoveryTests/testEffets"
PHASES = ("0-avant", "1-action", "2-reprise", "3-reprise")

UUID = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
SHA = re.compile(r"\b[0-9a-f]{64}\b")
JETON = re.compile(r"⟦([0-9a-f]{64})⟧")
LITTERAL = re.compile(r"⟪(\d+)⟫")
DATE_ISO = re.compile(r"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?")
DATE_NUM = re.compile(r"\b\d{9,10}\.\d+\b")
# r8.1 point 5 (P1.3) : temps SQL neutralisés **par liste fermée** (table, colonne), relevée sur les bases de la série
# de base (dates texte ISO de GRDB ; aucune colonne flottante de date). Ailleurs dans SQL, aucune neutralisation de date.
DATES_SQL = frozenset({
    ("bookmark", "createdAt"), ("document", "importedAt"), ("highlight", "createdAt"), ("inkDrawing", "updatedAt"),
    ("ocrResult", "createdAt"), ("pageComment", "createdAt"), ("pageComment", "updatedAt"), ("pageEdit", "appliedAt"), ("pageEdit", "purgedAt"),
    ("card", "createdAt"), ("card", "due"), ("card", "modifiedAt"), ("deck", "createdAt"),
    ("noteTemplate", "modifiedAt"), ("reviewLog", "reviewedAt"),
})
# Passage 18 : porteur PDF par sa structure : en-tête `%PDF-x.y` suivi d'une fin de ligne, au moins un objet
# `n g obj`, un `startxref` suivi de son décalage, puis `%%EOF` en fin de fichier.
PDF_STRUCTURE = re.compile(rb"%PDF-\d\.\d[\r\n].*?\d+ \d+ obj\b.*\bstartxref[\r\n]+\d+[\r\n]+%%EOF[\r\n]*", re.S)
PDF_META = re.compile(rb"/(?:CreationDate|ModDate)\s*\([^)]*\)|/ID\s*\[[^\]]*\]")
# Lignes héritées que § 3 remplace par une issue E4 dans une racine L10, et replis brouillons d'un retrait/restauration.
BLOC = "modification des pages à reprendre"
SUSPENDU = "Remplacement suspendu : nouvelle version PDF introuvable"
BROUILLONS = ("brouillons_lecture", "brouillons_illisibles")
# Clés dont l'action (phase 1) est un vrai `reconcile` (montage puis reprise dans l'action).
RECONCILE_ACTION = {"reprise-bases-indisponibles-nominal", "reprise-synchronisation-levee-nominal",
                    "reprise-ancien-journal-lecture-levee-nominal", "reprise-sans-journal-synchro-levee"}
TEMOIN_CENTRE = "temoin-centre-import-titres"
TEMOIN_ORDRE = "journal-remplacement-pdf-absent-retrait-panne513%40reprise.retrait_journal".replace("%40", "@")  # voir AROBASE


class Opaque:
    """Valeur SQL comparée telle quelle, sans aucun filtre (passage 18)."""

    def __init__(self, texte: str):
        self.texte = texte


def sans_doublon(paires: list) -> dict:
    if len({k for k, _ in paires}) != len(paires):
        raise ValueError("clé doublée")
    return dict(paires)


def refuser(x: str):
    raise ValueError(f"valeur non conservée au décodage : {x}")


class Panne(Exception):
    pass


def court(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()[:12]


def sha_fichier(f: Path) -> str:
    return hashlib.sha256(f.read_bytes()).hexdigest()


# Garde-fou anti-fuite (décision de NOxygen59, 09/12/2026) : le hook de commit prend les clés `<scénario>` arobase
# `<crochet>` (ex. `journal.lecture`) pour des adresses. Dans les trois fichiers versionnés `scripts/*_l10.txt`, le `@` est donc écrit `%40` ; ces deux
# fonctions sont les seules à les lire et à les écrire. Les clés des dossiers de série et des essais gardent le `@` ;
# une clé écrite en littéral dans un source Python l'est aussi avec `%40`, décodée sur place (même garde-fou).
AROBASE = "%40"


def lire_l10(f: Path) -> str:
    texte = f.read_text(encoding="utf-8")
    if "@" in texte:
        raise Panne(f"{f.name} : « @ » non encodé")
    return texte.replace(AROBASE, "@")


def ecrire_l10(f: Path, texte: str) -> None:
    if AROBASE in texte:
        raise Panne(f"{f.name} : « {AROBASE} » déjà dans le texte, encodage ambigu")
    f.write_text(texte.replace("@", AROBASE), encoding="utf-8")


# ---------------------------------------------------------------------------------------------------------------------
# Inventaire, obligations, annexe (P1.1)

class Ligne:
    """Une ligne de l'annexe (sections A, B, C) ou le témoin T, cellules verbatim."""

    def __init__(self, cellules: list[str]):
        if len(cellules) != 11:
            raise Panne(f"ligne d'inventaire à {len(cellules)} colonnes : {cellules[:2]}")
        self.cellules = cellules
        (self.section, cle, paire, self.mode_base, self.mode_tete, self.roles, self.bras, atteinte, montages,
         self.journal0, self.resultat) = cellules
        self.cle, self.paire = cle.strip("`"), paire.strip("`")
        self.atteinte = lire_atteinte(atteinte)
        if len(self.atteinte) != 4:
            raise Panne(f"{self.cle} : atteinte « {atteinte} »")
        self.montages = montages_attendus(montages)
        # Le bras d'une garde ou d'un déclencheur SQL se déclare comme montage (`1:garde.sauvegarde.posee=1`).
        for phase, role, nom, n in re.findall(MONTAGE, self.bras):
            self.montages[phase][f"{role or '-'}:{nom}"] += int(n)

    @property
    def drive(self) -> bool:
        return self.paire.startswith(("drive", "entrelacement-"))


ATTEINTE = re.compile(r"`[^`]+`=\d+(?: et `[^`]+`=\d+)*(?: \([^)]*\))?|-|\d+")


def lire_atteinte(cellule: str) -> list:
    """Par phase : `-` (aucun compteur), un total `n`, ou des compteurs **par crochet** {crochet: n}."""
    sortie = []
    for x in ATTEINTE.findall(cellule):
        crochets = re.findall(r"`([^`]+)`=(\d+)", x)
        sortie.append({c: int(n) for c, n in crochets} if crochets else x)
    if ATTEINTE.sub("", cellule).strip():
        raise Panne(f"atteinte illisible : {cellule}")
    return sortie


MONTAGE = r"`(\d):(?:([AB]):)?([^`]+)=(\d+)`"


def montages_attendus(cellule: str) -> dict[str, Counter]:
    """`phase:[rôle:]nom=n` → {phase: Counter("rôle:nom" → n)} ; rôle `-` par défaut."""
    sortie: dict[str, Counter] = {p: Counter() for p in "0123"}
    if cellule.strip() in ("—", ""):
        return sortie
    trouves = re.findall(MONTAGE, cellule)
    if not trouves:
        raise Panne(f"montages illisibles : {cellule}")
    for phase, role, nom, n in trouves:
        sortie[phase][f"{role or '-'}:{nom}"] += int(n)
    return sortie


def lire_tsv(f: Path) -> tuple[str | None, list[Ligne]]:
    acceptation, lignes = None, []
    for brut in lire_l10(f).splitlines():
        if brut.startswith("acceptation"):
            # r8.1 point 6 : une seule ligne, `aucune` ou la forme exacte d'une acceptation ; sinon panne.
            if acceptation is not None:
                raise Panne(f"{f.name} : ligne acceptation en double")
            acceptation = brut.removeprefix("acceptation ")
            if acceptation != "aucune" and not ACCEPTATION.fullmatch(acceptation):
                raise Panne(f"{f.name} : acceptation mal formée « {acceptation} »")
        elif brut.strip() and not brut.startswith("#"):
            lignes.append(Ligne(brut.split("\t")))
    return acceptation, lignes


def lignes_annexe(annexe: Path) -> list[list[str]]:
    sortie, section = [], None
    for l in annexe.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^## ([ABC])\. ", l)
        if m:
            section = m.group(1)
        elif section and l.startswith("| `"):
            sortie.append([section] + [c.strip() for c in l.strip()[1:-1].split(" | ")])
    return sortie


def ecarts_inventaire(inventaire: list[Ligne], obligations: list[Ligne], annexe: Path | None) -> list[str]:
    out = []
    cles = Counter(l.cle for l in inventaire)
    out += [f"inventaire : clé en double {c}" for c, n in cles.items() if n > 1]
    par_cle = {l.cle: l for l in inventaire}
    for o in obligations:
        if o.section not in "AB":
            out.append(f"obligations : section {o.section} pour {o.cle}")
        if par_cle.get(o.cle) is None:
            out.append(f"obligation absente de l'inventaire : {o.cle}")
        elif par_cle[o.cle].cellules != o.cellules:
            out.append(f"obligation différente dans l'inventaire : {o.cle}")
    if annexe is not None:
        ann = lignes_annexe(annexe)
        if [l.cellules for l in obligations] != [c for c in ann if c[0] in "AB"]:
            out.append("obligations_l10.txt ≠ sections A et B de l'annexe")
        if [l.cellules for l in inventaire if l.section != "T"] != ann:
            out.append("inventaire ≠ sections A, B, C de l'annexe")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Instantanés normalisés (P1.3, P1.4, P1.5, P1.9)

def entrees(racine: Path) -> tuple[list[tuple[str, str, Path]], list[str]]:
    """Parcours **sans suivi de lien** : (chemin relatif, type, chemin) pour fichier, lien, dossier (même vide).
    `-wal`/`-shm` réguliers d'une base SQLite identifiée : exclus (lus avec leur base). Type inconnu : écart."""
    sortie, defauts = [], []
    if racine.is_symlink():
        return sortie, [f"lien à la place de {racine.name} : jamais suivi"]
    if not racine.is_dir():
        # Absence légitime (`temporaires` n'est créé que s'il y a des entrées) ; tout autre type : défaut.
        return sortie, ([f"{racine.name} n'est pas un dossier"] if racine.exists() else [])
    erreurs: list[OSError] = []
    for dossier, sous, fichiers in os.walk(racine, followlinks=False, onerror=erreurs.append):
        for nom in sorted(sous + fichiers):
            p = Path(dossier) / nom
            rel = str(p.relative_to(racine))
            mode = os.lstat(p).st_mode
            if stat.S_ISLNK(mode):
                sortie.append((rel, "lien", p))
            elif stat.S_ISDIR(mode):
                sortie.append((rel, "dossier", p))
            elif stat.S_ISREG(mode):
                if nom.endswith(("-wal", "-shm")) and est_sqlite(Path(dossier) / nom[:-4]):
                    continue
                sortie.append((rel, "fichier", p))
            else:
                defauts.append(f"type d'entrée inconnu : {rel}")
    # r8.1 (passage 9, constat 2) : une erreur d'énumération n'est jamais un sous-arbre vide.
    defauts += [f"énumération impossible : {e.filename}" for e in erreurs]
    return sortie, defauts


def est_sqlite(f: Path) -> bool:
    """Base SQLite identifiée : fichier régulier (jamais un lien) à l'en-tête SQLite."""
    try:
        if not stat.S_ISREG(os.lstat(f).st_mode):
            return False
    except FileNotFoundError:
        return False
    with open(f, "rb") as h:
        return h.read(16) == b"SQLite format 3\x00"


def etiquette(f: Path, brut: bytes) -> bytes:
    """Contenu qui nomme un fichier porteur d'empreinte : PDF sans dates ; texte (JSON trié) sans dates, UUID ni
    empreintes."""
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
    for motif, rempl in ((UUID, "<uuid>"), (SHA, "<sha>"), (DATE_ISO, "<date>"), (DATE_NUM, "<date>")):
        t = motif.sub(rempl, t)
    return t.encode()


def racine_de(phase: Path) -> str | None:
    f = sans_lien(phase / "issue.txt", fichier=True)
    if not f.exists():
        return None
    m = re.search(r"^racine (.+)$", f.read_text(encoding="utf-8"), re.M)
    return m.group(1) if m else None


def motif_racine(racine: str | None) -> re.Pattern | None:
    """Racine **exacte** de l'exécution, sur frontière de composant (aussi sous `/private`, même dossier)."""
    if not racine:
        return None
    formes = [re.escape(racine)]
    if racine.startswith("/var/"):
        formes.append(re.escape("/private" + racine))
    # r8.1 point 5 (P1.4) : ancrée au début (jamais précédée d'un caractère de chemin) et sur frontière de composant.
    return re.compile(r"(?<![\w/.~%-])(?:file://)?(?:" + "|".join(formes) + r")(?=/|$|[\s\"'<>,}\]])")


def registre(phases: list[Path]) -> dict[str, str]:
    """Empreinte → identité, pour tout un scénario : nom déclaré (`d-…`), sinon contenu normalisé de son porteur."""
    declarees: dict[str, list[str]] = {}
    contenus: dict[str, str] = {}
    for phase in phases:
        f = sans_lien(phase / "empreintes.txt", fichier=True)
        for ligne in (f.read_text(encoding="utf-8").splitlines() if f.exists() else []):
            if ligne.strip():
                nom, sha = ligne.rsplit(" ", 1)
                if nom not in declarees.setdefault(sha, []):
                    declarees[sha].append(nom)
        for sous in ("racine", "temporaires"):
            for _, sorte, fic in entrees(phase / sous)[0]:
                if sorte == "fichier":
                    brut = fic.read_bytes()
                    contenus.setdefault(hashlib.sha256(brut).hexdigest(), "c-" + court(etiquette(fic, brut)))
    sortie = dict(contenus)
    sortie.update({h: "d-" + "+".join(sorted(n)) for h, n in declarees.items()})
    return sortie


class Instantane:
    """Un instantané normalisé ; `sha` : registre du scénario."""

    def __init__(self, phase: Path, sha: dict[str, str] | None = None):
        self.phase = phase
        self.racine = phase / "racine"
        self.racine_txt = racine_de(phase)
        self.motif = motif_racine(self.racine_txt)
        self.sha = sha if sha is not None else registre([phase])
        self.sans_porteur: set[str] = set()
        self.defauts: list[str] = []
        self.litteraux: list[str] = []
        # Passage 13 : occurrences de la racine dans le reste d'une valeur ancrée, masquées pour `pre` et rendues
        # **telles quelles** par `final()` (aucun marqueur ajouté) ; jeton à usage unique, introuvable dans les données.
        self.bruts: list[str] = []
        self.jeton_brut = "\ue000" + secrets.token_hex(8)
        self.entrees, d = entrees(self.racine)
        self.fichiers = {rel for rel, sorte, _ in self.entrees if sorte == "fichier"}
        self.defauts += d
        self.temporaires: list[tuple[str, str, Path]] = []
        temp, d = entrees(phase / "temporaires")
        self.defauts += d
        # Seul le suffixe UUID de `PageEdit-<UUID>` est neutralisé ; rangés par contenu pour garder la multiplicité.
        groupes: dict[str, list[tuple[str, str, Path]]] = {}
        for rel, sorte, p in temp:
            groupes.setdefault(rel.split("/", 1)[0], []).append((rel, sorte, p))
        signes = sorted(groupes, key=lambda g: court("\n".join(
            f"{r.split('/', 1)[-1]}|{s}|{court(p.read_bytes()) if s == 'fichier' else ''}" for r, s, p in groupes[g]
        ).encode()))
        for i, g in enumerate(signes):
            if not re.fullmatch(r"PageEdit-" + UUID.pattern, g):
                self.defauts.append(f"temporaire inattendu : {g}")
            for rel, sorte, p in groupes[g]:
                self.temporaires.append((f"temporaires/PageEdit-#{i}" + rel[len(g):], sorte, p))
        self.par_contenu: dict[str, list[str]] = {}
        self.par_octets: dict[str, list[str]] = {}
        for rel, sorte, f in self.entrees:
            if sorte == "fichier":
                brut = f.read_bytes()
                self.par_contenu.setdefault("c-" + court(etiquette(f, brut)), []).append(rel)
                self.par_octets.setdefault(hashlib.sha256(brut).hexdigest(), []).append(rel)
        self.elements: list[tuple[str, str]] = []
        self.etat_brut: dict[str, list] = {}
        self._lire()
        self.uuid = self._etiqueter_uuid()

    def pre(self, s: str, dates: bool = True) -> str:
        if self.motif is not None:
            s = self.motif.sub("<racine>", s)
        s = SHA.sub(self._sha, s)
        if not dates:
            return s
        s = DATE_ISO.sub("<date>", s)
        return DATE_NUM.sub("<date>", s)

    def _sha(self, m: re.Match) -> str:
        if m.group(0) in self.sha:
            return f"⟦{m.group(0)}⟧"
        self.sans_porteur.add(m.group(0))
        return "<sha-inconnu>"

    def identite(self, s: str) -> str:
        return JETON.sub(lambda m: self.sha[m.group(1)], s)

    def masquer(self, chemins: list[str]) -> str:
        return ",".join(sorted(UUID.sub(lambda m: self.uuid.get(m.group(0), "<uuid>"), SHA.sub("<sha>", c))
                               for c in chemins))

    def lien(self, h: str, dossier: str | None) -> str:
        ident = self.sha[h]
        chemins = self.par_contenu.get(ident, []) if ident.startswith("c-") else self.par_octets.get(h, [])
        exacts = self.par_octets.get(h, [])
        if not exacts:
            octets = "~octets-absents"
        elif dossier is not None and any(str(Path(c).parent) == dossier for c in exacts):
            octets = "!local"
        else:
            octets = f"!ailleurs[{self.masquer(exacts)}]"
        return f"{ident}@[{self.masquer(chemins)}]{octets}"

    def proteger_journal(self, v):
        """P1.4 : chemins du journal hors de la racine exacte laissés **littéraux** (aucun filtre générique)."""
        if isinstance(v, list):
            return [self.proteger_journal(x) for x in v]
        if isinstance(v, dict):
            return {k: self.proteger_journal(x) for k, x in v.items()}
        # r8.1 (passage 7, constat 6) : une valeur n'est « sous la racine » que si elle **commence** par elle (valeur =
        # racine, ou racine + `/`, aussi sous `/private` et `file://`) ; toute autre valeur qui contient un chemin absolu
        # ou la racine ailleurs reste littérale.
        # Passage 9, constat 3 : toute valeur qui contient une barre oblique est un chemin possible ; hors ancrage
        # strict au début de la valeur, elle reste littérale (les journaux relevés n'ont que des chemins absolus).
        if isinstance(v, str) and "/" in v and not self.ancree(v):
            self.litteraux.append(v)
            return f"⟪{len(self.litteraux) - 1}⟫"
        return self.projeter(v) if isinstance(v, str) else v

    def projeter(self, v: str) -> str:
        """Passage 12 (P1.4) : seul le préfixe ancré au début de la valeur devient `<racine>` ; toute autre occurrence
        d'une forme de la racine dans le reste reste littérale (jamais projetée par `pre`)."""
        f = max((f for f in self.formes() if v == f or v.startswith(f + "/")), key=len, default=None)
        if f is None:
            return v
        if self.jeton_brut in v:
            raise Panne("jeton de masquage présent dans les données")
        reste = v[len(f):]
        formes = sorted(self.formes(), key=len, reverse=True)
        motif = re.compile("|".join(re.escape(x) for x in formes))

        def garder(m: re.Match) -> str:
            self.bruts.append(m.group(0))
            return f"{self.jeton_brut}:{len(self.bruts) - 1}\ue001"

        return "<racine>" + motif.sub(garder, reste)

    def formes(self) -> list[str]:
        if not self.racine_txt:
            return []
        f = [self.racine_txt] + (["/private" + self.racine_txt] if self.racine_txt.startswith("/var/") else [])
        return f + ["file://" + x for x in f]

    def ancree(self, v: str) -> bool:
        return any(v == f or v.startswith(f + "/") for f in self.formes())

    def contenu(self, donnees: bytes, dossier: str | None = None, journal: bool = False, dates: bool = True) -> str:
        try:
            t = donnees.decode("utf-8")
        except UnicodeDecodeError:
            return "bin:" + court(donnees)
        try:
            v = json.loads(t)
            if journal:
                v = self.proteger_journal(v)
            t = json.dumps(self.nommes(v, dossier), sort_keys=True, ensure_ascii=False)
        except ValueError:
            # r8.1 point 5 (P1.4), passage 11 : un journal non JSON n'a pas de champs ; le texte **entier** est la valeur.
            # Ancré (égal à la racine, ou racine + `/` au début) : projeté ; sinon littéral en bloc, sans aucun filtre
            # (ni découpage par blancs ou guillemets, ni dates, ni empreintes).
            if journal:
                if not self.ancree(t):
                    self.litteraux.append(t)
                    return f"⟪{len(self.litteraux) - 1}⟫"
                t = self.projeter(t)
        return self.pre(t, dates=dates)

    def nommes(self, v, dossier: str | None):
        """Inventaire nom → empreinte : `⟨=⟩` si le fichier nommé du même dossier a exactement ces octets, `⟨≠⟩`
        sinon (lu sans suivre de lien : un lien n'est jamais un fichier nommé)."""
        if isinstance(v, list):
            return [self.nommes(x, dossier) for x in v]
        if not isinstance(v, dict):
            return v
        sortie = {}
        for k, x in v.items():
            if dossier is not None and isinstance(x, str) and SHA.fullmatch(x):
                f = self.racine / dossier / k
                regulier = str(Path(dossier) / k) in self.fichiers  # porteur inventorié, jamais à travers un lien
                x += "⟨=⟩" if regulier and sha_fichier(f) == x else "⟨≠⟩"
            sortie[k] = self.nommes(x, dossier)
        return sortie

    @staticmethod
    def copie_datee(ligne: dict, noms: list[str]) -> tuple:
        """Comparaison intégrale (09/12) : `pageEditRow.rowJSON` recopie une ligne de `tableName`. Passage 17 : projection
        **injective** par enveloppe, appliquée à toute ligne : `{"ligne": …, "dates_normalisees": [champs]}` si le JSON
        est lisible, `{"illisible": octets en base64}` sinon. Un champ `f` n'est neutralisé (seul `text._0`, autres
        membres gardés) que si `(tableName, f)` ∈ `DATES_SQL`, la cellule a la forme `{"text": {"_0": <date ISO>}}`, et
        il est alors nommé dans `dates_normalisees` : une valeur d'entrée ne peut jamais imiter une date neutralisée."""
        brut, table = ligne.get("rowJSON"), ligne.get("tableName")
        try:
            # Passage 18 : décodage sans perte exigé (clé doublée, décimal, NaN/Infinity → copie opaque).
            v = json.loads(brut.decode("utf-8") if isinstance(brut, bytes) else brut, object_pairs_hook=sans_doublon,
                           parse_float=refuser, parse_constant=refuser)
            dates = []
            if isinstance(v, dict):
                for f, cellule in v.items():
                    texte = cellule.get("text") if isinstance(cellule, dict) else None
                    d = texte.get("_0") if isinstance(texte, dict) else None
                    if (table, f) in DATES_SQL and isinstance(d, str) and DATE_ISO.fullmatch(d):
                        texte["_0"] = "<date>"
                        dates.append(f)
            enveloppe = {"ligne": v, "dates_normalisees": sorted(dates)}
        except (TypeError, ValueError, UnicodeDecodeError):
            octets = brut if isinstance(brut, bytes) else str(brut).encode("utf-8")
            ligne["rowJSON"] = Opaque(f"opaque:{type(brut).__name__}:" + base64.b64encode(octets).decode("ascii"))
            return tuple(ligne[n] for n in noms)
        neuf = json.dumps(enveloppe, sort_keys=True, ensure_ascii=False)
        ligne["rowJSON"] = neuf.encode("utf-8") if isinstance(brut, bytes) else neuf
        return tuple(ligne[n] for n in noms)

    def valeur(self, table: str, colonne: str, v):
        if colonne == "guid":
            return "<guid>"
        if isinstance(v, bytes):
            return self.contenu(v, dates=False)  # BLOB SQL : aucune neutralisation de date hors `DATES_SQL`
        if isinstance(v, str):
            if (table, colonne) in DATES_SQL and DATE_ISO.fullmatch(v):
                return "<date>"
            return self.pre(v, dates=False)
        return v

    def ajouter(self, cle: str, contexte: str, texte: str, dossier: str | None = None) -> None:
        self.elements.append((contexte, texte))
        self.etat_brut.setdefault(cle, []).append((dossier, texte))

    def _lire(self) -> None:
        f = sans_lien(self.phase / "issue.txt", fichier=True)
        if f.exists():
            # Mode (contrôlé à part, P1.1) et racine (en-tête) hors de l'état comparé.
            lignes = [l for l in f.read_text(encoding="utf-8").splitlines() if not l.startswith(("mode ", "racine "))]
            self.ajouter("issue.txt", "issue.txt", self.pre("\n".join(lignes)))
        f = sans_lien(self.phase / "empreintes.txt", fichier=True)
        if f.exists():
            self.ajouter("empreintes.txt", "empreintes.txt", self.pre(f.read_text(encoding="utf-8")))
        for rel, sorte, p in [(r, s, p) for r, s, p in self.entrees] + self.temporaires:
            chemin = self.pre(rel)
            dossier = str(Path(rel).parent)
            self.elements.append(("chemin", f"{sorte}:{chemin}"))
            if sorte == "dossier":
                self.ajouter(f"{chemin}/", "dossier", "dossier")
            elif sorte == "lien":
                self.ajouter(chemin, "lien", "lien:" + os.readlink(p))
            else:
                donnees = p.read_bytes()
                if donnees[:16] == b"SQLite format 3\x00":
                    for table, ligne in self._sqlite(p):
                        self.ajouter(f"{chemin}:{table}", f"sql:{UUID.sub('<uuid>', chemin)}:{table}", ligne, dossier)
                elif p.suffix == ".pdf":
                    self.ajouter(chemin, "pdf", "pdf:" + court(PDF_META.sub(b"", donnees)), dossier)
                else:
                    journal = rel == "page-shift.json"
                    self.ajouter(chemin, "fichier:" + UUID.sub("<uuid>", chemin),
                                 self.contenu(donnees, dossier, journal), dossier)

    def _sqlite(self, chemin: Path):
        """Lignes **et** schéma (`sqlite_master`), P1.5 ; annexes régulières copiées avec la base, jamais suivies."""
        with tempfile.TemporaryDirectory() as tmp:
            copie = Path(tmp) / chemin.name
            for suffixe in ("", "-wal", "-shm"):
                source = Path(str(chemin) + suffixe)
                if os.path.lexists(source) and stat.S_ISREG(os.lstat(source).st_mode):
                    shutil.copyfile(source, Path(str(copie) + suffixe))
            con = sqlite3.connect(copie)
            try:
                sortie = [("schema(type,name,tbl_name,sql)", repr(r)) for r in con.execute(
                    "SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY type, name")]
                tables = [r[0] for r in con.execute(
                    "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")]
                for t in tables:
                    cur = con.execute(f'SELECT * FROM "{t}"')
                    noms = [d[0] for d in cur.description]
                    cle = f"{t}({','.join(noms)})"
                    for r in cur:
                        if t == "pageEditRow":
                            r = self.copie_datee(dict(zip(noms, r)), noms)
                        # Passage 18 : une copie opaque (`Opaque`) n'est jamais refiltrée (dates, empreintes, racine).
                        sortie.append((cle, repr(tuple(v.texte if isinstance(v, Opaque) else self.valeur(t, n, v)
                                                       for n, v in zip(noms, r)))))
                return sortie
            finally:
                con.close()

    def _etiqueter_uuid(self) -> dict[str, str]:
        emplois: dict[str, list[str]] = {}
        for contexte, texte in self.elements:
            # Jeton de masquage aléatoire : jamais dans une empreinte ; le reste d'une valeur ancrée y entre tel quel.
            texte = self.rendre_bruts(texte)
            for u in set(UUID.findall(texte)):
                masque = UUID.sub(lambda m: "<moi>" if m.group(0) == u else "<uuid>", self.identite(texte))
                emplois.setdefault(u, []).append(contexte + "|" + masque)
        return {u: "u-" + court("\n".join(sorted(e)).encode()) for u, e in emplois.items()}

    def rendre_bruts(self, s: str) -> str:
        return re.sub(re.escape(self.jeton_brut) + r":(\d+)\ue001", lambda m: self.bruts[int(m.group(1))], s)

    def final(self, s: str, dossier: str | None = None) -> str:
        s = JETON.sub(lambda m: self.lien(m.group(1), dossier), s)
        # Passage 14 : texte brut rendu **avant** les étiquettes d'UUID, appliquées alors pareil des deux côtés.
        s = self.rendre_bruts(s)
        s = UUID.sub(lambda m: self.uuid.get(m.group(0), "<uuid>"), s)
        return LITTERAL.sub(lambda m: "lit:" + self.litteraux[int(m.group(1))], s)

    def etat(self) -> dict:
        etat: dict = {}
        for cle, textes in self.etat_brut.items():
            etat.setdefault(self.final(cle), []).extend(self.final(t, d) for d, t in textes)
        return {k: sorted(v) for k, v in etat.items()}


def journal(dossier: Path, phase: str) -> bytes | None:
    f = dossier / phase / "racine" / "page-shift.json"
    sans_lien(f, fichier=True)  # feuille testée sans la suivre
    return f.read_bytes() if f.exists() and stat.S_ISREG(os.lstat(f).st_mode) else None


def scenario(dossier: Path) -> tuple[list[dict], list[str]]:
    """États normalisés des quatre phases ; défauts (empreinte sans porteur, entrée de type inconnu)."""
    sha = registre([dossier / p for p in PHASES])
    etats, defauts, precedent = [], [], None
    for phase in PHASES:
        inst = Instantane(dossier / phase, sha)
        etat = inst.etat()
        defauts += [f"{phase} : empreinte sans porteur {h[:12]}" for h in sorted(inst.sans_porteur)]
        defauts += [f"{phase} : {d}" for d in inst.defauts]
        octets = journal(dossier, phase)
        if precedent is not None and octets is not None:
            etat["journal_octets_identiques_a_la_phase_precedente"] = [str(int(octets == precedent))]
        precedent = octets
        etats.append(etat)
    return etats, defauts


# ---------------------------------------------------------------------------------------------------------------------
# Lecture des dumps

def dossier_reel(p: Path) -> bool:
    """Dossier sans suivi de lien (un lien vers un dossier n'en est jamais un)."""
    return not p.is_symlink() and p.is_dir()


RACINE_SERIE: Path | None = None  # posée par `main` (sortie de la série) ; garde de lecture jusqu'à elle


def sans_lien(f: Path, fichier: bool = False) -> Path:
    """r8.1 (passages 7 et 8, constats 6 et 3) : refus **avant lecture**, de la racine de la série vers la feuille,
    de tout composant lié (jamais suivi) ; `fichier` : la pièce, si elle existe, doit être un fichier ordinaire."""
    chaine = [f, *f.parents]
    if RACINE_SERIE is not None and RACINE_SERIE in chaine:
        chaine = chaine[:chaine.index(RACINE_SERIE) + 1]
    else:
        chaine = chaine[:4]
    for p in reversed(chaine):
        if p.is_symlink():
            raise Panne(f"lien refusé avant lecture : {p}")
    if fichier and f.exists() and not stat.S_ISREG(os.lstat(f).st_mode):
        raise Panne(f"pièce non ordinaire : {f}")
    return f


def issue(dossier: Path, phase: str) -> list[str]:
    """r8.1 point 6 : un fichier de dump absent est une panne, jamais un flux vide."""
    f = sans_lien(dossier / phase / "issue.txt", fichier=True)
    if not f.exists():
        raise Panne(f"dump absent : {f}")
    return f.read_text(encoding="utf-8").splitlines()


OUVERT_BRUT = re.compile(r"^ouvert ([0-9a-f]{64})$")


def issue_relevee(dossier: Path, phase: str) -> list[str]:
    """Issue telle que relevée (sans `racine`). Comparaison intégrale (09/12) : `ouvert <sha256>` est l'empreinte des
    octets d'un PDF de harnais dont `PDF_META` varie d'une exécution à l'autre ; elle est remplacée par l'identité de
    son porteur. Passages 16-17 : seul un **fichier PDF réel** (par son contenu, voir plus bas) du scénario dont les octets ont exactement ce SHA compte
    (jamais un nom déclaré ni un autre fichier) ; identité = octets hors `PDF_META`. Sans tel porteur : brute (écart)."""
    lignes = [x for x in issue(dossier, phase) if not x.startswith("racine ")]
    if not any(OUVERT_BRUT.match(x) for x in lignes):
        return lignes
    pdf: dict[str, str] = {}
    for ph in PHASES:
        for sous in ("racine", "temporaires"):
            for _, sorte, fic in entrees(dossier / ph / sous)[0]:
                if sorte == "fichier":
                    brut = fic.read_bytes()
                    # Passage 17 : porteur PDF par son contenu (en-tête et fin de fichier PDF), pas par son nom.
                    if not PDF_STRUCTURE.fullmatch(brut):
                        continue
                    pdf.setdefault(hashlib.sha256(brut).hexdigest(), "pdf-" + court(PDF_META.sub(b"", brut)))
    return [f"ouvert {pdf[m.group(1)]}" if (m := OUVERT_BRUT.match(x)) and m.group(1) in pdf else x for x in lignes]


def champ(lignes: list[str], nom: str) -> str | None:
    return next((l[len(nom) + 1:] for l in lignes if l.startswith(nom + " ")), None)


def flux_e3(dossier: Path, phase: str) -> list[str]:
    f = sans_lien(dossier / phase / "e3.txt", fichier=True)
    if not f.exists():
        raise Panne(f"dump absent : {f}")
    return [l for l in f.read_text(encoding="utf-8").splitlines() if l.strip()]


# r8.1 point 1 (P1.6) : chaque ligne commence par l'appel désigné en cours à son admission (`A`, `B`, ou `-`), champ
# compris dans la projection (comparé tel quel) ; groupes inchangés.
E3_APPEL = re.compile(r"^appel=(A|B|-) ")
E3_LIGNE = re.compile(r"^appel=(?:A|B|-) ligne zone=(\S+) niveau=(\S+) (.*)$")
E3_REPLI = re.compile(r"^appel=(?:A|B|-) repli zone=(\S+) niveau=(\S+) etape=(\S+) issue=(\S+) cause=(\S+) ref=(\S+)$")


def projeter_r7(l: str) -> str:
    """Ligne E3 r8 → forme des archives r7 (annexe : `ligne <message>`, `repli <étape> <issue> cause=<cause>`)."""
    if m := E3_LIGNE.match(l):
        return "ligne " + m.group(3)
    if m := E3_REPLI.match(l):
        return f"repli {m.group(3)} {m.group(4)} cause={m.group(5)}"
    raise Panne(f"ligne E3 hors format : {l}")


def montages_lus(lignes: list[str]) -> Counter:
    c = Counter()
    for l in lignes:
        if m := re.fullmatch(r"montage (\S+?):(.+) (\d+)", l):
            c[f"{m.group(1)}:{m.group(2)}"] += int(m.group(3))
        elif l.startswith("montage "):
            raise Panne(f"ligne de montage hors format : {l}")
    return c


def profil_journal(dossier: Path) -> str:
    b = journal(dossier, "0-avant")
    if b is None:
        return "aucun"
    try:
        j = json.loads(b)
    except ValueError:
        return "illisible (octets `" + b[:8].decode("utf-8", "replace") + "`)"
    if not isinstance(j, dict):
        return "illisible"
    return "v=%s kind=%s stage=%s" % (j.get("version", "∅"), j.get("kind", "∅"), j.get("stage", "∅"))


def nouvelles(precedent: list[str], courant: list[str]) -> list[str] | None:
    """Lignes nouvelles d'une phase ; `None` si le flux précédent n'est pas un préfixe (P1.6)."""
    return courant[len(precedent):] if courant[:len(precedent)] == precedent else None


# ---------------------------------------------------------------------------------------------------------------------
# Contrôles communs aux deux côtés (P1.1, P1.2, P1.7, P1.9, P1.10)

def ecarts_profil(l: Ligne, dossier: Path, cote: str) -> list[str]:
    out = []
    mode_attendu = l.mode_base if cote == "base" else l.mode_tete
    for i, phase in enumerate(PHASES):
        lignes = issue(dossier, phase)
        if not lignes:
            out.append(f"{phase} : issue.txt absent")
            continue
        recu = champ(lignes, "bras_atteint") or "-"
        attendu = l.atteinte[i]
        crochets = {m.group(1): int(m.group(2)) for x in lignes if (m := re.fullmatch(r"bras_crochet (\S+) (\d+)", x))}
        site = l.paire.split("@", 1)[1] if "@" in l.paire else None
        if isinstance(attendu, dict):  # compteurs par crochet, jamais additionnés
            if recu != "-" or crochets != attendu:
                out.append(f"{phase} : bras_atteint {recu}, crochets {crochets}, attendus {attendu}")
        elif recu != attendu:
            out.append(f"{phase} : bras_atteint {recu}, attendu {attendu}")
        elif crochets != ({site: int(recu)} if site and recu not in ("-", "0") else {}):
            # Preuve du bras : atteinte attribuée au crochet nommé par la clé, jamais à un autre.
            out.append(f"{phase} : crochets {crochets} pour bras_atteint {recu} (bras {site})")
        if dict(vu := montages_lus(lignes)) != dict(l.montages[str(i)]):
            out.append(f"{phase} : montages {dict(vu)}, attendus {dict(l.montages[str(i)])}")
        modes = [x.split(" ")[1:] for x in lignes if x.startswith("mode ")]
        if phase == "1-action" and l.drive:
            roles = ["A", "B"] if l.roles == "A,B" else ["-"]
            if sorted({r for r, _ in modes}) != sorted(roles) or any(m != mode_attendu for _, m in modes) \
                    or (l.roles == "A,B" and len(modes) != 2):
                out.append(f"{phase} : modes {modes}, attendu {mode_attendu} pour {roles}")
        elif modes:
            out.append(f"{phase} : mode inattendu {modes}")
        nb = Counter(x.split(" ")[1] for x in lignes if x.startswith("resultat "))
        if any(n != 1 for n in nb.values()) or (l.roles == "A,B" and phase == "1-action" and set(nb) != {"A", "B"}) \
                or (nb and (l.roles != "A,B" or phase != "1-action")):
            out.append(f"{phase} : résultats par appel {dict(nb)}")
        # r8.1 point 2 : résidu nouveau admis seulement pour le bras `pdf_temporaire.retrait` **atteint** à l'action
        # (il persiste ensuite aux reprises) ; tout autre résidu est un écart, même symétrique.
        out += [f"{phase} : {x}" for x in ecarts_residu(l, dossier, phase)]
        # Entrée préexistante modifiée ou disparue : série invalide, sans exception (interférence non imputée).
        for nom in ("temporaires_preexistants_modifies", "temporaires_preexistants_disparus"):
            if champ(lignes, nom) != "0":
                out.append(f"{phase} : {nom} {champ(lignes, nom)}")
    # r8.1 (passage 8, constat 5 b) : conservation exigée **par série** (pas seulement l'accord entre séries) pour le
    # journal refusé répété : mêmes octets du marqueur aux quatre phases.
    if l.paire in CONSERVATION:
        octets = [journal(dossier, ph) for ph in PHASES]
        if None in octets or len(set(octets)) != 1:
            out.append("journal conservé : octets du marqueur absents ou changés entre phases")
    if (p := profil_journal(dossier)) != l.journal0:
        out.append(f"0-avant : journal {p}, attendu {l.journal0}")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Temps 1 : relevé de base contre l'annexe (P1.11)

def guillemets(s: str, i: int) -> tuple[str, int]:
    """Texte entre « » (imbrication comprise) commençant à `s[i] == '«'` ; (contenu, index après)."""
    profondeur = 0
    for j in range(i, len(s)):
        if s[j] == "«":
            profondeur += 1
        elif s[j] == "»":
            profondeur -= 1
            if profondeur == 0:
                return s[i + 1:j].strip(), j + 1
    raise Panne(f"guillemets non fermés : {s[i:i + 60]}")


def apres(s: str, i: int) -> str:
    return s[i:].lstrip()


def lire_resultat(cellule: str) -> tuple[dict[int, dict], dict[str, str]]:
    """Cellule « Résultat local exigé » → ({phase: {erreur, texte, cause, message, e3, t2}}, {rôle: résultat})."""
    phases: dict[int, dict] = {i: {"erreur": "aucune", "texte": "", "cause": "aucune", "message": "aucun", "e3": [],
                                   "t2": None} for i in (1, 2, 3)}
    roles: dict[str, str] = {}
    if cellule.strip() == "aucune erreur, aucun message, aucune ligne E3":
        return phases, roles
    for seg in cellule.split("<br>"):
        seg = seg.strip()
        if seg.startswith("par appel, phase `1` :"):
            for role in ("A", "B"):
                i = seg.index(f"`resultat {role}` = ") + len(f"`resultat {role}` = ")
                fin = seg.find(" ; `resultat B`", i) if role == "A" else seg.find(" (global", i)
                roles[role] = lire_appel(seg[i:fin])
            continue
        m = re.match(r"`(\d)` : ", seg)
        if not m:
            if seg.startswith("`1` : erreur `aucune` cause `aucune` ; repli du centre"):
                continue
            raise Panne(f"segment de résultat illisible : {seg[:80]}")
        p = phases[int(m.group(1))]
        if (e := re.search(r"erreur `([^`]+)`", seg)) is None:
            if "T2" not in seg:
                raise Panne(f"erreur absente hors T2 : {seg[:80]}")
            p["erreur"] = p["cause"] = None
        else:
            p["erreur"] = e.group(1)
            if apres(seg, e.end()).startswith("«"):
                p["texte"] = guillemets(seg, seg.index("«", e.end()))[0]
            p["cause"] = re.search(r"cause `([^`]+)`", seg).group(1)
        if (k := seg.find("message «")) >= 0:
            p["message"] = guillemets(seg, k + len("message "))[0]
        if (k := seg.find("E3 base + ")) >= 0:
            reste = seg[k + len("E3 base + "):]
            if reste.startswith("rien"):
                p["e3"] = []
            elif reste.startswith("exactement un repli"):
                etape = re.search(r"étape `([^`]+)`", reste).group(1)
                p["e3"], p["t2"] = None, ("brouillons", etape)
            else:
                i, lignes = 0, []
                while True:
                    texte, i = guillemets(reste, reste.index("«", i))
                    lignes.append(texte)
                    suite = reste[i:]
                    if (m2 := re.match(r"\s*\(r7 : `[^`]*`\)", suite)):
                        i += m2.end()
                        suite = reste[i:]
                    if suite.startswith(" / «"):
                        i += 3
                        continue
                    break
                p["e3"] = lignes
    return phases, roles


def lire_appel(texte: str) -> str:
    texte = texte.strip()
    if texte.startswith("retour normal, valeur `Int(1)`"):
        return "retour Int(1)"
    m = re.match(r"erreur `([^`]+)` ", texte)
    if not m:
        raise Panne(f"résultat par appel illisible : {texte[:80]}")
    contenu, i = guillemets(texte, texte.index("«"))
    cause = re.search(r"cause brute `([^`]+)`", texte[i:]).group(1)
    return f"erreur {m.group(1)} texte={contenu} cause={cause}"


def erreur_recue(lignes: list[str]) -> tuple[str, str]:
    """(type, texte) de la ligne `erreur` du harnais, comme l'annexe les rend."""
    ligne = champ(lignes, "erreur") or "aucune"
    err = ligne.split(" ", 1)[0]
    d = re.search(r"NSLocalizedDescription=(.*?)\}?$", ligne)
    texte = d.group(1) if d else (ligne.split(" ", 1)[1] if " " in ligne else "")
    return err, texte


def ecarts_temps1(l: Ligne, dossier: Path) -> list[str]:
    """Relevé de la base contre ce que le temps 1 fixe (annexe) ; T2 contre les contraintes de la ligne B."""
    out = []
    attendus, roles = lire_resultat(l.resultat)
    precedent = flux_e3(dossier, "0-avant")
    attendu_brouillons = next((champ(issue(dossier, p), "attendu_cause_brouillons") for p in PHASES
                               if champ(issue(dossier, p), "attendu_cause_brouillons")), None)
    for i in (1, 2, 3):
        phase, a = PHASES[i], attendus[i]
        lignes = issue(dossier, phase)
        courant = flux_e3(dossier, phase)
        neuves = nouvelles(precedent, courant)
        precedent = courant
        if neuves is None:
            out.append(f"{phase} : flux E3 qui n'étend pas la phase précédente")
            continue
        err, texte = erreur_recue(lignes)
        if a["erreur"] is not None:
            if err != a["erreur"] or (a["texte"] and texte != a["texte"]):
                out.append(f"{phase} : erreur {err} « {texte} », attendue {a['erreur']} « {a['texte']} »")
            if (champ(lignes, "cause") or "aucune") != a["cause"]:
                out.append(f"{phase} : cause {champ(lignes, 'cause')}, attendue {a['cause']}")
        if (champ(lignes, "message") or "aucun") != a["message"]:
            out.append(f"{phase} : message {champ(lignes, 'message')}, attendu {a['message']}")
        if a["t2"] is not None and a["t2"][0] == "brouillons":
            reperes = [E3_REPLI.match(x) for x in neuves]
            if len(neuves) != 1 or not reperes[0] or reperes[0].groups()[:3] != ("pages", "erreur", a["t2"][1]) \
                    or reperes[0].group(5) != attendu_brouillons or attendu_brouillons is None:
                out.append(f"{phase} : brouillons T2 {neuves}, cause calculée {attendu_brouillons}")
        elif Counter(map(projeter_r7, neuves)) != Counter(a["e3"]):
            out.append(f"{phase} : E3 nouvelles {[projeter_r7(x) for x in neuves]}, attendues {a['e3']}")
    recus = {x.split(" ")[1]: x.split(" ", 2)[2] for x in issue(dossier, "1-action") if x.startswith("resultat ")}
    if roles and recus != roles:
        out.append(f"1-action : résultats par appel {recus}, attendus {roles}")
    out += contraintes_b(l, dossier)
    return out


def contraintes_b(l: Ligne, dossier: Path) -> list[str]:
    """Champs T2 des lignes B que le texte de l'annexe fixe hors des colonnes communes."""
    out = []
    if l.paire == "drive-journal-after-retrait-refuse":
        if journal(dossier, "1-action") is None:
            out.append("1-action : marqueur absent, attendu présent")
        neuves = nouvelles(flux_e3(dossier, "1-action"), flux_e3(dossier, "2-reprise")) or []
        if not any((m := E3_REPLI.match(x)) and m.group(3) == "corrections_resultat_illisible"
                   and m.group(1, 2) == ("pages", "erreur") and m.group(6) == "document-harnais" for x in neuves):
            # « Document source » = `sourceDocumentId` de `asideCorrections` (base:806-816), l'ancien document.
            out.append(f"2-reprise : repli corrections_resultat_illisible zone pages, référence ancien document "
                       f"attendue : {neuves}")
        if journal(dossier, "2-reprise") is not None:
            out.append("2-reprise : marqueur encore présent")
    if l.paire == "drive-retrait-deja-absent" and journal(dossier, "1-action") is not None:
        out.append("1-action : marqueur présent, attendu absent")
    if l.paire == "reprise-repetee-refus" and not (journal(dossier, "3-reprise") == journal(dossier, "0-avant") is not None):
        out.append("3-reprise : octets du marqueur différents de 0-avant")
    if l.paire == "reprise-sans-journal-synchro-levee" and champ(issue(dossier, "1-action"), "ouvert") != "aucun":
        out.append("1-action : identifiant ouvert non nul après block")
    return out


def ecarts_tenue(sortie: Path) -> list[str]:
    """P1.11 a/b : témoin du centre, témoin d'ordre des deux flux, zone/niveau/référence contre les identités."""
    out = []
    t = sortie / TEMOIN_CENTRE
    attendu = champ(issue(t, "1-action"), "attendu_centre")
    flux = flux_e3(t, "1-action")
    m = re.fullmatch(r"cause=(\S+) ref=(\S+)", attendu or "")
    voulu = m and f"appel=- repli zone=import niveau=erreur etape=import_titres_lecture_base issue=repli " \
                  f"cause={m.group(1)} ref={m.group(2)}"
    if not m or flux != [voulu]:
        out.append(f"{TEMOIN_CENTRE} : flux {flux}, attendu exactement [{voulu}]")
    o = sortie / TEMOIN_ORDRE
    neuves = nouvelles(flux_e3(o, "1-action"), flux_e3(o, "2-reprise")) or []
    sortes = [("repli" if (r := E3_REPLI.match(x)) and r.group(3) == "reprise_journal_non_retire" else
               "suspendu" if SUSPENDU in x else "block" if BLOC in x else "autre") for x in neuves]
    if sortes != ["repli", "suspendu", "block"]:
        out.append(f"{TEMOIN_ORDRE} : ordre E3 {sortes}, attendu repli → suspendu → block")
    for d in sorted(p for p in sortie.iterdir() if dossier_reel(p)):
        for x in flux_e3(d, "3-reprise"):
            if (r := E3_REPLI.match(x)):
                zone_ok = r.group(1) == ("import" if d.name == TEMOIN_CENTRE else "pages")
                if not zone_ok or r.group(2) != "erreur" or r.group(6) == "inconnue":
                    out.append(f"{d.name} : repli zone/niveau/référence hors identités : {x}")
            elif (r := E3_LIGNE.match(x)):
                if r.group(1, 2) != ("pages", "erreur"):
                    out.append(f"{d.name} : ligne héritée zone/niveau : {x}")
            else:
                out.append(f"{d.name} : ligne E3 hors format : {x}")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Table des retraits (P1.6, P1.11 c)

def retraits(cle_tete: str, phase: int, neuves: list[str], marqueur_avant: bool) -> list[int]:
    """Indices, dans les lignes nouvelles **de la base** pour la phase, des occurrences que la tête doit retirer :
    (i) `block` et « Remplacement suspendu » dans une racine L10 (action Pages ; action Drive en mode contexte ;
    `reconcile` entré avec journal) ; (ii) replis brouillons d'un retrait ou d'une restauration."""
    paire = cle_tete.removeprefix("contexte-")
    pages = phase == 1 and paire.startswith(("ajout-", "retrait-", "restauration-"))
    drive_contexte = phase == 1 and cle_tete.startswith("contexte-")
    reconcile = (phase in (2, 3) or (phase == 1 and paire in RECONCILE_ACTION)) and marqueur_avant
    racine = pages or drive_contexte or reconcile
    sortie = []
    for i, x in enumerate(neuves):
        l, r = E3_LIGNE.match(x), E3_REPLI.match(x)
        if l and racine and (l.group(3).startswith(BLOC) or l.group(3).startswith(SUSPENDU)):
            sortie.append(i)
        elif r and r.group(3) in BROUILLONS and phase == 1 and paire.startswith(("retrait-", "restauration-")):
            sortie.append(i)
    return sortie


def appel_de(x: str) -> str:
    m = E3_APPEL.match(x)
    if not m:
        raise Panne(f"ligne E3 sans appel : {x}")
    return m.group(1)


def sous_flux(lignes: list[str], indices: list[int]) -> list[tuple[str, int]]:
    """r8.1 point 1 : indice global parmi les nouvelles lignes → (appel, position dans le sous-flux de cet appel)."""
    rang: Counter = Counter()
    pos = {}
    for i, x in enumerate(lignes):
        a = appel_de(x)
        pos[i] = (a, rang[a])
        rang[a] += 1
    return [pos[i] for i in indices]


def ecarts_retraits_anonymes(l: "Ligne", d: Path) -> list[str]:
    """r8.1 point 1 : pour une clé à rôles, une occurrence à retirer sous `appel=-` est un écart (jamais imputée)."""
    if "A" not in l.roles:
        return []
    out, precedent = [], flux_e3(d, "0-avant")
    for i, phase in enumerate(PHASES[1:], 1):
        courant = flux_e3(d, phase)
        neuves = nouvelles(precedent, courant) or []
        for k in retraits(l.cle, i, neuves, journal(d, PHASES[i - 1]) is not None):
            if appel_de(neuves[k]) == "-":
                out.append(f"{l.cle} {phase} : occurrence à retirer sans appel : {neuves[k]}")
        precedent = courant
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Relevé de base (temps 2)

def ecrire_reference(sortie_base: Path, inventaire: list[Ligne], entete: list[str]) -> str:
    lignes = list(entete)
    for l in sorted(inventaire, key=lambda x: x.cle):
        d = sortie_base / l.paire
        if l.cle == l.paire:
            lignes.append(f"cle {l.cle}")
            for phase in PHASES:
                lignes.append(f"phase {phase}")
                lignes += ["issue " + x for x in issue_relevee(d, phase)]
                lignes += ["e3 " + x for x in flux_e3(d, phase)]
        precedent = flux_e3(d, "0-avant")
        for i, phase in enumerate(PHASES[1:], 1):
            courant = flux_e3(d, phase)
            neuves = nouvelles(precedent, courant) or []
            ks = retraits(l.cle, i, neuves, journal(d, PHASES[i - 1]) is not None)
            for k, (appel, rang) in zip(ks, sous_flux(neuves, ks)):
                lignes.append(f"retrait {l.cle} {phase} {appel} {rang} {neuves[k]}")
            precedent = courant
    texte = "\n".join(lignes) + "\n"
    ecrire_l10(REFERENCE, texte)
    return texte


def lire_reference(texte: str) -> tuple[dict, dict[tuple[str, str], list[tuple[str, int]]]]:
    ref: dict[str, dict[str, dict[str, list[str]]]] = {}
    table: dict[tuple[str, str], list[tuple[str, int]]] = {}
    cle = phase = None
    for l in texte.splitlines():
        if l.startswith("cle "):
            cle = l[4:]
            ref[cle] = {}
        elif l.startswith("phase "):
            phase = l[6:]
            ref[cle][phase] = {"issue": [], "e3": []}
        elif l.startswith("issue "):
            ref[cle][phase]["issue"].append(l[6:])
        elif l.startswith("e3 "):
            ref[cle][phase]["e3"].append(l[3:])
        elif l.startswith("retrait "):
            _, c, p, appel, k, _ = l.split(" ", 5)
            table.setdefault((c, p), []).append((appel, int(k)))
    return ref, table


def porte_reference(cles: list[str] | None, ecarts: list[str], acceptation: str | None) -> str | None:
    """r8.1 point 6 : le relevé versionné ne s'écrit que pour une série de base complète, sans écart, avant toute
    acceptation. Rend la raison du refus, ou `None` si l'écriture est permise."""
    if cles is not None:
        return "sous-ensemble : relevé jamais écrit"
    if ecarts:
        return f"{len(ecarts)} écart(s) : relevé jamais écrit"
    if acceptation != "aucune":
        return f"acceptation déjà posée « {acceptation} » : relevé figé"
    return None


def git1(depot: Path, *args: str) -> str:
    return subprocess.run(["git", "-C", str(depot), *args], capture_output=True, text=True, check=True).stdout.strip()


def arbre_attendu(depot: Path, base_sha: str) -> str:
    """Arbres Git de la production à la base fixe, au même format que `arbre_production` (r8.1 point 6)."""
    return ",".join(subprocess.run(["git", "-C", str(depot), "rev-parse", f"{base_sha}^{{commit}}:{p}"],
                                   capture_output=True, text=True, check=True).stdout.strip() for p in PRODUCTION)


def empreinte_retraits(texte: str) -> str:
    return hashlib.sha256("\n".join(l for l in texte.splitlines() if l.startswith("retrait ")).encode()).hexdigest()


# ---------------------------------------------------------------------------------------------------------------------
# Production des séries (P1.8)

def empreinte_harnais(depot: Path, noms: tuple[str, ...]) -> str:
    h = hashlib.sha256()
    for n in noms:
        h.update(n.encode() + b"\0" + (depot / ESSAIS / n).read_bytes() + b"\0")
    return h.hexdigest()


def arbre_production(depot: Path) -> str:
    """Arbres Git de la production ; jamais une tête sale."""
    sale = subprocess.run(["git", "-C", str(depot), "status", "--porcelain", "--", *PRODUCTION],
                          capture_output=True, text=True, check=True).stdout.strip()
    if sale:
        raise Panne(f"production modifiée non validée dans {depot} : {sale.splitlines()[0]}")
    return ",".join(subprocess.run(["git", "-C", str(depot), "rev-parse", f"HEAD:{p}"], capture_output=True, text=True,
                                   check=True).stdout.strip() for p in PRODUCTION)


def jouer(copie: Path, sortie: Path, harnais: str, cles: list[str] | None) -> None:
    # r8.1 (passage 9, constat 1) : côté de série **neuf** et journal non lié, vérifiés avant toute écriture.
    journal_log = sortie.parent / f"{sortie.name}.log"
    if sortie.is_symlink() or journal_log.is_symlink() or sortie.exists() or journal_log.exists():
        raise Panne(f"sortie de génération non neuve : {sortie}")
    sortie.mkdir(parents=True)
    env = {**os.environ, "KYOKASHO_EFFETS_DIR": str(sortie), "KYOKASHO_EFFETS_HARNAIS": harnais}
    env.pop("KYOKASHO_EFFETS_CLES", None)
    if cles is not None:
        env["KYOKASHO_EFFETS_CLES"] = ",".join(cles)
    cmd = ["swift", "test", "--package-path", str(copie / "Packages/KyokashoKit"), "--filter", FILTRE]
    r = subprocess.run(cmd, env=env, capture_output=True, text=True)
    (sortie.parent / f"{sortie.name}.log").write_text(r.stdout + r.stderr, encoding="utf-8")
    if r.returncode != 0 or "testEffetsComparesALaBase]' passed" not in r.stdout + r.stderr:
        raise Panne(f"essais de {copie} (journal {sortie.name}.log)")


def produire(sortie: Path, base_sha: str, tete: bool, cles: list[str] | None) -> None:
    copie = sortie / "copie-base"
    subprocess.run(["git", "-C", str(DEPOT), "worktree", "add", "--detach", str(copie), base_sha], check=True,
                   capture_output=True)
    try:
        for n in HARNAIS_BASE:
            shutil.copy2(DEPOT / ESSAIS / n, copie / ESSAIS / n)
        diff = subprocess.run(["git", "-C", str(copie), "diff", "--stat", base_sha, "--", *PRODUCTION],
                              capture_output=True, text=True, check=True).stdout.strip()
        if diff:
            raise Panne(f"copie de base : production modifiée ({diff})")
        arbre = arbre_production(copie)
        if arbre != arbre_attendu(DEPOT, base_sha):
            raise Panne(f"copie de base : arbre {arbre} ≠ arbre de {base_sha}")
        commit, entier = git1(copie, "rev-parse", "HEAD"), git1(copie, "rev-parse", "HEAD^{tree}")
        if commit != git1(DEPOT, "rev-parse", f"{base_sha}^{{commit}}") or entier != git1(DEPOT, "rev-parse", f"{base_sha}^{{tree}}"):
            raise Panne(f"copie de base : commit {commit} ou arbre {entier} ≠ {base_sha}")
        prov = [f"base {base_sha}", f"commit_base {commit}", f"arbre_base {entier}", f"arbre_production_base {arbre}",
                f"harnais_base {empreinte_harnais(copie, HARNAIS_BASE)}"]
        jouer(copie, sortie / "base", empreinte_harnais(copie, HARNAIS_BASE), cles)
        if tete:
            prov += [f"arbre_tete {arbre_production(DEPOT)}", f"harnais_tete {empreinte_harnais(DEPOT, HARNAIS_TETE)}"]
            jouer(DEPOT, sortie / "tete", empreinte_harnais(DEPOT, HARNAIS_TETE), cles)
        prov.append(f"sous_ensemble {','.join(cles) if cles else '-'}")
        (sortie / "provenance.txt").write_text("\n".join(prov) + "\n", encoding="utf-8")
    finally:
        subprocess.run(["trash", str(copie)], capture_output=True)
        subprocess.run(["git", "-C", str(DEPOT), "worktree", "prune"], capture_output=True)


def ecarts_provenance(sortie: Path, base_sha: str, tete: bool, cles: list[str] | None) -> list[str]:
    """`--comparer-seulement` : une série dont l'en-tête ne correspond pas au harnais et à l'arbre actuels est refusée."""
    out = []
    f = sans_lien(sortie / "provenance.txt", fichier=True)
    prov = dict(l.split(" ", 1) for l in f.read_text(encoding="utf-8").splitlines()) if f.exists() else {}
    if prov.get("base") != base_sha:
        out.append(f"provenance : base {prov.get('base')}, attendue {base_sha}")
    if prov.get("commit_base") != git1(DEPOT, "rev-parse", f"{base_sha}^{{commit}}"):
        out.append(f"provenance : commit de base {prov.get('commit_base')} ≠ {base_sha}")
    if prov.get("arbre_base") != git1(DEPOT, "rev-parse", f"{base_sha}^{{tree}}"):
        out.append(f"provenance : arbre de base {prov.get('arbre_base')} ≠ arbre de {base_sha}")
    if prov.get("arbre_production_base") != arbre_attendu(DEPOT, base_sha):
        out.append(f"provenance : arbre de production de base {prov.get('arbre_production_base')} ≠ {base_sha}")
    if prov.get("harnais_base") != empreinte_harnais(DEPOT, HARNAIS_BASE):
        out.append("provenance : harnais de base joué ≠ harnais actuel")
    if tete:
        if prov.get("harnais_tete") != empreinte_harnais(DEPOT, HARNAIS_TETE):
            out.append("provenance : harnais de tête joué ≠ harnais actuel")
        if prov.get("arbre_tete") != arbre_production(DEPOT):
            out.append("provenance : arbre de tête joué ≠ arbre actuel")
    if prov.get("sous_ensemble") != (",".join(cles) if cles else "-"):
        out.append("provenance : sous-ensemble différent")
    for cote, mode in (("base", "sans"),) + ((("tete", "sans"), ("tete", "contexte")) if tete else ()):
        s = sans_lien(sortie / cote / f"serie-{mode}.txt", fichier=True)
        en_tete = dict(l.split(" ", 1) for l in s.read_text(encoding="utf-8").splitlines()) if s.exists() else {}
        if en_tete.get("harnais") != prov.get(f"harnais_{cote}") or en_tete.get("serie") != mode \
                or en_tete.get("sous_ensemble") != ("1" if cles else "0"):
            out.append(f"provenance : en-tête de série {cote}/{mode} {en_tete}")
    return out


# r8.1 point 2 : les quatre clés exactes de l'annexe dont le bras `pdf_temporaire.retrait` est atteint en `1-action`.
RESIDU_ADMIS = frozenset(f"{f}-panne{n}%40pdf_temporaire.retrait".replace("%40", "@")
                         for f in ("retrait", "restauration") for n in (259, 4))


def residu(dossier: Path, phase: str) -> list[tuple[str, str]]:
    """Entrées du dossier `temporaires` d'une phase : (chemin relatif, sorte ou empreinte), sans suivre de lien."""
    t = dossier / phase / "temporaires"
    if not t.exists():
        return []
    sortie, defauts = entrees(t)
    return [(r, sha_fichier(p) if s == "fichier" else s) for r, s, p in sortie] + [(d, "inconnu") for d in defauts]


def ecarts_residu(l: "Ligne", dossier: Path, phase: str) -> list[str]:
    """r8.1 point 2 : seul résidu admis, pour `*-pdf_temporaire.retrait` au crochet atteint en `1-action` : un dossier
    `PageEdit-*` ne contenant que `merged.pdf` (fichier ordinaire), apparu en `1-action` et inchangé aux reprises.
    Tout autre résidu est un écart, même symétrique."""
    vu = residu(dossier, phase)
    atteint = l.paire in RESIDU_ADMIS and champ(issue(dossier, "1-action"), "bras_atteint") == "1"
    if not atteint or phase == "0-avant":
        return ["dossier temporaire PageEdit-* laissé"] if vu else []
    # r8.1 (passage 7, constat 4) : sous ce bras, le résidu est **exigé** à chaque phase après l'action ; sa
    # disparition à une reprise est un écart, même symétrique.
    if not vu:
        return ["résidu merged.pdf attendu absent"]
    dossiers = [r for r, s in vu if "/" not in r]
    forme = len(dossiers) == 1 and re.fullmatch(r"PageEdit-" + UUID.pattern, dossiers[0]) \
        and sorted(r for r, _ in vu) == sorted([dossiers[0], dossiers[0] + "/merged.pdf"]) \
        and dict(vu).get(dossiers[0]) == "dossier" and len(dict(vu).get(dossiers[0] + "/merged.pdf", "")) == 64
    if not forme:
        return [f"résidu hors du seul merged.pdf admis : {sorted(r for r, _ in vu)}"]
    if phase != "1-action" and vu != residu(dossier, "1-action"):
        return ["résidu changé depuis 1-action"]
    return []


def ecarts_dump_complet(d: Path) -> list[str]:
    """r8.1 (passage 7, constat 5) : avant publication, chaque phase porte ses quatre pièces (`issue.txt`, `e3.txt`,
    `empreintes.txt` réguliers, `racine` dossier), sans lien ; défauts de collecte du scénario (`scenario`)."""
    out = []
    for ph in PHASES:
        for nom, sorte in (("issue.txt", "f"), ("e3.txt", "f"), ("empreintes.txt", "f"), ("racine", "d")):
            p = d / ph / nom
            ok = not p.is_symlink() and (p.is_file() if sorte == "f" else p.is_dir())
            if not ok:
                out.append(f"{ph} : pièce de dump absente ou liée {nom}")
    if not out:
        out += scenario(d)[1]
    return out


def ecarts_entete_releve(texte: str, sortie: Path) -> list[str]:
    """r8.1 point 6 : l'en-tête de provenance du relevé égale celui de la série comparée (champs de base)."""
    releve = dict(l[2:].split(" ", 1) for l in texte.splitlines() if l.startswith("# ") and " " in l[2:])
    f = sortie / "provenance.txt"
    serie = dict(l.split(" ", 1) for l in f.read_text(encoding="utf-8").splitlines()) if f.exists() else {}
    return [f"en-tête du relevé {k}={releve.get(k)} ≠ série {serie.get(k)}"
            for k in ("base", "commit_base", "arbre_base", "arbre_production_base", "harnais_base")
            if releve.get(k) != serie.get(k)]


def ecarts_enumeration(dossier: Path, attendues: set[str], modes: tuple[str, ...]) -> list[str]:
    """Inventaire = scénarios énumérés ; dossiers exactement ceux-là ; quatre phases exactes."""
    out, enumerees = [], []
    liens = ecarts_liens(dossier)  # r8.1 (passage 8, constat 3) : aucune lecture d'une branche déclarée liée
    if liens:
        raise Panne("liens dans la série : " + " ; ".join(liens[:5]))
    for m in modes:
        f = sans_lien(dossier / f"scenarios-{m}.txt", fichier=True)
        enumerees += f.read_text(encoding="utf-8").split() if f.exists() else []
    out += [f"{dossier.name} : énuméré deux fois {c}" for c, n in Counter(enumerees).items() if n > 1]
    out += [f"{dossier.name} : énuméré hors inventaire {c}" for c in sorted(set(enumerees) - attendues)]
    out += [f"{dossier.name} : inventaire non énuméré {c}" for c in sorted(attendues - set(enumerees))]
    dossiers = {p.name for p in dossier.iterdir() if stat.S_ISDIR(os.lstat(p).st_mode)}
    out += [f"{dossier.name} : dossier hors inventaire {c}" for c in sorted(dossiers - attendues)]
    out += [f"{dossier.name} : dossier absent {c}" for c in sorted(attendues - dossiers)]
    for c in sorted(dossiers & attendues):
        phases = {p.name for p in (dossier / c).iterdir()}
        if phases != set(PHASES):
            out.append(f"{c} : phases {sorted(phases)}")
    return out


def ecarts_liens(dossier: Path) -> list[str]:
    """r8.1 point 5 (P1.3) : `lstat` de chaque composant **au-dessus** des arbres inventoriés (côté, scénario, phase,
    `racine`, `temporaires`, fichiers de méta-données) ; un lien à ces niveaux est un écart, jamais suivi. Dans
    `racine` et `temporaires`, un lien est une entrée typée comparée (`entrees`)."""
    out = []
    if stat.S_ISLNK(os.lstat(dossier).st_mode):
        return [f"{dossier.name} : lien à la place du dossier de série"]
    for scen in sorted(dossier.iterdir()):
        if stat.S_ISLNK(os.lstat(scen).st_mode):
            out.append(f"{dossier.name} : lien {scen.name}")
            continue
        if not stat.S_ISDIR(os.lstat(scen).st_mode):
            continue
        for ph in sorted(scen.iterdir()):
            if stat.S_ISLNK(os.lstat(ph).st_mode):
                out.append(f"{scen.name} : lien {ph.name}")
                continue
            if not stat.S_ISDIR(os.lstat(ph).st_mode):
                continue
            for meta in sorted(ph.iterdir()):
                if stat.S_ISLNK(os.lstat(meta).st_mode):
                    out.append(f"{scen.name}/{ph.name} : lien {meta.name}")
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Comparaison de la tête (défaut)

def ecarts_e3_tete(l: Ligne, d_tete: Path, ref: dict, table: dict) -> list[str]:
    """Flux de tête = flux de base relevé moins la table des retraits, ordre et multiplicité stricts (P1.6)."""
    out = []
    pb, pt = ref[l.paire]["0-avant"]["e3"], flux_e3(d_tete, "0-avant")
    if pt != pb:
        out.append(f"0-avant : E3 {pt}, base {pb}")
    for phase in PHASES[1:]:
        cb, ct = ref[l.paire][phase]["e3"], flux_e3(d_tete, phase)
        nb, nt = nouvelles(pb, cb), nouvelles(pt, ct)
        pb, pt = cb, ct
        if nt is None:
            out.append(f"{phase} : flux E3 de tête qui n'étend pas la phase précédente")
            continue
        retires = set(table.get((l.cle, phase), []))  # (appel, position dans le sous-flux de l'appel), r8.1 point 1
        nb = nb or []
        places = sous_flux(nb, list(range(len(nb))))
        attendu = [x for x, place in zip(nb, places) if place not in retires]
        if nt != attendu:
            out.append(f"{phase} : E3 {nt}, attendu {attendu} (base {nb}, retraits {sorted(retires)})")
    return out


def comparer(sortie: Path, base_sha: str, inventaire: list[Ligne], cles: list[str] | None) -> list[str]:
    base, tete = sortie / "base", sortie / "tete"
    lignes = [l for l in inventaire if cles is None or l.cle in cles]
    texte = lire_l10(REFERENCE) if REFERENCE.exists() else ""
    ref, table = lire_reference(texte)
    out = []
    out += ecarts_enumeration(base, {l.paire for l in lignes}, ("sans",))
    out += ecarts_enumeration(tete, {l.cle for l in lignes}, ("sans", "contexte"))
    for l in lignes:
        db, dt = base / l.paire, tete / l.cle
        if not dossier_reel(db) or not dossier_reel(dt) or l.paire not in ref:
            out.append(f"{l.cle} : absent (base, tête ou relevé)")
            continue
        # r8.1 (passage 8, constat 4) : pièces complètes des deux côtés avant toute consommation.
        manquants = [f"{l.paire} base {x}" for x in ecarts_dump_complet(db)] + [f"{l.cle} {x}" for x in ecarts_dump_complet(dt)]
        if manquants:
            out += manquants
            continue
        # La base rejouée égale le relevé figé (sinon la série n'est pas celle qui a été acceptée).
        for phase in PHASES:
            if issue_relevee(db, phase) != ref[l.paire][phase]["issue"] \
                    or flux_e3(db, phase) != ref[l.paire][phase]["e3"]:
                out.append(f"{l.paire} {phase} : base rejouée ≠ relevé figé")
        out += [f"{l.cle} base {x}" for x in ecarts_profil(l, db, "base") if l.cle == l.paire]
        out += [f"{l.cle} {x}" for x in ecarts_profil(l, dt, "tete")]
        out += [f"{l.cle} {x}" for x in ecarts_e3_tete(l, dt, ref, table)]
        (eb, defb), (et, deft) = scenario(db), scenario(dt)
        out += [f"{l.paire} base {x}" for x in defb] + [f"{l.cle} {x}" for x in deft]
        for phase, a, b in zip(PHASES, eb, et):
            e = [k for k in sorted(set(a) | set(b)) if a.get(k) != b.get(k)]
            if e:
                out.append(f"{l.cle} {phase} : {', '.join(e)}")
    return out


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--base", default="ea5c8fe")
    p.add_argument("--sortie", type=Path, default=None)
    p.add_argument("--reference", action="store_true", help="temps 2 : base seule, écrit scripts/reference_base_l10.txt")
    p.add_argument("--comparer-seulement", action="store_true", help="relit une série déjà produite")
    p.add_argument("--sous-ensemble", default=None, help="témoin : clés (virgules), jamais un OK complet")
    p.add_argument("--annexe", type=Path, default=None, help="annexe normative (pont), exigée pour un OK complet")
    args = p.parse_args()
    cles = args.sous_ensemble.split(",") if args.sous_ensemble else None
    try:
        if args.base != BASE_FIXE:
            raise Panne(f"--base {args.base} : seule la base fixe {BASE_FIXE} est admise (P1.11)")
        acceptation, inventaire = lire_tsv(INVENTAIRE)
        _, obligations = lire_tsv(OBLIGATIONS)
        sortie = (args.sortie or Path(tempfile.mkdtemp(prefix="effets-pageshift-"))).absolute()
        global RACINE_SERIE
        RACINE_SERIE = sortie
        if sortie.is_symlink():  # passage 10 : lien testé avant tout `exists`/`iterdir` (jamais suivi)
            raise Panne(f"lien refusé : {sortie}")
        if not args.comparer_seulement and sortie.exists() and any(sortie.iterdir()):
            raise Panne(f"sortie de génération non neuve : {sortie}")
        if sortie.is_symlink() or (sortie / "provenance.txt").is_symlink():
            raise Panne(f"lien refusé : {sortie}")
        if not args.reference:
            # r8.1 point 6 : relevé, retraits, harnais et base acceptés validés **avant** de jouer ou relire la tête.
            texte0 = lire_l10(REFERENCE) if REFERENCE.exists() else ""
            entete = dict(l[2:].split(" ", 1) for l in texte0.splitlines() if l.startswith("# ") and " " in l[2:])
            git = {"commit_base": git1(DEPOT, "rev-parse", f"{args.base}^{{commit}}"),
                   "arbre_base": git1(DEPOT, "rev-parse", f"{args.base}^{{tree}}"),
                   "arbre_production_base": arbre_attendu(DEPOT, args.base)}
            faux = [k for k, v in git.items() if entete.get(k) != v]
            if faux:
                raise Panne(f"relevé : en-tête {faux} ≠ Git de {args.base} : tête non jouée")
            voulue0 = (f"base={args.base} harnais={empreinte_harnais(DEPOT, HARNAIS_BASE)} "
                       f"reference={sha_fichier(REFERENCE) if REFERENCE.exists() else '-'} "
                       f"retraits={empreinte_retraits(texte0)}")
            if acceptation != voulue0:
                raise Panne(f"acceptation T2 « {acceptation} » ≠ « {voulue0} » : tête non jouée")
        if args.comparer_seulement:
            ecarts = ecarts_provenance(sortie, args.base, not args.reference, cles)
        else:
            produire(sortie, args.base, not args.reference, cles)
            ecarts = []
        ecarts += ecarts_inventaire(inventaire, obligations, args.annexe)
        if args.annexe is None:
            ecarts.append("annexe non fournie : obligations non confrontées à l'annexe (--annexe)")
        if cles is not None:
            ecarts.append("sous-ensemble : témoin, jamais un OK complet")
        lignes = [l for l in inventaire if cles is None or l.cle in cles]
        if args.reference:
            base = sortie / "base"
            ecarts += ecarts_enumeration(base, {l.paire for l in lignes}, ("sans",))
            for l in lignes:
                if l.cle == l.paire and dossier_reel(base / l.paire):
                    ecarts += [f"{l.cle} {x}" for x in ecarts_profil(l, base / l.paire, "base")]
                    if l.section != "T":  # témoin du centre : contrôlé par `ecarts_tenue`
                        ecarts += [f"{l.cle} T1 {x}" for x in ecarts_temps1(l, base / l.paire)]
            for l in lignes:
                if dossier_reel(base / l.paire):
                    ecarts += ecarts_retraits_anonymes(l, base / l.paire)
            # Tenue aussi en sous-ensemble dès que les deux témoins y sont (mutants du collecteur, P1.6 b).
            if cles is None or {TEMOIN_CENTRE, TEMOIN_ORDRE} <= set(cles):
                ecarts += ecarts_tenue(base)
            for l in lignes:
                if l.cle == l.paire and dossier_reel(base / l.paire):
                    ecarts += [f"{l.cle} {x}" for x in ecarts_dump_complet(base / l.paire)]
            refus = porte_reference(cles, ecarts, acceptation)
            if refus:
                print("Relevé non écrit :", refus)
                if cles is None:  # r8.1 (passage 7, constat 5) : un refus de publication n'est jamais un OK
                    ecarts.append(f"relevé non écrit : {refus}")
            else:
                prov = (sortie / "provenance.txt").read_text(encoding="utf-8").splitlines()
                texte = ecrire_reference(base, lignes, ["# Relevé de base E4 L10 (temps 2, P1.11)"]
                                         + [f"# {x}" for x in prov])
                print(f"Relevé écrit : {REFERENCE.relative_to(DEPOT)} sha256={sha_fichier(REFERENCE)} "
                      f"retraits={empreinte_retraits(texte)} harnais={empreinte_harnais(DEPOT, HARNAIS_BASE)}")
        else:
            texte = lire_l10(REFERENCE) if REFERENCE.exists() else ""
            octets = REFERENCE.read_bytes() if REFERENCE.exists() else b""  # empreinte du fichier versionné (encodé)
            voulue = (f"base={args.base} harnais={empreinte_harnais(DEPOT, HARNAIS_BASE)} "
                      f"reference={hashlib.sha256(octets).hexdigest()} retraits={empreinte_retraits(texte)}")
            if acceptation != voulue:
                ecarts.append(f"acceptation T2 « {acceptation} » ≠ « {voulue} »")
            ecarts += ecarts_entete_releve(texte, sortie)
            ecarts += comparer(sortie, args.base, inventaire, cles)
    except Panne as e:
        print("PANNE", e)
        return 2
    print(f"Base {args.base} ; {len(lignes)} clés ; sortie {sortie}")
    for d in ecarts:
        print("ÉCART", d)
    print("RESULTAT", "OK" if not ecarts else f"ÉCARTS {len(ecarts)}")
    return 0 if not ecarts else 1


if __name__ == "__main__":
    sys.exit(main())
