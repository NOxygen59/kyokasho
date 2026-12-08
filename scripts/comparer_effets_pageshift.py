#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""E4 L10 (contrat r7 § 6) : effets de `PageShift` comparés à la base fixe `ea5c8fe`.

Joue `PageShiftBaseEffectsTests.swift` (API de la base seulement) dans une copie de travail Git détachée de la base,
puis le même fichier et `PageShiftBaseEffectsContextTests.swift` ici. Chaque scénario laisse trois instantanés
(action, reprise, seconde reprise) : fichiers du dossier temporaire, bases SQLite lues table par table, PDF, journal,
message de reprise, lectures IA lancées, bras réellement atteint, lignes E3 et (ici seulement) racines E4.

Quatre instantanés par scénario : `0-avant` (après la préparation), action, reprise, seconde reprise.

Normalisation **sans perdre les liens** (registre par scénario, tous instantanés confondus) : une empreinte SHA-256 est
remplacée par le nom que le harnais lui a déclaré (`empreintes.txt` : document du harnais, sources Drive), sinon par le
contenu normalisé de son porteur, **plus ses liens dans l'instantané** : chemins qui portent ce contenu (UUID
étiquetés) et présence des octets exacts. Une empreinte sans porteur est un **écart**. Un UUID est
remplacé par une étiquette tirée de tous ses emplois dans l'instantané (chemins, contenus, colonnes SQL). Une ligne
SQL est rangée sous fichier + table + colonnes. Dates, `guid` des cartes, ordre des clés JSON et dates des PDF sont
neutralisés. Deux fichiers qui tombent sur le même nom normalisé sont gardés tous les deux (liste), jamais écrasés.

Règles : `contexte-X` (ici) est comparé à `X` (base). Racines E4 (ici), par phase : nombre de racines nouvelles exigé
(action : selon la famille ; reprise : une si le journal existait à la fin de la phase précédente, aucune sinon) ;
chacune vidée, close, sans fin en trop, `debut` puis exactement une issue ; `succes` si et seulement si l'action n'a
rien levé ; table § 3 du contrat (`issue_contre_action`) : garde opérationnelle `refus` sans cause, garde de données
`donnees-invalides`, annulation non admissible `inconnue`, brouillons illisibles avec l'erreur injectée au site,
finalisation non confirmée sur retour normal, sinon cause E4 = cause de l'erreur reçue ; `reprise_requise=1` ⇒ journal
présent après la phase ; reprise `succes` ⇒ journal absent (ces deux-là pour une phase à racine unique). Lignes E3, par phase (différence avec la phase
précédente) : ici = base moins, au plus, les lignes que le contrat remplace par l'issue, **seulement dans une phase qui
a la racine correspondante** (« modification des pages à reprendre » : racine de pages ou de reprise ; « Remplacement
suspendu » : racine Drive ou de reprise ; replis `brouillons_*` : racine de retrait/restauration à l'action) ; aucune
ligne en plus. Journal : présent dans deux instantanés de suite, il doit garder ses octets quand la phase finit en
`reprise_requise=1` (J) ; ailleurs, l'égalité de ses octets d'une phase à l'autre doit être la même qu'à la base.

Passage 5 : issues exactes recopiées des essais L10 pour les scénarios nommés (`ATTENDUS`, dont chaque clé doit
exister) ; succès de l'action à son compteur de famille, succès de reprise au compteur lu dans le journal trouvé ;
J : erreur à racine unique avec journal laissé ⇒ `reprise_requise=1` ; `annule` seulement sans journal ni effet ;
`donnees-invalides` seulement sur l'erreur de PageShift (ou garde d'ambiguïté / bases indisponibles en reprise) ;
cause du bras en reprise armée ; doublon E3 **retiré** (pas seulement admis) ; inventaire nom → empreinte d'un fichier
du même dossier marqué `⟨=⟩` / `⟨≠⟩` selon les octets du fichier nommé.

Usage : python3 -I scripts/comparer_effets_pageshift.py [--base ea5c8fe] [--sortie DOSSIER] [--comparer-seulement]
        [--sous-ensemble]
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
PHASES = ("0-avant", "1-action", "2-reprise", "3-reprise")

UUID = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
SHA = re.compile(r"\b[0-9a-f]{64}\b")
JETON = re.compile(r"⟦([0-9a-f]{64})⟧")
RACINE = re.compile(r"(?:file://)?/[^\s\"'<>]*?page-shift-test-[0-9A-Fa-f-]{36}")
DATE_ISO = re.compile(r"\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?")
DATE_NUM = re.compile(r"\b\d{9,10}\.\d+\b")
PDF_META = re.compile(rb"/(?:CreationDate|ModDate)\s*\([^)]*\)|/ID\s*\[[^\]]*\]")
E3_BLOC = "ligne modification des pages à reprendre"
E3_DRIVE = "ligne Remplacement suspendu"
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


def fichiers_de(racine: Path) -> list[Path]:
    return sorted(p for p in racine.rglob("*") if p.is_file() and not p.name.endswith(("-wal", "-shm")))


def registre(phases: list[Path]) -> dict[str, str]:
    """Empreinte → identité, pour tout un scénario : nom déclaré par le harnais (`d-…`), sinon contenu normalisé de
    son fichier porteur dans n'importe quelle phase (`c-…`). Le contenu, pas l'empreinte brute : deux générations d'un
    même fichier ne diffèrent que par des dates à la seconde, et selon l'instant elles tombent ou non sur les mêmes
    octets. Les liens sont gardés dans l'instantané (`Instantane.lien`) : chemins exacts qui portent ce contenu, et
    présence des octets exacts. Une empreinte sans porteur ni nom est un écart."""
    declarees: dict[str, list[str]] = {}
    contenus: dict[str, str] = {}
    for phase in phases:
        f = phase / "empreintes.txt"
        for ligne in (f.read_text(encoding="utf-8").splitlines() if f.exists() else []):
            if ligne.strip():
                nom, sha = ligne.rsplit(" ", 1)
                if nom not in declarees.setdefault(sha, []):
                    declarees[sha].append(nom)
        racine = phase / "racine"
        for fic in fichiers_de(racine) if racine.is_dir() else []:
            brut = fic.read_bytes()
            contenus.setdefault(hashlib.sha256(brut).hexdigest(), "c-" + court(etiquette(fic, brut)))
    sortie = dict(contenus)
    sortie.update({h: "d-" + "+".join(sorted(n)) for h, n in declarees.items()})
    return sortie


class Instantane:
    """Un instantané normalisé ; `sha` : registre du scénario (construit sur cet instantané seul s'il manque)."""

    def __init__(self, phase: Path, sha: dict[str, str] | None = None):
        self.phase = phase
        self.racine = phase / "racine"
        self.fichiers = fichiers_de(self.racine)
        self.sha = sha if sha is not None else registre([phase])
        self.sans_porteur: set[str] = set()
        # Liens dans cet instantané : chemins par contenu normalisé, chemins par octets exacts.
        self.par_contenu: dict[str, list[str]] = {}
        self.par_octets: dict[str, list[str]] = {}
        for f in self.fichiers:
            brut, rel = f.read_bytes(), str(f.relative_to(self.racine))
            self.par_contenu.setdefault("c-" + court(etiquette(f, brut)), []).append(rel)
            self.par_octets.setdefault(hashlib.sha256(brut).hexdigest(), []).append(rel)
        self.elements: list[tuple[str, str]] = []  # (contexte, texte avant étiquetage des UUID)
        self.etat_brut: dict[str, list] = {}
        self._lire()
        self.uuid = self._etiqueter_uuid()

    def pre(self, s: str) -> str:
        """Racine, empreintes (étiquette du fichier porteur), dates ; les UUID restent pour l'étiquetage final."""
        s = RACINE.sub("<racine>", s)
        s = SHA.sub(self._sha, s)
        s = DATE_ISO.sub("<date>", s)
        return DATE_NUM.sub("<date>", s)

    def _sha(self, m: re.Match) -> str:
        if m.group(0) in self.sha:
            return f"⟦{m.group(0)}⟧"  # jeton résolu en deux temps (identité, puis liens)
        self.sans_porteur.add(m.group(0))
        return "<sha-inconnu>"

    def identite(self, s: str) -> str:
        """Jetons d'empreinte → identité seule (sert à étiqueter les UUID sans circularité)."""
        return JETON.sub(lambda m: self.sha[m.group(1)], s)

    def masquer(self, chemins: list[str]) -> str:
        return ",".join(sorted(UUID.sub(lambda m: self.uuid.get(m.group(0), "<uuid>"), SHA.sub("<sha>", c))
                               for c in chemins))

    def lien(self, h: str, dossier: str | None) -> str:
        """Identité ; chemins qui portent ce contenu ici (UUID étiquetés, empreintes masquées) ; octets exacts : dans le
        dossier même du fichier qui cite l'empreinte (`local`), sinon leurs chemins, sinon absents. Un lien vers une
        copie équivalente d'une autre archive, ou des octets exacts disparus, changent l'étiquette. Deux générations
        qui tombent ou non sur les mêmes octets (dates à la seconde) ne changent que des chemins hors du dossier cité :
        au pire un faux écart, jamais un faux accord."""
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

    def contenu(self, donnees: bytes, dossier: str | None = None) -> str:
        try:
            t = donnees.decode("utf-8")
        except UnicodeDecodeError:
            return "bin:" + court(donnees)
        try:
            t = json.dumps(self.nommes(json.loads(t), dossier), sort_keys=True, ensure_ascii=False)
        except ValueError:
            pass
        return self.pre(t)

    def nommes(self, v, dossier: str | None):
        """Inventaire nom → empreinte (ex. `originalHashes` du manifeste) : chaque empreinte rangée sous un nom de
        fichier du même dossier est marquée `⟨=⟩` si ce fichier a exactement ces octets, `⟨≠⟩` sinon. Un manifeste qui
        cite un fichier équivalent mais pas celui qu'il nomme (`merged.pdf` pour `original.pdf`) change donc."""
        if isinstance(v, list):
            return [self.nommes(x, dossier) for x in v]
        if not isinstance(v, dict):
            return v
        sortie = {}
        for k, x in v.items():
            if dossier is not None and isinstance(x, str) and SHA.fullmatch(x):
                f = self.racine / dossier / k
                if f.is_file():
                    x += "⟨=⟩" if hashlib.sha256(f.read_bytes()).hexdigest() == x else "⟨≠⟩"
            sortie[k] = self.nommes(x, dossier)
        return sortie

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

    def ajouter(self, cle: str, contexte: str, texte: str, dossier: str | None = None) -> None:
        """`dossier` : dossier (relatif, brut) du fichier qui porte le texte, pour situer ses liens d'empreinte."""
        self.elements.append((contexte, texte))
        self.etat_brut.setdefault(cle, []).append((dossier, texte))

    def _lire(self) -> None:
        for nom in ("issue.txt", "e3.txt", "empreintes.txt"):
            if (self.phase / nom).exists():
                self.ajouter(nom, nom, self.pre((self.phase / nom).read_text(encoding="utf-8")))
        for f in self.fichiers:
            chemin = self.pre(str(f.relative_to(self.racine)))
            dossier = str(f.relative_to(self.racine).parent)
            self.elements.append(("chemin", chemin))
            donnees = f.read_bytes()
            if donnees[:16] == b"SQLite format 3\x00":
                for table, ligne in self._sqlite(f):
                    self.ajouter(f"{chemin}:{table}", f"sql:{UUID.sub('<uuid>', chemin)}:{table}", ligne, dossier)
            elif f.suffix == ".pdf":
                self.ajouter(chemin, "pdf", "pdf:" + court(PDF_META.sub(b"", donnees)), dossier)
            else:
                self.ajouter(chemin, "fichier:" + UUID.sub("<uuid>", chemin), self.contenu(donnees, dossier), dossier)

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
                    cle = f"{t}({','.join(noms)})"
                    for r in cur:
                        sortie.append((cle, repr(tuple(self.valeur(n, v) for n, v in zip(noms, r)))))
                return sortie
            finally:
                con.close()

    def _etiqueter_uuid(self) -> dict[str, str]:
        emplois: dict[str, list[str]] = {}
        for contexte, texte in self.elements:
            for u in set(UUID.findall(texte)):
                masque = UUID.sub(lambda m: "<moi>" if m.group(0) == u else "<uuid>", self.identite(texte))
                emplois.setdefault(u, []).append(contexte + "|" + masque)
        return {u: "u-" + court("\n".join(sorted(e)).encode()) for u, e in emplois.items()}

    def final(self, s: str, dossier: str | None = None) -> str:
        s = JETON.sub(lambda m: self.lien(m.group(1), dossier), s)
        return UUID.sub(lambda m: self.uuid.get(m.group(0), "<uuid>"), s)

    def etat(self) -> dict:
        etat: dict = {}
        for cle, textes in self.etat_brut.items():
            # Collision de noms normalisés : tous les contenus sont gardés, jamais écrasés.
            etat.setdefault(self.final(cle), []).extend(self.final(t, d) for d, t in textes)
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


def journal(dossier: Path, phase: str) -> bytes | None:
    f = dossier / phase / "racine" / "page-shift.json"
    return f.read_bytes() if f.exists() else None


def scenario(dossier: Path) -> tuple[list[dict], list[str]]:
    """États normalisés des quatre phases et empreintes sans porteur (écarts)."""
    sha = registre([dossier / p for p in PHASES])
    etats, defauts, precedent = [], [], None
    for phase in PHASES:
        inst = Instantane(dossier / phase, sha)
        etat = inst.etat()
        defauts += [f"{phase} : empreinte sans porteur {h[:12]}" for h in sorted(inst.sans_porteur)]
        octets = journal(dossier, phase)
        if precedent is not None and octets is not None:
            etat["journal_octets_identiques_a_la_phase_precedente"] = [str(int(octets == precedent))]
        precedent = octets
        etats.append(etat)
    return etats, defauts


def lire_e4(f: Path) -> tuple[str, list[tuple[str, list[str]]]]:
    """(cause attendue de l'action, [(en-tête, lignes)] de chaque racine dans l'ordre de création)."""
    attendue, racines = "aucune", []
    for ligne in f.read_text(encoding="utf-8").splitlines():
        if ligne.startswith("action cause="):
            attendue = ligne.removeprefix("action cause=")
        elif ligne.startswith("racine "):
            racines.append((ligne, []))
        elif ligne.strip() and racines:
            racines[-1][1].append(ligne.strip())
    return attendue, racines


def racines_attendues(nom: str, phase: str, journal_avant: bool) -> int | None:
    """Racines nouvelles exigées dans la phase ; `None` à `0-avant` (préparation : forme vérifiée, nombre libre)."""
    if phase == "0-avant":
        return None
    if phase != "1-action":
        return int(journal_avant)
    n = nom.removeprefix("contexte-")
    contexte = nom.startswith("contexte-")
    if n.startswith("journal-") or n.startswith("reprise-retrait-") or n.startswith("reprise-drive-"):
        return 0  # rien n'est appelé à l'action ; le bras agit à la reprise
    if n.startswith("reprise-"):
        return int(journal_avant)  # l'action est une reprise
    if n.startswith("entrelacement-"):
        return 2 if contexte else 0
    if n.startswith("drive"):
        return 1 if contexte else 0
    return 1  # ajout, retrait, restauration


def domaine_recu(dossier: Path) -> str:
    """Erreur reçue par l'action, avant réduction (`issue.txt`, ligne `cause`, domaine#code)."""
    f = dossier / "1-action" / "issue.txt"
    m = re.search(r"^cause (.+)$", f.read_text(encoding="utf-8"), re.M) if f.exists() else None
    return m.group(1) if m else ""


def effets_changes(dossier: Path, phase: str) -> bool:
    """Fichiers et tables de la phase différents de ceux d'avant l'action (registre commun aux deux)."""
    reg = registre([dossier / p for p in PHASES])
    a, b = Instantane(dossier / "0-avant", reg).etat(), Instantane(dossier / phase, reg).etat()
    hors = ("issue.txt", "e3.txt", "empreintes.txt")
    return {k: v for k, v in a.items() if k not in hors} != {k: v for k, v in b.items() if k not in hors}


def issue_de(lignes: list[str]) -> list[str]:
    return lignes[1].split(" ") if len(lignes) == 2 else []


def verifier_e4(nom: str, dossier: Path) -> tuple[int, list[str], list[list[str]]]:
    """Racines vérifiées, défauts, et pour chaque phase la liste des étapes d'issue des racines nouvelles."""
    nombre, defauts, etapes, vues, octets_avant = 0, [], [], [], None
    for phase in PHASES:
        f = dossier / phase / "e4.txt"
        if not f.exists():
            defauts.append(f"{phase} : e4.txt absent")
            etapes.append([])
            continue
        attendue, racines = lire_e4(f)
        if [r for r in racines[:len(vues)]] != vues:
            defauts.append(f"{phase} E4 : racines des phases précédentes changées")
        nouvelles = racines[len(vues):]
        vues = racines
        octets = journal(dossier, phase)
        exige = racines_attendues(nom, phase, octets_avant is not None)
        if exige is not None and len(nouvelles) != exige:
            defauts.append(f"{phase} E4 : {len(nouvelles)} racine(s) nouvelle(s), {exige} exigée(s)")
        etapes.append([])
        for tete, lignes in nouvelles:
            nombre += 1
            issue = issue_de(lignes)
            forme = ("videe=1 fermee=1 fins_en_trop=0" in tete and len(lignes) == 2
                     and lignes[0].split(" ")[1:2] == ["debut"] and issue[1:2] != ["debut"])
            if not forme:
                defauts.append(f"{phase} E4 {tete} : {lignes}")
                continue
            etapes[-1].append(issue[0])
            reprise_requise = "reprise_requise=1" in issue
            cause = next((x.removeprefix("cause=") for x in issue if x.startswith("cause=")), "aucune")
            seule = len(nouvelles) == 1  # entrelacements : journal et erreur non attribuables à une racine
            ligne = " ".join(issue)
            if reprise_requise and octets_avant is not None and octets is not None and octets != octets_avant:
                defauts.append(f"{phase} E4 {issue[0]} : journal gardé mais octets changés")
            exacte = ATTENDUS.get(nom, {}).get(phase)
            if exacte is not None:
                continue  # comparée en bloc plus bas
            if seule and "reprise_requise=1" in issue and octets is None:
                defauts.append(f"{phase} E4 {issue[0]} : reprise_requise=1 sans journal")
            if seule and issue[1] == "erreur" and octets is not None and not reprise_requise:
                defauts.append(f"{phase} E4 {issue[0]} : journal laissé sans reprise_requise=1 (J)")
            if seule and "reprise" in issue[0] and issue[1] == "succes" and octets is not None:
                defauts.append(f"{phase} E4 {issue[0]} : reprise réussie, journal encore là")
            if issue[1] == "annule" and (octets is not None or effets_changes(dossier, phase)):
                defauts.append(f"{phase} E4 {issue[0]} annule : effets ou journal après l'action")
            if "reprise" in issue[0] and issue[1] == "succes" and ligne not in succes_reprise(octets_avant):
                defauts.append(f"{phase} E4 {ligne} : attendu {sorted(succes_reprise(octets_avant))}")
            if phase == "1-action" and seule and "reprise" not in issue[0] and issue[1] != "succes":
                voulue = etape_attendue(nom)
                if voulue is None:
                    defauts.append(f"{phase} E4 {ligne} : étape sans règle ni issue exacte")
                elif issue[0] != voulue:
                    defauts.append(f"{phase} E4 {ligne} : étape {voulue} attendue")
            if issue[0].startswith("pages_reprise_") and (e := ecart_etape_reprise(issue[0], octets_avant)):
                defauts.append(f"{phase} E4 {ligne} : {e}")
            if "reprise" in issue[0] and cause == "donnees-invalides" and not issue[0].endswith(
                    ("_journal_ambigu", "_bases_indisponibles")):  # seules gardes de données de la reprise (C § 3)
                defauts.append(f"{phase} E4 {ligne} : donnees-invalides hors table")
            # À l'action, la cause est déjà celle de l'erreur reçue ; en reprise armée, rien n'est levé : cause du bras.
            bras = phase == "2-reprise" and nom.startswith(("reprise-retrait-", "reprise-drive-",
                                                            "journal-remplacement-pdf-absent-retrait-"))
            attendu_bras = cause_du_bras(nom)
            if bras and issue[1] == "erreur" and attendu_bras and seule and not (
                    "cause=" + cause).endswith(attendu_bras) and not issue[0].endswith("_brouillons_illisibles"):
                defauts.append(f"{phase} E4 {ligne} : cause du bras {attendu_bras} attendue")
            if phase == "1-action" and seule and "reprise" not in issue[0]:
                defauts += [f"{phase} E4 {ligne} : {d}"
                            for d in issue_contre_action(nom, issue, cause, attendue, domaine_recu(dossier))]
        exacte = ATTENDUS.get(nom, {}).get(phase)
        if exacte is not None:
            recues = [" ".join(issue_de(l)) for _, l in nouvelles]
            if recues != exacte:
                defauts.append(f"{phase} E4 : issues {recues}, attendues {exacte}")
        octets_avant = octets
    return nombre, defauts, etapes


PERTE = "cause=PageShiftTests.PageShiftRecoveryTests.PowerLoss#0"
# Issues exactes des racines nouvelles, par scénario et phase, recopiées des essais L10 de la tête
# (`PageMutationL10Tests`, `PageShiftDiagnosticsTests`) et du contrat r7 (§ 3, § 5 J, § 6). Elles priment sur les règles.
ATTENDUS: dict[str, dict[str, list[str]]] = {
    "contexte-drive-journal-corrompu-nominal": {
        "1-action": ["drive_import_finalisation_non_confirmee erreur reprise_requise=1 cause=inconnue"]},
    "contexte-drive-journal-disparu-nominal": {
        "1-action": ["drive_import_finalisation_non_confirmee erreur cause=inconnue"]},
    "contexte-drive-journal-remplace-nominal": {
        "1-action": ["drive_import_finalisation_non_confirmee erreur cause=inconnue"]},
    "retrait-garde-finale-fausse-nominal": {"1-action": ["pages_retrait_document_change erreur cause=donnees-invalides"]},
    "restauration-plan-different-nominal": {
        "1-action": ["pages_restauration_document_change erreur cause=donnees-invalides"]},
    "retrait-lecture-finale-levee-nominal": {"1-action": ["pages_retrait_document_change erreur cause=GRDB.DatabaseError#1"]},
    "restauration-lecture-plan-levee-nominal": {
        "1-action": ["pages_restauration_document_change erreur cause=GRDB.DatabaseError#1"]},
    "reprise-ancien-journal-lecture-levee-nominal": {
        "1-action": ["pages_reprise_echec erreur reprise_requise=1 cause=GRDB.DatabaseError#1"]},
    "reprise-synchronisation-levee-nominal": {
        "1-action": ["pages_reprise_synchronisation erreur cause=GRDB.DatabaseError#1"]},
    "retrait-tache-annulee-nominal": {"1-action": ["pages_retrait_preparation annule"]},
    "retrait-garde-lecture-ia-nominal": {"1-action": ["pages_retrait_lecture_ia refus"]},
    "retrait-garde-occupe-apres-preparation-nominal": {"1-action": ["pages_retrait_occupe_apres_preparation refus"]},
    "journal-v2-nominal": {"2-reprise": ["pages_reprise succes v2=1"], "3-reprise": []},
    "reprise-bases-indisponibles-nominal": {
        "1-action": ["pages_reprise_bases_indisponibles erreur reprise_requise=1 cause=donnees-invalides"]},
    "journal-remplacement-pdf-absent-retrait-nominal": {
        "2-reprise": ["pages_reprise_pdf_absent erreur cause=autre#1"], "3-reprise": []},
    "journal-remplacement-pdf-absent-retrait-panne513" "@reprise.retrait_journal": {
        "2-reprise": ["pages_reprise_pdf_absent erreur reprise_requise=1 cause=autre#1"]},
    "journal-remplacement-pdf-absent": {"2-reprise": ["pages_reprise_pdf_absent erreur cause=autre#1"], "3-reprise": []},
    # Entrelacements A/B (racine 0 = A, racine 1 = B), essais `testL10Drive…` et contrat § 6.
    "contexte-entrelacement-b-garde-son-journal-a-echoue-au-journal": {"1-action": [
        f"drive_import_preparation erreur {PERTE}", f"drive_import_apres_journal erreur reprise_requise=1 {PERTE}"]},
    "contexte-entrelacement-a-finit-le-journal-de-b": {"1-action": [
        "drive_import_finalisation_non_confirmee erreur cause=inconnue",
        f"drive_import_apres_journal erreur reprise_requise=1 {PERTE}"]},
    "contexte-entrelacement-a-atteint-le-pdf-absent-de-b": {"1-action": [
        "drive_import_apres_journal erreur cause=autre#1", "drive_import_finalisation_non_confirmee erreur cause=inconnue"]},
    "contexte-entrelacement-preuve-de-a-remplacee-par-b": {"1-action": [
        f"drive_import_apres_journal erreur {PERTE}", f"drive_import_apres_journal erreur reprise_requise=1 {PERTE}"]},
    # Gardes de la table § 3 jouées à la base (pré-revue du passage 5) : essais `PageMutationL10Tests`.
    "retrait-operation-en-cours-nominal": {"1-action": ["pages_retrait_operation_en_cours refus"]},
    "contexte-drive-operation-en-cours-nominal": {"1-action": ["drive_import_operation_en_cours refus"]},
    "contexte-drive-journal-present-nominal": {"1-action": ["drive_import_operation_en_cours refus"]},
    "contexte-drive-garde-lecture-ia-nominal": {"1-action": ["drive_import_lecture_ia refus"]},
    "retrait-reprise-en-attente-nominal": {"1-action": ["pages_retrait_reprise_en_attente refus"]},
    "retrait-occupe-journal-apres-preparation-nominal": {"1-action": ["pages_retrait_occupe_apres_preparation refus"]},
    "ajout-bases-indisponibles-nominal": {"1-action": ["pages_ajout_bases_indisponibles erreur cause=donnees-invalides"]},
    "retrait-bases-indisponibles-nominal": {
        "1-action": ["pages_retrait_bases_indisponibles erreur cause=donnees-invalides"]},
    "restauration-bases-indisponibles-nominal": {
        "1-action": ["pages_restauration_bases_indisponibles erreur cause=donnees-invalides"]},
    "ajout-insertion-incoherente-nominal": {"1-action": ["pages_ajout_document_change erreur cause=donnees-invalides"]},
    "restauration-copie-absente-nominal": {
        "1-action": ["pages_restauration_copie_absente erreur cause=donnees-invalides"]},
    "restauration-copie-alteree-nominal": {"1-action": ["pages_restauration_copie_invalide erreur cause=autre#1"]},
}
FAMILLES = (("ajout", "pages_ajout"), ("retrait", "pages_retrait"), ("restauration", "pages_restauration"),
            ("drive", "drive_import"))
# Étape d'un scénario nommé (contrat § 3), indépendante de ses issues exactes : motif du nom → suffixe.
ETAPES_NOMMEES = (("garde-finale-fausse", "_document_change"), ("lecture-finale-levee", "_document_change"),
                  ("plan-different", "_document_change"), ("lecture-plan-levee", "_document_change"),
                  ("insertion-incoherente", "_document_change"), ("bases-indisponibles", "_bases_indisponibles"),
                  ("copie-absente", "_copie_absente"), ("copie-alteree", "_copie_invalide"),
                  ("operation-en-cours", "_operation_en_cours"), ("journal-present", "_operation_en_cours"),
                  ("garde-lecture-ia", "_lecture_ia"), ("reprise-en-attente", "_reprise_en_attente"),
                  ("occupe", "_occupe_apres_preparation"), ("tache-annulee", "_preparation"),
                  ("pdf-absent-nominal", "_apres_journal"))


def etape_attendue(nom: str) -> str | None:
    """Étape terminale d'une action qui ne réussit pas, d'après son bras ou son scénario (contrat § 3, § 3 a) :
    avant `save` (`journal.before`, `journal.after` : E faux ; pages : `build.after`) → `_preparation` ; après →
    `_apres_journal` ; gardes au site ; brouillons illisibles en retrait/restauration ; panne SQL Drive après import."""
    n = nom.removeprefix("contexte-")
    prefixe = next((p for f, p in FAMILLES if n.startswith(f)), None)
    if prefixe is None:
        return None
    drive = prefixe == "drive_import"
    if m := re.search(r"-(?:coupure|annulation)@(.+)$", n):
        avant = m.group(1) in ("journal.before", "journal.after") or (not drive and m.group(1) == "build.after")
        return prefixe + ("_preparation" if avant else "_apres_journal")
    if m := re.search(r"-panne\d+@(.+)$", n):
        brouillons = m.group(1) == "brouillons.lecture" and prefixe in ("pages_retrait", "pages_restauration")
        return prefixe + ("_brouillons_illisibles" if brouillons else "_apres_journal")
    if n.endswith("-garde-document-ouvert"):
        return prefixe + "_document_ouvert"
    if n.endswith("-garde-sauvegarde"):
        return prefixe + "_sauvegarde_en_cours"
    if drive and re.search(r"-sql-(?:insert|update)$", n):
        return prefixe + "_apres_import"
    return next((prefixe + e for motif, e in ETAPES_NOMMEES if f"-{motif}" in n), None)


def ecart_etape_reprise(etape: str, journal_avant: bytes | None) -> str | None:
    """Étape d'une reprise (contrat § 3) contre le journal qu'elle a trouvé : illisible ⇔ `_journal_illisible` ;
    `_pdf_absent` seulement sur un journal de remplacement ; `_journal_ambigu` seulement sur un ancien journal."""
    connues = ("pages_reprise_echec", "pages_reprise_bases_indisponibles", "pages_reprise_journal_ambigu",
               "pages_reprise_journal_illisible", "pages_reprise_pdf_absent", "pages_reprise_synchronisation")
    if etape not in connues:
        return "étape de reprise hors table"
    try:
        p = json.loads(journal_avant or b"")
    except ValueError:
        p = None
    if not isinstance(p, dict):
        return None if etape == "pages_reprise_journal_illisible" else "journal illisible : _journal_illisible attendue"
    if etape == "pages_reprise_journal_illisible":
        return "journal lisible classé illisible"
    if etape == "pages_reprise_pdf_absent" and p.get("kind") != "replacement":
        return "pdf_absent hors journal de remplacement"
    if etape == "pages_reprise_journal_ambigu" and ("version" in p or "kind" in p):
        return "journal_ambigu hors ancien journal"
    return None
# Succès de l'action (contrat § 3 et compteurs littéraux) : un seul compteur, selon la famille.
SUCCES_ACTION = (("drive-neuf", "drive_import succes nouveau=1"), ("drive-deja-present", "drive_import succes deja_present=1"),
                 ("drive-identique", "drive_import succes identique=1"), ("drive", "drive_import succes remplace=1"),
                 ("ajout", "pages_ajout succes pages=4"), ("retrait", "pages_retrait succes pages=1"),
                 ("restauration", "pages_restauration succes pages=2"))


def succes_reprise(journal_avant: bytes | None) -> set[str]:
    """Compteur exact d'une reprise réussie, lu dans le journal qu'elle a trouvé (contrat § 3)."""
    try:
        p = json.loads(journal_avant or b"")
    except ValueError:
        return set()
    if p.get("kind") == "replacement":
        return {"pages_reprise succes remplacement=1"}
    if p.get("version") in (2, 3):
        return {f"pages_reprise succes v{p['version']}=1"}
    return {"pages_reprise succes ancien_annule=1", "pages_reprise succes ancien_rien=1"}


def cause_du_bras(nom: str) -> str | None:
    """Cause E4 attendue d'une erreur sous le bras du scénario (coupure, annulation, panne de code N)."""
    if "-coupure@" in nom:
        return PERTE
    if "-annulation@" in nom:
        return "cause=inconnue"
    m = re.search(r"-(?:panne|horsacteur)(\d+)@", nom)
    return f"#{m.group(1)}" if m else None


def issue_contre_action(nom: str, issue: list[str], cause: str, attendue: str, domaine: str = "") -> list[str]:
    """Contrat r7 § 3 : issue E4 de l'action contre l'erreur qu'elle a levée (`attendue`, cause réduite ici)."""
    etape, sorte, leve = issue[0], issue[1], attendue != "aucune"
    if etape.endswith("_finalisation_non_confirmee"):  # retour produit normal, motif explicite
        return [] if not leve and sorte == "erreur" and cause == "inconnue" else ["finalisation non confirmée mal formée"]
    if sorte == "succes":
        if leve:
            return ["succès alors que l'action a levé"]
        n = nom.removeprefix("contexte-")
        attendu = next((ligne for famille, ligne in SUCCES_ACTION if n.startswith(famille)), None)
        return [] if attendu is None or " ".join(issue) == attendu else [f"succès attendu « {attendu} »"]
    if not leve:
        return [f"{sorte} alors que l'action n'a rien levé"]
    if sorte in ("refus", "info"):  # garde opérationnelle
        return [] if cause == "aucune" else ["garde opérationnelle avec une cause"]
    if sorte == "annule":
        return [] if attendue == "annulee" else ["annulé sans annulation reçue"]
    if cause == "donnees-invalides":  # garde de données fausse : l'erreur produite est celle de PageShift
        return [] if domaine.startswith("Kyokasho.PageShift#") else [f"donnees-invalides sur une erreur {domaine}"]
    if attendue == "annulee":  # annulation hors cas admissible (journal écrit) : cause inconnue explicite
        return [] if cause == "inconnue" else [f"annulation non admissible avec cause {cause}"]
    if etape.endswith("_brouillons_illisibles"):  # erreur réelle captée au site, pas l'erreur affichée
        m = re.search(r"panne(\d+)@", nom)
        return [] if m and cause.endswith("#" + m.group(1)) else [f"brouillons : cause {cause} ≠ panne injectée"]
    return [] if cause == attendue else [f"cause {cause}, erreur reçue {attendue}"]


def lignes_e3(etat: dict) -> list[str]:
    return [l for t in etat.get("e3.txt", []) for l in t.splitlines() if l.strip()]


def ecarts_e3(base: list[dict], tete: list[dict], etapes: list[list[str]] | None) -> list[str]:
    """Par phase, différence avec la phase précédente : ici = base moins les seules lignes que remplace une racine de
    la même phase ; aucune ligne en plus. Sans E4 (scénario de base rejoué ici sans racine), aucune ligne retirée."""
    out, prec_b, prec_t = [], Counter(), Counter()
    for i, phase in enumerate(PHASES):
        cb, ct = Counter(lignes_e3(base[i])), Counter(lignes_e3(tete[i]))
        db, dt = cb - prec_b, ct - prec_t
        prec_b, prec_t = cb, ct
        noms = etapes[i] if etapes else []
        pages = any(e.startswith("pages_") for e in noms)
        drive = any(e.startswith("drive") or "reprise" in e for e in noms)
        brouillons = phase == "1-action" and any(e.startswith(("pages_retrait", "pages_restauration")) for e in noms)
        def admise(l: str) -> bool:
            return ((l.startswith(E3_BLOC) and (pages or drive)) or (l.startswith(E3_DRIVE) and drive)
                    or (l.startswith(E3_BROUILLONS) and brouillons))
        out += [f"{phase} : E3 en plus : {l}" for l in dt - db]
        out += [f"{phase} : E3 manquante non admise : {l}" for l in db - dt if not admise(l)]
        # « Jamais deux lignes pour un même échec » : la ligne que la racine remplace doit avoir disparu.
        out += [f"{phase} : E3 doublon non retiré : {l}" for l in db if admise(l) and dt[l]]
    return out


def comparer(sortie: Path, base_sha: str, sous_ensemble: bool = False) -> int:
    base, tete = sortie / "base", sortie / "tete"
    noms_base = sorted(s.name for s in base.iterdir() if s.is_dir())
    noms_tete = sorted(s.name for s in tete.iterdir() if s.is_dir())
    paires = [(n, n) for n in noms_base]
    paires += [(n, n.removeprefix("contexte-")) for n in noms_tete if n.startswith("contexte-")]
    differents, compares, racines, non_atteints, atteints = [], 0, 0, [], 0
    for n in sorted(set(noms_tete) - {t for t, _ in paires}):
        differents.append(f"{n} : absent de la base")
    for n in sorted(set(ATTENDUS) - set(noms_tete)) if not sous_ensemble else []:
        differents.append(f"{n} : issue exacte attendue, scénario absent")
    for nom_tete, nom_base in paires:
        if not (tete / nom_tete).is_dir() or not (base / nom_base).is_dir():
            differents.append(f"{nom_tete} : absent d'un côté")
            continue
        (eb, db), (et, dt) = scenario(base / nom_base), scenario(tete / nom_tete)
        differents += [f"{nom_base} base {d}" for d in db] + [f"{nom_tete} {d}" for d in dt]
        n, defauts, etapes = verifier_e4(nom_tete, tete / nom_tete)
        racines += n
        differents += [f"{nom_tete} : {d}" for d in defauts]
        differents += [f"{nom_tete} {x}" for x in ecarts_e3(eb, et, etapes)]
        for phase, a, b in zip(PHASES, eb, et):
            compares += 1
            e = [k for k in sorted(set(a) | set(b)) if k != "e3.txt" and a.get(k) != b.get(k)]
            if e:
                differents.append(f"{nom_tete} {phase} : {', '.join(e)}")
        if nom_tete == nom_base:
            issues = "".join((base / nom_base / p / "issue.txt").read_text(encoding="utf-8")
                             for p in ("1-action", "2-reprise"))
            m = re.search(r"^bras_atteint (\d+)$", issues, re.M)
            if m and not re.search(r"-nominal$|^entrelacement-|^journal-[^@]*$", nom_base):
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
    p.add_argument("--sous-ensemble", action="store_true",
                   help="témoins : quelques scénarios copiés, la table d'issues exactes n'exige pas les autres")
    args = p.parse_args()
    sortie = (args.sortie or Path(tempfile.mkdtemp(prefix="effets-pageshift-"))).resolve()
    if not args.comparer_seulement:
        produire(sortie, args.base)
    return comparer(sortie, args.base, args.sous_ensemble)


if __name__ == "__main__":
    sys.exit(main())
