# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""E4 L10 (R2 passage 2, constat 7) : le comparateur d'effets neutralise les identifiants tirés au hasard **sans**
perdre leurs liens. Instantanés synthétiques : une association changée (carte vers un autre PDF valide, dossier
rattaché à un autre identifiant) est un écart ; deux générations équivalentes ne le sont pas ; une collision de noms
garde les deux contenus."""
from __future__ import annotations

import hashlib
import importlib.util
import sqlite3
import tempfile
import unittest
import uuid
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "comparer_effets_pageshift.py"
spec = importlib.util.spec_from_file_location("comparer_effets_pageshift", SCRIPT)
comparer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(comparer)


def pdf(contenu: str, date: str) -> bytes:
    return f"%PDF-1.4 {contenu} /CreationDate (D:{date}) /ID [<{date}>]".encode()


def instantane(dossier: Path, *, carte_vers: str, archive_de: str, generation: str, collision: bool = False) -> dict:
    """Deux PDF (a, b) nommés par leur empreinte ; une carte en base pointe un PDF ; un dossier UUID d'archive porte
    un manifeste qui nomme un document. `generation` change dates et UUID, pas les liens."""
    racine = dossier / "racine"
    (racine / "Documents").mkdir(parents=True)
    empreintes = {}
    for nom in ("a", "b"):
        octets = pdf(nom, generation)
        h = hashlib.sha256(octets).hexdigest()
        empreintes[nom] = h
        (racine / "Documents" / f"{h}.pdf").write_bytes(octets)
    archive = racine / "PageShift" / str(uuid.uuid4())
    archive.mkdir(parents=True)
    (archive / "manifest.json").write_text(f'{{"documentId":"{empreintes[archive_de]}","createdAt":"2026-12-0{generation[-1]} 10:00:00"}}')
    if collision:
        for _ in range(2):
            autre = racine / "PageShift" / str(uuid.uuid4())
            autre.mkdir()
            (autre / "manifest.json").write_text(f'{{"documentId":"{empreintes["a"]}","n":"{uuid.uuid4()}"}}')
    con = sqlite3.connect(racine / "review.sqlite")
    con.execute("CREATE TABLE card (id INTEGER, guid TEXT, sourceDocumentId TEXT, editId TEXT)")
    con.execute("INSERT INTO card VALUES (1, ?, ?, ?)", (uuid.uuid4().hex[:10], empreintes[carte_vers], archive.name))
    con.commit()
    con.close()
    (dossier / "issue.txt").write_text("erreur aucune\n")
    return comparer.Instantane(dossier).etat()


class ComparateurGardeLesLiens(unittest.TestCase):
    def etat(self, **kw) -> dict:
        tmp = Path(tempfile.mkdtemp(prefix="comparer-essai-"))
        return instantane(tmp / "phase", **kw)

    def test_deux_generations_equivalentes_sont_egales(self):
        self.assertEqual(self.etat(carte_vers="a", archive_de="a", generation="g1"),
                         self.etat(carte_vers="a", archive_de="a", generation="g2"))

    def test_carte_vers_un_autre_pdf_valide_est_un_ecart(self):
        self.assertNotEqual(self.etat(carte_vers="a", archive_de="a", generation="g1"),
                            self.etat(carte_vers="b", archive_de="a", generation="g2"))

    def test_archive_rattachee_a_un_autre_document_est_un_ecart(self):
        self.assertNotEqual(self.etat(carte_vers="a", archive_de="a", generation="g1"),
                            self.etat(carte_vers="a", archive_de="b", generation="g2"))

    def test_empreinte_sans_fichier_porteur_n_est_pas_confondue(self):
        tmp = Path(tempfile.mkdtemp(prefix="comparer-essai-")) / "phase"
        (tmp / "racine").mkdir(parents=True)
        (tmp / "racine" / "a.txt").write_text("x" * 3)
        inst = comparer.Instantane(tmp)
        self.assertEqual(inst.pre("a" * 64), "<sha-inconnu>")

    def test_collision_de_noms_garde_les_deux_contenus(self):
        etat = self.etat(carte_vers="a", archive_de="a", generation="g1", collision=True)
        manifestes = [v for k, v in etat.items() if k.endswith("manifest.json")]
        self.assertEqual(sum(len(v) for v in manifestes), 3, "aucun manifeste écrasé")


class ComparateurPasse4(unittest.TestCase):
    """R2 passage 3, constats 6b et 7 : empreintes jamais fusionnées, lignes SQL rangées par table, racines E4 exigées."""

    def dossier(self) -> Path:
        return Path(tempfile.mkdtemp(prefix="comparer-essai-"))

    def lien_vers(self, cible: str, *, octets_cibles: bool = True) -> dict:
        """Deux archives A et B (dossiers UUID) au même `original.pdf` (contenu équivalent, dates différentes),
        distinguées par `nom.txt`. Le manifeste de A nomme l'empreinte de `cible`."""
        phase = self.dossier() / "p"
        empreintes = {}
        for nom, date in (("A", "1"), ("B", "2")):
            d = phase / "racine" / "PageShift" / str(uuid.uuid4())
            d.mkdir(parents=True)
            (d / "nom.txt").write_text(nom)
            octets = pdf("même", date)
            empreintes[nom] = hashlib.sha256(octets).hexdigest()
            (d / "original.pdf").write_bytes(octets)
            if nom == "A":
                a = d
        h = empreintes[cible] if octets_cibles else hashlib.sha256(pdf("même", "9")).hexdigest()
        if not octets_cibles:  # octets exacts disparus, contenu équivalent connu par une autre phase
            autre = self.dossier() / "autre"
            (autre / "racine").mkdir(parents=True)
            (autre / "racine" / "vieux.pdf").write_bytes(pdf("même", "9"))
        (a / "manifest.json").write_text(f'{{"original":"{h}"}}')
        phases = [phase] + ([autre] if not octets_cibles else [])
        return comparer.Instantane(phase, comparer.registre(phases)).etat()

    def test_lien_vers_un_contenu_equivalent_d_une_autre_archive_est_un_ecart(self):
        self.assertEqual(self.lien_vers("A"), self.lien_vers("A"), "générations équivalentes égales")
        self.assertNotEqual(self.lien_vers("A"), self.lien_vers("B"))

    def test_manifeste_qui_cite_un_autre_fichier_equivalent_du_meme_dossier_est_un_ecart(self):
        # Constat R2 passage 4 n° 7 : `original.pdf` et `merged.pdf` équivalents (dates seules différentes) dans la
        # même archive ; le manifeste nomme `original.pdf` mais cite l'empreinte de `merged.pdf`.
        def etat(cible: str) -> dict:
            phase = self.dossier() / "p"
            d = phase / "racine" / "PageShift" / str(uuid.uuid4())
            d.mkdir(parents=True)
            octets = {"original.pdf": pdf("même", "1"), "merged.pdf": pdf("même", "2")}
            for nom, o in octets.items():
                (d / nom).write_bytes(o)
            h = hashlib.sha256(octets[cible]).hexdigest()
            (d / "manifest.json").write_text(f'{{"originalHashes":{{"original.pdf":"{h}"}}}}')
            return comparer.Instantane(phase).etat()
        self.assertEqual(etat("original.pdf"), etat("original.pdf"))
        self.assertNotEqual(etat("original.pdf"), etat("merged.pdf"))

    def test_octets_exacts_disparus_est_un_ecart(self):
        self.assertNotEqual(self.lien_vers("A"), self.lien_vers("A", octets_cibles=False))

    def test_deux_generations_aux_octets_confondus_ou_non_sont_egales(self):
        # Selon l'instant, deux générations datées à la seconde ont ou non les mêmes octets : sans effet.
        def etat(meme_seconde: bool) -> dict:
            phase = self.dossier() / "p"
            (phase / "racine").mkdir(parents=True)
            for nom, date in (("x.pdf", "1"), ("y.pdf", "1" if meme_seconde else "2")):
                (phase / "racine" / nom).write_bytes(pdf("même", date))
            h = hashlib.sha256(pdf("même", "1")).hexdigest()
            (phase / "racine" / "ref.json").write_text(f'{{"y":"{hashlib.sha256((phase / "racine" / "y.pdf").read_bytes()).hexdigest()}"}}')
            return comparer.Instantane(phase).etat()
        self.assertEqual(etat(True), etat(False))

    def test_empreinte_declaree_resolue_sans_fichier(self):
        phase = self.dossier() / "1-action"
        (phase / "racine").mkdir(parents=True)
        (phase / "empreintes.txt").write_text("source:drive.pdf " + "b" * 64 + "\n")
        inst = comparer.Instantane(phase, comparer.registre([phase]))
        self.assertEqual(inst.final(inst.pre("b" * 64)), "d-source:drive.pdf@[]~octets-absents")
        inst.pre("c" * 64)
        self.assertEqual(inst.sans_porteur, {"c" * 64}, "empreinte sans porteur relevée (écart)")

    def test_ligne_deplacee_entre_tables_de_meme_forme_est_un_ecart(self):
        def etat(table: str) -> dict:
            phase = self.dossier() / "p"
            (phase / "racine").mkdir(parents=True)
            con = sqlite3.connect(phase / "racine" / "a.sqlite")
            con.execute("CREATE TABLE t1 (v TEXT)")
            con.execute("CREATE TABLE t2 (v TEXT)")
            con.execute(f"INSERT INTO {table} VALUES ('x')")
            con.commit()
            con.close()
            return comparer.Instantane(phase).etat()
        self.assertNotEqual(etat("t1"), etat("t2"))

    def e4(self, nom: str, phases: dict[str, str], journal: dict[str, bytes] | None = None,
           recue: str = "aucune") -> list[str]:
        d = self.dossier() / nom
        (d / "1-action").mkdir(parents=True)
        (d / "1-action" / "issue.txt").write_text(f"cause {recue}\n")
        courant = "action cause=aucune\n"  # le dump E4 est cumulatif : une phase non donnée reprend la précédente
        for ph in comparer.PHASES:
            (d / ph / "racine").mkdir(parents=True, exist_ok=True)
            courant = phases.get(ph, courant)
            (d / ph / "e4.txt").write_text(courant)
            if journal and ph in journal:
                (d / ph / "racine" / "page-shift.json").write_bytes(journal[ph])
        return comparer.verifier_e4(nom, d)[1]

    RACINE = "racine 0 videe=1 fermee=1 fins_en_trop=0\n  pages_retrait debut\n  pages_retrait succes pages=1\n"

    def test_racine_exigee_absente_est_un_ecart(self):
        self.assertEqual(self.e4("retrait-nominal", {"1-action": "action cause=aucune\n" + self.RACINE}), [])
        self.assertTrue(self.e4("retrait-nominal", {}), "aucune racine à l'action : écart")

    def test_lignes_inversees_sont_un_ecart(self):
        inverse = "racine 0 videe=1 fermee=1 fins_en_trop=0\n  pages_retrait succes\n  pages_retrait debut\n"
        self.assertTrue(self.e4("retrait-nominal", {"1-action": "action cause=aucune\n" + inverse}))

    def test_succes_alors_que_l_action_a_leve_est_un_ecart(self):
        self.assertTrue(self.e4("retrait-nominal", {"1-action": "action cause=ecriture\n" + self.RACINE}))

    def test_journal_change_sous_reprise_requise_est_un_ecart(self):
        reprise = ("racine 0 videe=1 fermee=1 fins_en_trop=0\n  pages_reprise debut\n"
                   "  pages_reprise_echec erreur reprise_requise=1 cause=lecture\n")
        phases = {"2-reprise": "action cause=aucune\n" + reprise, "3-reprise": "action cause=aucune\n" + reprise
                  + reprise.replace("racine 0", "racine 1")}
        a, b = b'{"stage":"cards"}', b'{"stage":"report"}'
        journal = {"0-avant": a, "1-action": a, "2-reprise": a, "3-reprise": a}
        self.assertEqual(self.e4("journal-ancien-cards", phases, journal), [])
        journal["2-reprise"] = b
        self.assertTrue(self.e4("journal-ancien-cards", phases, journal))



class ComparateurPasse5(unittest.TestCase):
    """R2 passage 4, constat 6b : issues E4 exactes (annulation, garde de données, forme du succès, J, reprise) et
    doublon E3 retiré, sur les contre-exemples du rapport."""
    dossier = ComparateurPasse4.dossier
    e4 = ComparateurPasse4.e4

    def racine(self, issue: str, etape: str = "pages_retrait") -> str:
        return f"racine 0 videe=1 fermee=1 fins_en_trop=0\n  {etape} debut\n  {issue}\n"

    def test_annule_apres_ecriture_du_journal_est_un_ecart(self):
        r = "action cause=annulee\n" + self.racine("pages_retrait_preparation annule")
        defauts = self.e4("retrait-annulation" "@journal.after", {"1-action": r},
                          {"1-action": b"j", "2-reprise": b"j", "3-reprise": b"j"})
        self.assertTrue(any("annule : effets ou journal" in d for d in defauts), defauts)

    def test_annule_apres_un_effet_sans_journal_est_un_ecart(self):
        r = "action cause=annulee\n" + self.racine("pages_retrait_preparation annule")
        self.assertEqual(self.e4("retrait-tache-annulee-x", {"1-action": r}), [], "aucun effet : annule admis")
        d = Path(tempfile.mkdtemp(prefix="comparer-essai-")) / "retrait-tache-annulee-x"
        for ph in comparer.PHASES:
            (d / ph / "racine").mkdir(parents=True)
            (d / ph / "e4.txt").write_text("action cause=aucune\n" if ph == "0-avant" else r)
        (d / "1-action" / "issue.txt").write_text("cause Swift.CancellationError#1\n")
        (d / "1-action" / "racine" / "modifie.txt").write_text("effet")
        defauts = comparer.verifier_e4("retrait-tache-annulee-x", d)[1]
        self.assertTrue(any("annule : effets ou journal" in x for x in defauts), defauts)

    def test_donnees_invalides_sur_une_erreur_de_lecture_est_un_ecart(self):
        r = "action cause=GRDB.DatabaseError#1\n" + self.racine("pages_retrait_document_change erreur cause=donnees-invalides")
        self.assertTrue(self.e4("retrait-garde-finale-fausse-x", {"1-action": r}, recue="GRDB.DatabaseError#1"))
        self.assertEqual(self.e4("retrait-garde-finale-fausse-x", {"1-action": r.replace("action cause=GRDB.DatabaseError#1",
                                                                             "action cause=autre#1")},
                                 recue="Kyokasho.PageShift#1"), [])

    def test_forme_du_succes_exigee(self):
        bon = "action cause=aucune\n" + self.racine("drive_import succes nouveau=1", "drive_import")
        self.assertEqual(self.e4("contexte-drive-neuf-nominal", {"1-action": bon}), [])
        self.assertTrue(self.e4("contexte-drive-neuf-nominal", {"1-action": bon.replace("nouveau=1", "deja_present=1")}))

    def test_journal_laisse_sans_reprise_requise_est_un_ecart(self):
        r = "action cause=autre#1\n" + self.racine("pages_retrait_apres_journal erreur cause=autre#1")
        j = {"1-action": b"j", "2-reprise": b"j", "3-reprise": b"j"}
        self.assertTrue(any("sans reprise_requise" in d for d in self.e4("retrait-x-nominal", {"1-action": r}, j)))

    def test_issue_exacte_de_la_table(self):
        bon = "action cause=aucune\n" + self.racine("drive_import_finalisation_non_confirmee erreur cause=inconnue",
                                                    "drive_import")
        j = {"1-action": b"{"}
        faux = bon.replace("erreur cause", "erreur reprise_requise=1 cause")
        self.assertFalse(any("attendues" in d for d in self.e4("contexte-drive-journal-remplace-nominal", {"1-action": bon}, j)))
        self.assertTrue(any("attendues" in d for d in self.e4("contexte-drive-journal-remplace-nominal", {"1-action": faux}, j)))

    def test_succes_de_reprise_lu_dans_le_journal(self):
        j3 = b'{"version":3,"stage":"db"}'
        r = "action cause=aucune\n" + self.racine("pages_reprise succes v2=1", "pages_reprise")
        self.assertTrue(self.e4("journal-x", {"2-reprise": r}, {"0-avant": j3, "1-action": j3}))
        self.assertEqual(self.e4("journal-x", {"2-reprise": r.replace("v2=1", "v3=1")}, {"0-avant": j3, "1-action": j3}), [])

    def test_doublon_e3_garde_est_un_ecart(self):
        ligne = "ligne Remplacement suspendu : x"
        base = [{"e3.txt": [""]}, {"e3.txt": [ligne]}, {"e3.txt": [ligne]}, {"e3.txt": [ligne]}]
        etapes = [[], ["drive_import_apres_journal"], [], []]
        self.assertEqual(comparer.ecarts_e3(base, [{"e3.txt": [""]}] * 4, etapes), [])
        self.assertTrue(any("doublon" in d for d in comparer.ecarts_e3(base, base, etapes)))


class ComparateurPreRevueP5(unittest.TestCase):
    """Pré-revue adverse du passage 5 : issues des entrelacements, étape de l'issue (action et reprise), gardes
    nommées, sur les injections du rapport."""
    dossier = ComparateurPasse4.dossier
    e4 = ComparateurPasse4.e4
    racine = ComparateurPasse5.racine
    PERTE = "cause=PageShiftTests.PageShiftRecoveryTests.PowerLoss#0"

    def entrelacement(self, a: str, b: str) -> str:
        return ("action cause=aucune\n" + self.racine(a, "drive_import")
                + self.racine(b, "drive_import").replace("racine 0", "racine 1"))

    def test_issue_d_un_entrelacement_est_exacte(self):
        nom = "contexte-entrelacement-a-finit-le-journal-de-b"
        b = f"drive_import_apres_journal erreur reprise_requise=1 {self.PERTE}"
        bon = self.entrelacement("drive_import_finalisation_non_confirmee erreur cause=inconnue", b)
        self.assertFalse(any("attendues" in d for d in self.e4(nom, {"1-action": bon})))
        faux = self.entrelacement("drive_import succes remplace=1", b)
        self.assertTrue(any("attendues" in d for d in self.e4(nom, {"1-action": faux})))

    def test_etape_fausse_sous_la_bonne_cause_est_un_ecart(self):
        nom = "retrait-coupure" "@journal.before"
        bon = f"action {self.PERTE}\n" + self.racine(f"pages_retrait_preparation erreur {self.PERTE}")
        self.assertEqual(self.e4(nom, {"1-action": bon}, recue="PowerLoss#0"), [])
        faux = bon.replace("pages_retrait_preparation", "pages_retrait_document_change")
        self.assertTrue(any("étape pages_retrait_preparation" in d
                            for d in self.e4(nom, {"1-action": faux}, recue="PowerLoss#0")))

    def test_garde_operationnelle_echangee_est_un_ecart(self):
        bon = "action cause=autre#1\n" + self.racine("pages_retrait_document_ouvert refus")
        self.assertEqual(self.e4("retrait-garde-document-ouvert", {"1-action": bon}, recue="Kyokasho.PageShift#1"), [])
        faux = bon.replace("document_ouvert", "sauvegarde_en_cours")
        self.assertTrue(self.e4("retrait-garde-document-ouvert", {"1-action": faux}, recue="Kyokasho.PageShift#1"))

    def test_etape_sans_regle_est_un_ecart(self):
        r = "action cause=autre#1\n" + self.racine("pages_retrait_apres_journal erreur cause=autre#1")
        self.assertTrue(any("sans règle" in d for d in self.e4("retrait-inconnu-nominal", {"1-action": r},
                                                               recue="Kyokasho.PageShift#1")))

    def test_etape_de_reprise_contre_le_journal_trouve(self):
        def reprise(etape: str, journal: bytes) -> list[str]:
            r = "action cause=aucune\n" + self.racine(f"{etape} erreur cause=autre#1", "pages_reprise")
            return self.e4("journal-x", {"2-reprise": r}, {"0-avant": journal, "1-action": journal})
        self.assertEqual(reprise("pages_reprise_journal_illisible", b"{"), [])
        self.assertTrue(reprise("pages_reprise_echec", b"{"), "journal illisible classé autrement")
        self.assertTrue(reprise("pages_reprise_journal_illisible", b'{"stage":"cards"}'))
        self.assertTrue(reprise("pages_reprise_pdf_absent", b'{"version":3}'), "pdf_absent hors remplacement")
        self.assertTrue(reprise("pages_reprise_journal_ambigu", b'{"version":3}'), "ambigu hors ancien journal")


if __name__ == "__main__":
    unittest.main()
