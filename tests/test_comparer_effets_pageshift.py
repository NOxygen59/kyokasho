# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""E4 L10 r8 (§ 6 bis P1) : témoins du comparateur d'effets. Identifiants neutralisés sans perdre leurs liens (R2
passage 2, constat 7) ; liens symboliques, dossiers, racine exacte, schéma SQLite, identifiant ouvert, relances ;
énumération et inventaire ; profils (compteurs par crochet, montages par phase et rôle, modes, temporaires, résultat
par appel) ; flux E3 de tête contre le relevé et table des retraits dans les deux sens ; lecture des cellules de
l'annexe. Chaque témoin fait échouer le comparateur sur une sortie fautive et le laisse vert sur la bonne."""
from __future__ import annotations

import hashlib
import importlib.util
import os
import sqlite3
import tempfile
import unittest
import uuid
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "comparer_effets_pageshift.py"
spec = importlib.util.spec_from_file_location("comparer_effets_pageshift", SCRIPT)
comparer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(comparer)
c = comparer
K = lambda cle: cle.replace("%40", "@")  # clé écrite `%40` dans le source (garde-fou anti-fuite, voir c.AROBASE)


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



PHASES = c.PHASES
BLOC = "appel=- ligne zone=pages niveau=erreur modification des pages à reprendre : autre#1"
SUSP = ("appel=- ligne zone=pages niveau=erreur Remplacement suspendu : nouvelle version PDF introuvable, "
        "l'ancienne version est conservée.")
REPLI_B = ("appel=- repli zone=pages niveau=erreur etape=brouillons_lecture issue=repli cause=NSCocoaErrorDomain#259 "
           "ref=document-harnais")
REPLI_R = ("appel=- repli zone=pages niveau=erreur etape=remplacement_journal_non_retire issue=repli "
           "cause=NSCocoaErrorDomain#513 ref=document-harnais")


def ligne(cle="retrait-nominal", paire=None, section="A", mode_base="sans", mode_tete="sans", roles="—",
          atteinte="- 0 - -", montages="—", journal0="aucun", resultat="aucune erreur, aucun message, aucune ligne E3"):
    return c.Ligne([section, f"`{cle}`", f"`{paire or cle}`", mode_base, mode_tete, roles, "`nominal`", atteinte,
                    montages, journal0, resultat])


def ecrire(dossier: Path, phases: dict) -> Path:
    """`phases` : {phase: {issue, e3, fichiers {rel: octets}, liens {rel: cible}, dossiers, temporaires}}."""
    for p in PHASES:
        d = dossier / p
        racine = d / "racine"
        racine.mkdir(parents=True, exist_ok=True)
        x = phases.get(p, {})
        issue = [f"racine /var/folders/x/page-shift-test-{dossier.name}"] + x.get(
            "issue", ["erreur aucune", "message aucun", "analyses_lancees 0", "cause aucune", "ouvert aucun"])
        if p == "1-action" and not any(l.startswith("bras_atteint") for l in issue):
            issue.append("bras_atteint 0")
        for nom in ("temporaires_preexistants_modifies", "temporaires_preexistants_disparus"):
            if not any(l.startswith(nom + " ") for l in issue):
                issue.append(f"{nom} 0")
        (d / "issue.txt").write_text("\n".join(issue) + "\n", encoding="utf-8")
        (d / "e3.txt").write_text("".join(l + "\n" for l in x.get("e3", [])), encoding="utf-8")
        (d / "empreintes.txt").write_text("", encoding="utf-8")
        for rel, octets in x.get("fichiers", {}).items():
            (racine / rel).parent.mkdir(parents=True, exist_ok=True)
            (racine / rel).write_bytes(octets)
        for rel, cible in x.get("liens", {}).items():
            os.symlink(cible, racine / rel)
        for rel in x.get("dossiers", []):
            (racine / rel).mkdir(parents=True, exist_ok=True)
        for rel in x.get("temporaires", []):
            (d / "temporaires" / rel).mkdir(parents=True, exist_ok=True)
    return dossier


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="comparer-essai-"))

    def etats(self, phases: dict, nom: str) -> list[dict]:
        return c.scenario(ecrire(self.tmp / nom, phases))[0]

    def differe(self, a: dict, b: dict, phase: str = "1-action") -> bool:
        i = PHASES.index(phase)
        return self.etats(a, "a" + str(id(a)))[i] != self.etats(b, "b" + str(id(b)))[i]


class Fichiers(Base):
    """P1.3, P1.4, P1.5, P1.7 : liens, dossiers, racine exacte, schéma, identifiant ouvert, relances."""

    def test_temoin_identique(self):
        x = {"1-action": {"fichiers": {"a.txt": b"x"}}}
        self.assertFalse(self.differe(x, dict(x)))

    def test_lien_symbolique_lien_casse_et_lien_vers_un_dossier(self):
        (self.tmp / "cible").mkdir()
        (self.tmp / "cible" / "f.txt").write_text("contenu")
        fichier = {"1-action": {"fichiers": {"a.txt": b"x"}}}
        lien = {"1-action": {"liens": {"a.txt": "ailleurs.txt"}}}
        casse = {"1-action": {"liens": {"a.txt": "/inexistant"}}}
        self.assertTrue(self.differe(fichier, lien))
        self.assertTrue(self.differe(lien, casse))
        etat = self.etats({"1-action": {"liens": {"d": str(self.tmp / "cible")}}}, "d")[1]
        self.assertFalse(any("f.txt" in k for k in etat), "lien vers un dossier jamais suivi")

    def test_dossier_vide(self):
        self.assertTrue(self.differe({}, {"1-action": {"dossiers": ["vide"]}}))

    def test_chemin_d_une_autre_racine_et_debut_de_composant(self):
        def journal(chemin):
            return {"1-action": {"fichiers": {"page-shift.json": ('{"sourcePath": "%s"}' % chemin).encode()}}}
        # La racine du dump est `/var/folders/x/page-shift-test-<nom du dossier>` (voir `ecrire`).
        a = self.etats(journal("/var/folders/x/page-shift-test-a/drive.pdf"), "a")[1]
        b = self.etats(journal("/var/folders/x/page-shift-test-b/drive.pdf"), "b")[1]
        self.assertEqual(a, b, "même chemin sous la racine exacte de chaque série")
        autre = self.etats(journal("/var/folders/x/page-shift-test-zz/drive.pdf"), "c")[1]
        self.assertNotEqual(a, autre, "chemin d'une autre racine laissé littéral")
        debut = self.etats(journal("/var/folders/x/page-shift-test-dx/drive.pdf"), "d")[1]
        self.assertNotEqual(a, debut, "préfixe qui n'est qu'un début de composant")

    def test_schema_sqlite(self):
        def base(nom, sql):
            f = self.tmp / f"{nom}.sqlite"
            con = sqlite3.connect(f)
            con.executescript(sql)
            con.commit()
            con.close()
            return {"1-action": {"fichiers": {"library.sqlite": f.read_bytes()}}}
        self.assertTrue(self.differe(base("a", "CREATE TABLE t (x INTEGER);"),
                                     base("b", "CREATE TABLE t (x INTEGER); CREATE INDEX i ON t(x);")))

    def test_identifiant_ouvert_et_relances(self):
        def issue(*extra):
            return {"1-action": {"issue": ["erreur aucune", "message aucun", "analyses_lancees 1", "cause aucune", *extra]}}
        ref = issue("ouvert aucun", "relance document-harnais reservee=0")
        self.assertTrue(self.differe(ref, issue("ouvert document-harnais", "relance document-harnais reservee=0")))
        self.assertTrue(self.differe(ref, issue("ouvert aucun", "relance document-b reservee=0")))
        self.assertTrue(self.differe(ref, issue("ouvert aucun", "relance document-harnais reservee=1")))
        # r8.1 point 3 : identifiant reçu et URL à part ; B reçu avec l'URL de A, aucun réservé ≠ A avec l'URL de A.
        bon = issue("ouvert aucun", "relance document-harnais reservee=0", "relance_url document-harnais stockage=1")
        self.assertTrue(self.differe(bon, issue("ouvert aucun", "relance document-b reservee=0",
                                                "relance_url document-b stockage=0")))
        self.assertTrue(self.differe(bon, issue("ouvert aucun", "relance document-harnais reservee=0",
                                                "relance_url document-harnais stockage=0")))


class Inventaire(Base):
    """P1.1 : énumération, dossiers, phases, obligations, annexe."""

    def test_dossier_manquant_hors_inventaire_et_phase_en_trop(self):
        d = self.tmp / "serie"
        ecrire(d / "a", {})
        ecrire(d / "b", {})
        (d / "a" / "4-reprise").mkdir()
        (d / "scenarios-sans.txt").write_text("a\nb\n")
        e = c.ecarts_enumeration(d, {"a", "c"}, ("sans",))
        self.assertTrue(any("dossier hors inventaire b" in x for x in e))
        self.assertTrue(any("dossier absent c" in x for x in e))
        self.assertTrue(any("a : phases" in x for x in e))
        self.assertTrue(any("énuméré hors inventaire b" in x for x in e))

    def test_obligation_retiree_de_l_inventaire_et_en_plus_des_obligations(self):
        a, b = ligne("x"), ligne("y")
        self.assertEqual(c.ecarts_inventaire([a, b], [a, b], None), [])
        self.assertTrue(c.ecarts_inventaire([a], [a, b], None), "retirée de l'inventaire et des sorties")
        annexe = self.tmp / "annexe.md"
        annexe.write_text("## A. Obligations\n" + "\n".join("| " + " | ".join(l.cellules[1:]) + " |" for l in (a, b))
                          + "\n", encoding="utf-8")
        self.assertEqual(c.ecarts_inventaire([a, b], [a, b], annexe), [])
        self.assertTrue(c.ecarts_inventaire([a], [a], annexe), "retirée en plus des obligations : écart contre l'annexe")


class Profil(Base):
    """P1.1, P1.2, P1.9, P1.10 : compteurs, montages, modes, profils, temporaires, résultats par appel."""

    def test_temoin_vert(self):
        l = ligne(montages="`0:source_drive=1`")
        d = ecrire(self.tmp / "s", {"0-avant": {"issue": ["erreur aucune", "montage -:source_drive 1"]}})
        self.assertEqual(c.ecarts_profil(l, d, "base"), [])

    def test_bras_remis_a_zero_et_atteinte_d_un_autre_bras(self):
        l = ligne(K("retrait-coupure%40database.after"), atteinte="- 1 - -")
        zero = ecrire(self.tmp / "z", {"1-action": {"issue": ["bras_atteint 0"]}})
        autre = ecrire(self.tmp / "o", {"1-action": {"issue": ["bras_atteint 1", "bras_crochet journal.after 1"]}})
        bon = ecrire(self.tmp / "b", {"1-action": {"issue": ["bras_atteint 1", "bras_crochet database.after 1"]}})
        self.assertTrue(c.ecarts_profil(l, zero, "base"))
        self.assertTrue(c.ecarts_profil(l, autre, "base"))
        self.assertEqual(c.ecarts_profil(l, bon, "base"), [])

    def test_montage_supprime_au_mauvais_role_a_la_mauvaise_phase(self):
        l = ligne("entrelacement-x", roles="A,B", montages="`1:A:coupure.journal.before=1`")
        commun = ["bras_atteint 0", "mode A sans", "mode B sans", "resultat A retour Int(1)", "resultat B retour Int(1)"]
        def d(nom, m1, m2=()):
            return ecrire(self.tmp / nom, {"1-action": {"issue": commun + list(m1)}, "2-reprise": {"issue": list(m2)}})
        self.assertEqual(c.ecarts_profil(l, d("ok", ["montage A:coupure.journal.before 1"]), "base"), [])
        self.assertTrue(c.ecarts_profil(l, d("sup", []), "base"))
        self.assertTrue(c.ecarts_profil(l, d("role", ["montage B:coupure.journal.before 1"]), "base"))
        self.assertTrue(c.ecarts_profil(l, d("phase", [], ["montage A:coupure.journal.before 1"]), "base"))

    def test_mode_attendu_perdu_meme_paire_memes_sorties(self):
        l = ligne("contexte-drive-nominal", paire="drive-nominal", mode_tete="contexte")
        sans = ecrire(self.tmp / "s", {"1-action": {"issue": ["bras_atteint 0", "mode - sans"]}})
        ctx = ecrire(self.tmp / "c", {"1-action": {"issue": ["bras_atteint 0", "mode - contexte"]}})
        self.assertTrue(c.ecarts_profil(l, sans, "tete"))
        self.assertEqual(c.ecarts_profil(l, ctx, "tete"), [])

    def test_profil_de_journal_change_des_deux_cotes(self):
        l = ligne("journal-v2-nominal", journal0="v=2 kind=insertion stage=prepared")
        v3 = ecrire(self.tmp / "v3", {"0-avant": {"fichiers": {
            "page-shift.json": b'{"version": 3, "kind": "insertion", "stage": "prepared"}'}}})
        self.assertTrue(c.ecarts_profil(l, v3, "base"))

    def test_pdf_temporaire_laisse(self):
        d = ecrire(self.tmp / "t", {"1-action": {"temporaires": ["PageEdit-00000000-0000-0000-0000-000000000000"]}})
        self.assertTrue(any("PageEdit" in x for x in c.ecarts_profil(ligne(), d, "tete")))

    def test_temporaires_preexistants_et_residu_non_prevu(self):
        """r8.1 point 2 : préexistant modifié ou disparu = écart ; résidu admis seulement pour le bras atteint."""
        base = ["erreur aucune", "message aucun", "analyses_lancees 0", "cause aucune", "ouvert aucun"]
        for nom in ("modifies", "disparus"):
            d = ecrire(self.tmp / nom, {"1-action": {"issue": base + [f"temporaires_preexistants_{nom} 1"]}})
            self.assertTrue(any(nom in x for x in c.ecarts_profil(ligne(), d, "tete")))
        u = "PageEdit-00000000-0000-0000-0000-000000000000"
        prevu = ligne(K("retrait-panne4%40pdf_temporaire.retrait"))
        non_atteint = ecrire(self.tmp / "na", {"1-action": {"issue": base + ["bras_atteint 0"], "temporaires": [u]}})
        self.assertTrue(any("PageEdit" in x for x in c.ecarts_profil(prevu, non_atteint, "tete")))
        def serie(nom, extra=(), change=False):
            d = ecrire(self.tmp / nom, {"1-action": {"issue": base + ["bras_atteint 1"]}})
            for i, ph in enumerate(PHASES[1:]):
                f = d / ph / "temporaires" / u / "merged.pdf"
                f.parent.mkdir(parents=True)
                f.write_bytes(b"pdf" + (str(i).encode() if change else b""))
                for x in extra:
                    (d / ph / "temporaires" / x).parent.mkdir(parents=True, exist_ok=True)
                    (d / ph / "temporaires" / x).write_bytes(b"x")
            return [x for x in c.ecarts_profil(prevu, d, "tete") if "résidu" in x or "PageEdit" in x]
        self.assertEqual(serie("porte"), [], "résidu porté aux reprises")
        self.assertTrue(serie("plus", [u + "/autre.bin"]), "fichier supplémentaire")
        self.assertTrue(serie("deux", ["PageEdit-11111111-1111-1111-1111-111111111111/merged.pdf"]), "second dossier")
        self.assertTrue(serie("change", change=True), "résidu modifié aux reprises")
        # Passage 7, constat 4 : disparition aux reprises (même symétrique) = écart.
        d = ecrire(self.tmp / "disparu", {"1-action": {"issue": base + ["bras_atteint 1"]}})
        f = d / "1-action" / "temporaires" / u / "merged.pdf"
        f.parent.mkdir(parents=True)
        f.write_bytes(b"pdf")
        self.assertTrue([x for x in c.ecarts_profil(prevu, d, "tete") if "résidu" in x], "résidu disparu")
        self.assertEqual(len(c.RESIDU_ADMIS), 4)
        ajout = ligne(K("ajout-panne4%40pdf_temporaire.retrait"))
        d = ecrire(self.tmp / "ajout", {"1-action": {"issue": base + ["bras_atteint 1"], "temporaires": [u]}})
        self.assertTrue(any("PageEdit" in x for x in c.ecarts_profil(ajout, d, "tete")), "clé hors des quatre")

    def test_resultat_par_appel_une_entree_par_role(self):
        l = ligne("entrelacement-x", roles="A,B")
        un = ecrire(self.tmp / "u", {"1-action": {"issue": ["bras_atteint 0", "mode A sans", "mode B sans",
                                                            "resultat A retour Int(1)"]}})
        self.assertTrue(c.ecarts_profil(l, un, "base"))

    def test_harnais_fatal_sans_adaptateur_en_contexte(self):
        harnais = (c.DEPOT / c.ESSAIS / "PageShiftBaseEffectsTests.swift").read_text(encoding="utf-8")
        self.assertEqual(harnais.count('fatalError("mode contexte sans EffectsHeadProbe")'), 2)


class E3(Base):
    """P1.6, P1.11 c : flux ordonné, table des retraits dans les deux sens."""

    def ref(self, cle, phases_e3: dict) -> dict:
        return {cle: {p: {"issue": [], "e3": phases_e3.get(p, [])} for p in PHASES}}

    def tete(self, phases_e3: dict) -> Path:
        return ecrire(self.tmp / f"t{len(list(self.tmp.iterdir()))}", {p: {"e3": e} for p, e in phases_e3.items()})

    def test_regle_des_retraits_exces_et_oublis(self):
        # Excès (doivent rester) : repli de retrait du marqueur ; `block` sans journal ; brouillons d'un ajout ;
        # « Remplacement suspendu » en mode sans.
        self.assertEqual(c.retraits("drive-journal-after-retrait-refuse", 1, [REPLI_R], False), [])
        self.assertEqual(c.retraits("reprise-sans-journal-synchro-levee", 1, [BLOC], False), [])
        self.assertEqual(c.retraits(K("ajout-panne259%40brouillons.lecture"), 1, [REPLI_B], False), [])
        self.assertEqual(c.retraits("drive-pdf-absent-nominal", 1, [SUSP], False), [])
        # Oublis (doivent être retirés).
        self.assertEqual(c.retraits(K("retrait-coupure%40database.after"), 1, [BLOC], False), [0])
        self.assertEqual(c.retraits("contexte-drive-pdf-absent-nominal", 1, [SUSP], False), [0])
        self.assertEqual(c.retraits("reprise-repetee-refus", 3, [BLOC], True), [0])
        self.assertEqual(c.retraits(K("retrait-panne259%40brouillons.lecture"), 1, [REPLI_B], False), [0])
        self.assertEqual(c.retraits("reprise-synchronisation-levee-nominal", 1, [BLOC], True), [0])

    def test_flux_de_tete_contre_le_releve(self):
        l = ligne("contexte-entrelacement-x", paire="entrelacement-x", roles="A,B", mode_tete="contexte")
        ref = self.ref("entrelacement-x", {p: [BLOC, REPLI_R] for p in PHASES[1:]})
        table = {("contexte-entrelacement-x", "1-action"): [("-", 0)]}
        bon = self.tete({p: [REPLI_R] for p in PHASES[1:]})
        self.assertEqual(c.ecarts_e3_tete(l, bon, ref, table), [])
        self.assertTrue(c.ecarts_e3_tete(l, self.tete({p: [BLOC] for p in PHASES[1:]}), ref, table),
                        "mauvais doublon retiré")
        self.assertTrue(c.ecarts_e3_tete(l, self.tete({p: [REPLI_R, REPLI_R] for p in PHASES[1:]}), ref, table),
                        "multiplicité")
        ref2 = self.ref("entrelacement-x", {p: [REPLI_B, REPLI_R] for p in PHASES[1:]})
        self.assertTrue(c.ecarts_e3_tete(l, self.tete({p: [REPLI_R, REPLI_B] for p in PHASES[1:]}), ref2, {}),
                        "permutation")
        perdue = self.tete({"1-action": [REPLI_R], "2-reprise": [], "3-reprise": []})
        self.assertTrue(c.ecarts_e3_tete(l, perdue, ref, table), "ligne retirée entre phases")
        self.assertTrue(c.ecarts_e3_tete(l, bon, ref, {}), "faux retrait hors racine")

    def test_reference_de_l_autre_role_et_zone(self):
        l = ligne("x")
        ref = self.ref("x", {p: [REPLI_R] for p in PHASES[1:]})
        autre = self.tete({p: [REPLI_R.replace("ref=document-harnais", "ref=document-b")] for p in PHASES[1:]})
        zone = self.tete({p: [REPLI_R.replace("zone=pages", "zone=drive")] for p in PHASES[1:]})
        self.assertTrue(c.ecarts_e3_tete(l, autre, ref, {}))
        self.assertTrue(c.ecarts_e3_tete(l, zone, ref, {}))

    def test_appel_de_l_autre_role(self):
        """r8.1 point 1 : même ligne, même référence, attribuée à l'autre appel → écart ; ligne sans champ → hors
        format."""
        l = ligne("contexte-entrelacement-x", paire="entrelacement-x", roles="A,B", mode_tete="contexte")
        a = REPLI_R.replace("appel=-", "appel=A")
        ref = self.ref("entrelacement-x", {p: [a] for p in PHASES[1:]})
        self.assertEqual(c.ecarts_e3_tete(l, self.tete({p: [a] for p in PHASES[1:]}), ref, {}), [])
        b = self.tete({p: [a.replace("appel=A", "appel=B")] for p in PHASES[1:]})
        self.assertTrue(c.ecarts_e3_tete(l, b, ref, {}))
        self.assertIsNone(c.E3_REPLI.match(a.removeprefix("appel=A ")))

    def test_retrait_par_sous_flux_d_appel_et_anonyme(self):
        """r8.1 point 1 : la position désigne le sous-flux de l'appel ; occurrence à retirer sans appel d'une clé à
        rôles = écart."""
        ba, bb = BLOC.replace("appel=-", "appel=A"), BLOC.replace("appel=-", "appel=B")
        self.assertEqual(c.sous_flux([ba, bb, ba], [0, 1, 2]), [("A", 0), ("B", 0), ("A", 1)])
        l = ligne("contexte-entrelacement-x", paire="entrelacement-x", roles="A,B", mode_tete="contexte")
        ref = self.ref("entrelacement-x", {p: [ba, bb] for p in PHASES[1:]})
        table = {("contexte-entrelacement-x", "1-action"): [("B", 0)]}
        self.assertEqual(c.ecarts_e3_tete(l, self.tete({p: [ba] for p in PHASES[1:]}), ref, table), [])
        self.assertTrue(c.ecarts_e3_tete(l, self.tete({p: [bb] for p in PHASES[1:]}), ref, table),
                        "occurrence de l'autre appel retirée")
        d = ecrire(self.tmp / "anonyme", {"1-action": {"e3": [BLOC]}})
        self.assertTrue(c.ecarts_retraits_anonymes(l, d))
        self.assertEqual(c.ecarts_retraits_anonymes(l, ecrire(self.tmp / "nomme", {"1-action": {"e3": [bb]}})), [])
        self.assertEqual(c.ecarts_retraits_anonymes(ligne(K("retrait-coupure%40database.after")), d), [])


class ArobaseEncode(unittest.TestCase):
    """Garde-fou anti-fuite (NOxygen59, 09/12/2026) : `@` écrit `%40` dans les trois fichiers `scripts/*_l10.txt`,
    décodé à la lecture ; un `@` brut ou un `%40` déjà dans le texte à écrire arrête."""

    def setUp(self):
        self.f = Path(tempfile.mkdtemp(prefix="comparer-arobase-")) / "x_l10.txt"

    def test_aller_retour_exact(self):
        texte = K("A\t`a%40journal.after`\tm%4\n")
        c.ecrire_l10(self.f, texte)
        self.assertNotIn("@", self.f.read_text(encoding="utf-8"))
        self.assertEqual(c.lire_l10(self.f), texte)

    def test_arobase_brut_refuse(self):
        self.f.write_text(K("`a%40journal.after`\n"), encoding="utf-8")
        with self.assertRaises(c.Panne):
            c.lire_l10(self.f)

    def test_encodage_ambigu_refuse(self):
        with self.assertRaises(c.Panne):
            c.ecrire_l10(self.f, "a%40b\n")

    def test_fichiers_versionnes_encodes(self):
        for f in (c.INVENTAIRE, c.OBLIGATIONS, c.REFERENCE):
            self.assertNotIn("@", f.read_text(encoding="utf-8"), f.name)
            self.assertIn("@", c.lire_l10(f), f.name)


class Temps1(Base):
    """P1.11 : relevé de base contre l'annexe ; lecture des cellules de l'inventaire versionné."""

    def test_lecture_des_cellules_de_l_inventaire(self):
        _, inventaire = c.lire_tsv(c.INVENTAIRE)
        self.assertEqual(len(inventaire), 743)
        for l in inventaire:
            if l.section != "T":
                c.lire_resultat(l.resultat)

    def test_e3_en_multiensemble_et_message(self):
        repli = "appel=- repli zone=pages niveau=erreur etape=s issue=repli cause=C ref=document-harnais"
        l = ligne("journal-x", resultat="`2` : erreur `aucune` cause `aucune` message « M » ; E3 base + « ligne X » / "
                                        "« repli s repli cause=C »")
        bon = ecrire(self.tmp / "b", {
            "2-reprise": {"issue": ["erreur aucune", "message M", "cause aucune"],
                          "e3": [repli, "appel=- ligne zone=pages niveau=erreur X"]},
            "3-reprise": {"issue": ["erreur aucune", "message aucun", "cause aucune"],
                          "e3": [repli, "appel=- ligne zone=pages niveau=erreur X"]}})
        self.assertEqual(c.ecarts_temps1(l, bon), [])
        faux = ecrire(self.tmp / "f", {"2-reprise": {"issue": ["erreur aucune", "message M", "cause aucune"],
                                                     "e3": ["appel=- ligne zone=pages niveau=erreur X"]}})
        self.assertTrue(c.ecarts_temps1(l, faux))


class LiensEtNormalisation(Base):
    """r8.1 point 5 : lien à chaque composant ; dates SQL par liste fermée ; racine ancrée au début ; journal non
    JSON."""

    def test_lien_de_phase_et_de_meta_donnees(self):
        serie = self.tmp / "base"
        ecrire(serie / "retrait-nominal", {})
        self.assertEqual(c.ecarts_liens(serie), [])
        ecrire(self.tmp / "ailleurs", {})
        (serie / "retrait-nominal" / "2-reprise").rename(self.tmp / "vrai-2")
        os.symlink(self.tmp / "ailleurs" / "2-reprise", serie / "retrait-nominal" / "2-reprise")
        self.assertTrue(any("lien 2-reprise" in x for x in c.ecarts_liens(serie)))
        f = serie / "retrait-nominal" / "1-action" / "issue.txt"
        f.rename(self.tmp / "issue-vraie.txt")
        os.symlink(self.tmp / "issue-vraie.txt", f)
        self.assertTrue(any("lien issue.txt" in x for x in c.ecarts_liens(serie)))

    def test_dates_sql_par_liste_fermee(self):
        def base(nom, quand, ailleurs, flottant):
            f = self.tmp / f"{nom}.sqlite"
            con = sqlite3.connect(f)
            con.execute("CREATE TABLE document (importedAt TEXT, title TEXT, x REAL)")
            con.execute("INSERT INTO document VALUES (?, ?, ?)", (quand, ailleurs, flottant))
            con.commit()
            con.close()
            return {"1-action": {"fichiers": {"kyokasho.sqlite": f.read_bytes()}}}
        a = base("a", "2026-12-09 01:00:00.000", "t", 1.5)
        self.assertFalse(self.differe(a, base("b", "2026-12-09 02:00:00.000", "t", 1.5)), "colonne listée")
        self.assertTrue(self.differe(base("c", "2026-12-09 01:00:00.000", "2026-12-09 01:00:00.000", 1.5),
                                     base("d", "2026-12-09 01:00:00.000", "2026-12-09 02:00:00.000", 1.5)),
                        "colonne non listée : date littérale")
        self.assertTrue(self.differe(base("e", "2026-12-09 01:00:00.000", "t", 7e8),
                                     base("f", "2026-12-09 01:00:00.000", "t", 8e8)), "plus de plage de flottants")

    def test_dates_de_purge_et_de_copie_de_ligne(self):
        """Comparaison intégrale (09/12) : `pageEdit.purgedAt` listée ; dans `pageEditRow.rowJSON`, seul un champ dont
        la paire `(tableName, champ)` est listée est neutralisé."""
        def base(nom, purge, table, champ, quand):
            f = self.tmp / f"{nom}.sqlite"
            con = sqlite3.connect(f)
            con.execute("CREATE TABLE pageEdit (id TEXT, purgedAt TEXT)")
            con.execute("CREATE TABLE pageEditRow (editId TEXT, tableName TEXT, rowJSON BLOB)")
            con.execute("INSERT INTO pageEdit VALUES ('e', ?)", (purge,))
            ligne = '{"%s": {"text": {"_0": "%s"}}, "pageIndex": {"integer": {"_0": 0}}}' % (champ, quand)
            con.execute("INSERT INTO pageEditRow VALUES ('e', ?, ?)", (table, ligne.encode()))
            con.commit()
            con.close()
            return {"1-action": {"fichiers": {"kyokasho.sqlite": f.read_bytes()}}}
        t1, t2 = "2026-12-09 01:00:00.001", "2026-12-09 02:00:00.002"
        self.assertFalse(self.differe(base("a", t1, "bookmark", "createdAt", t1),
                                      base("b", t2, "bookmark", "createdAt", t2)), "purgedAt et copie listées")
        self.assertTrue(self.differe(base("c", t1, "bookmark", "title", t1),
                                     base("d", t1, "bookmark", "title", t2)), "champ non listé : date littérale")
        self.assertTrue(self.differe(base("e", t1, "pageIdentity", "createdAt", t1),
                                     base("f", t1, "pageIdentity", "createdAt", t2)), "table non listée : littérale")
        self.assertTrue(self.differe(base("g", t1, "bookmark", "createdAt", t1),
                                     base("h", t1, "bookmark", "createdAt", "<date>")),
                        "passage 16 : date normalisée distincte du texte littéral « <date> »")
        def brute(nom, ligne):
            f = self.tmp / f"{nom}.sqlite"
            con = sqlite3.connect(f)
            con.execute("CREATE TABLE pageEditRow (editId TEXT, tableName TEXT, rowJSON BLOB)")
            con.execute("INSERT INTO pageEditRow VALUES ('e', 'bookmark', ?)", (ligne.encode(),))
            con.commit()
            con.close()
            return {"1-action": {"fichiers": {"kyokasho.sqlite": f.read_bytes()}}}
        date = '{"createdAt": {"text": {"_0": "%s"}}}' % t1
        for nom, autre in (("i", '{"createdAt": "⟨date normalisée⟩"}'), ("j", '{"createdAt": "<date>"}'),
                           ("k", '{"createdAt": {"text": {"_0": "<date>"}}}'),
                           ("l", '{"ligne": {"createdAt": {"text": {"_0": "<date>"}}}, "dates_normalisees": ["createdAt"]}')):
            self.assertTrue(self.differe(brute("d" + nom, date), brute("e" + nom, autre)),
                            f"passage 17 : cellule mal formée ou imitation ({nom}) distincte d'une date")
        self.assertTrue(self.differe(brute("m", '{"createdAt": {"text": {"_0": "%s", "x": 1}}}' % t1),
                                     brute("n", '{"createdAt": {"text": {"_0": "%s", "x": 2}}}' % t2)),
                        "passage 17 : autres membres de la cellule datée conservés")
        # Passage 18 : décodage sans perte, sinon copie opaque.
        self.assertTrue(self.differe(brute("q", '{"createdAt": {"text": {"_0": "%s", "x": 1, "x": 2}}}' % t1),
                                     brute("r", '{"createdAt": {"text": {"_0": "%s", "x": 2}}}' % t1)), "clé doublée")
        self.assertTrue(self.differe(brute("s", '{"v": {"real": {"_0": 0.10000000000000000001}}}'),
                                     brute("t", '{"v": {"real": {"_0": 0.1}}}')), "décimal arrondi")
        def blob(nom, octets):
            f = self.tmp / f"{nom}.sqlite"
            con = sqlite3.connect(f)
            con.execute("CREATE TABLE pageEditRow (editId TEXT, tableName TEXT, rowJSON BLOB)")
            con.execute("INSERT INTO pageEditRow VALUES ('e', 'bookmark', ?)", (octets,))
            con.commit()
            con.close()
            return {"1-action": {"fichiers": {"kyokasho.sqlite": f.read_bytes()}}}
        import base64
        x = base64.b64decode("a" * 64)  # non UTF-8, base64 = 64 « a »
        self.assertFalse(self.differe(blob("u", x), blob("v", x)), "BLOB identique : égal")
        self.assertEqual(c.scenario(ecrire(self.tmp / "w", blob("w0", x)))[1], [], "aucune empreinte inventée")
        self.assertTrue(self.differe(blob("x", x), blob("y", x + b"\xff")), "BLOB différent")
        self.assertFalse(self.differe(brute("o", '{"createdAt": {"text": {"_0": "%s", "x": 1}}}' % t1),
                                      brute("p", '{"createdAt": {"text": {"_0": "%s", "x": 1}}}' % t2)))

    def test_ouvert_releve_par_identite_du_pdf(self):
        """Comparaison intégrale (09/12) : `ouvert <sha256>` relevé par l'identité de son porteur (PDF hors `PDF_META`)."""
        import hashlib
        def serie(nom, pdf):
            sha = hashlib.sha256(pdf).hexdigest()
            d = ecrire(self.tmp / nom, {"1-action": {"fichiers": {"drive.pdf": pdf}, "issue": [
                "erreur aucune", "message aucun", "analyses_lancees 0", "cause aucune", f"ouvert {sha}"]}})
            return [x for x in c.issue_relevee(d, "1-action") if x.startswith("ouvert")]
        a = serie("pa", b"%PDF-1.3\n1 0 obj << /P (page) >> endobj /CreationDate (D:20261208190820Z00'00') /ID [<65e6>]\nstartxref\n9\n%%EOF\n")
        b = serie("pb", b"%PDF-1.3\n1 0 obj << /P (page) >> endobj /CreationDate (D:20261209023515Z00'00') /ID [<12b4>]\nstartxref\n9\n%%EOF\n")
        self.assertEqual(a, b, "seules les métadonnées horodatées diffèrent")
        self.assertTrue(a[0].startswith("ouvert pdf-"))
        z = serie("pc", b"%PDF-1.3\n1 0 obj << /P (autre page) >> endobj /CreationDate (D:20261208190820Z00'00') /ID [<65e6>]\nstartxref\n9\n%%EOF\n")
        self.assertNotEqual(a, z, "contenu différent")
        # Passage 16 : sans PDF porteur (nom déclaré, ou autre fichier), l'empreinte reste brute.
        def declaree(nom, sha, fichiers):
            d = ecrire(self.tmp / nom, {"1-action": {"fichiers": fichiers, "issue": [
                "erreur aucune", "message aucun", "analyses_lancees 0", "cause aucune", f"ouvert {sha}"]}})
            (d / "1-action" / "empreintes.txt").write_text(f"document {sha}\n", encoding="utf-8")
            return [x for x in c.issue_relevee(d, "1-action") if x.startswith("ouvert")]
        s1, s2 = "1" * 64, "2" * 64
        self.assertEqual(declaree("da", s1, {}), [f"ouvert {s1}"], "nom déclaré sans PDF : brut")
        self.assertNotEqual(declaree("db", s1, {}), declaree("dc", s2, {}))
        t = b"texte 2026-12-09T01:00:00"
        self.assertEqual(declaree("dd", hashlib.sha256(t).hexdigest(), {"note.txt": t}),
                         [f"ouvert {hashlib.sha256(t).hexdigest()}"], "porteur non PDF : brut")
        # Passage 17 : un texte nommé `.pdf` n'est pas un porteur PDF (contenu, pas extension).
        ta, tb = b"texte /CreationDate (A)", b"texte /CreationDate (B)"
        xa = declaree("de", hashlib.sha256(ta).hexdigest(), {"note.pdf": ta})
        xb = declaree("df", hashlib.sha256(tb).hexdigest(), {"note.pdf": tb})
        self.assertEqual(xa, [f"ouvert {hashlib.sha256(ta).hexdigest()}"], "texte .pdf : brut")
        self.assertNotEqual(xa, xb)
        # Passage 18 : faux porteur muni des marqueurs, mais sans structure PDF → brut.
        fa, fb = b"%PDF-texte /CreationDate (A)\n%%EOF\n", b"%PDF-texte /CreationDate (B)\n%%EOF\n"
        ya = declaree("dg", hashlib.sha256(fa).hexdigest(), {"note.txt": fa})
        yb = declaree("dh", hashlib.sha256(fb).hexdigest(), {"note.txt": fb})
        self.assertEqual(ya, [f"ouvert {hashlib.sha256(fa).hexdigest()}"])
        self.assertNotEqual(ya, yb)

    def test_racine_ancree_au_debut(self):
        def journal(chemin):
            return {"1-action": {"fichiers": {"page-shift.json": ('{"sourcePath": "%s"}' % chemin).encode()}}}
        a = self.etats(journal("/var/folders/x/page-shift-test-a/drive.pdf"), "a")[1]
        b = self.etats(journal("/autre/var/folders/x/page-shift-test-b/drive.pdf"), "b")[1]
        self.assertNotEqual(a, b, "racine précédée d'un composant : littéral")
        m = c.motif_racine("/var/folders/x/r")
        self.assertIsNone(m.search("/z/var/folders/x/r/f"))
        self.assertIsNotNone(m.search('"file:///var/folders/x/r/f"'))

    def test_racine_ancree_a_la_valeur_json(self):
        """Passage 7, constat 6 : racine au milieu d'une valeur, ou suivie d'un espace : littérale."""
        def journal(v):
            return {"1-action": {"fichiers": {"page-shift.json": ('{"note": "%s"}' % v).encode()}}}
        a = self.etats(journal("texte: /var/folders/x/page-shift-test-a/drive.pdf"), "a")[1]
        b = self.etats(journal("texte: /var/folders/x/page-shift-test-b/drive.pdf"), "b")[1]
        self.assertNotEqual(a, b, "racine au milieu d'une valeur : littérale")
        a = self.etats(journal("/var/folders/x/page-shift-test-a autre"), "a2")[1]
        b = self.etats(journal("/var/folders/x/page-shift-test-b autre"), "b2")[1]
        self.assertNotEqual(a, b, "racine suivie d'un espace : littérale")

    def test_jeton_non_json_egal_a_la_racine_litteral(self):
        """Passage 8, constat 5 a : en non JSON, la racine suivie d'un blanc reste littérale."""
        def journal(v):
            return {"1-action": {"fichiers": {"page-shift.json": f"illisible {v} fin".encode()}}}
        a = self.etats(journal("/var/folders/x/page-shift-test-a autre"), "a")[1]
        b = self.etats(journal("/var/folders/x/page-shift-test-b autre"), "b")[1]
        self.assertNotEqual(a, b)

    def test_conservation_par_serie(self):
        """Passage 8, constat 5 b : journal du refus répété conservé à l'identique dans chaque série."""
        l = ligne("reprise-repetee-refus")
        bon = ecrire(self.tmp / "bon", {p: {"fichiers": {"page-shift.json": b"J"}} for p in PHASES})
        self.assertFalse([x for x in c.ecarts_profil(l, bon, "tete") if "conservé" in x])
        faux = ecrire(self.tmp / "faux", {p: {"fichiers": {"page-shift.json": b"J" + p.encode()}} for p in PHASES})
        self.assertTrue([x for x in c.ecarts_profil(l, faux, "tete") if "conservé" in x])

    def test_lien_de_scenarios_refuse_avant_lecture(self):
        """Passage 8, constat 3 : `scenarios-*.txt` lié refusé avant lecture ; branche liée jamais énumérée."""
        serie = self.tmp / "base"
        ecrire(serie / "retrait-nominal", {})
        (self.tmp / "vrai.txt").write_text("retrait-nominal", encoding="utf-8")
        os.symlink(self.tmp / "vrai.txt", serie / "scenarios-sans.txt")
        with self.assertRaises(c.Panne):
            c.ecarts_enumeration(serie, {"retrait-nominal"}, ("sans",))

    def test_valeur_hors_racine_jamais_filtree(self):
        """Passage 9, constat 3 : chemin relatif contenant la racine (non JSON) et texte JSON avec un chemin extérieur :
        littéraux, même s'ils ne diffèrent que par une date."""
        def nj(v):
            return {"1-action": {"fichiers": {"page-shift.json": f"illisible {v} fin".encode()}}}
        def js(v):
            return {"1-action": {"fichiers": {"page-shift.json": ('{"note": "%s"}' % v).encode()}}}
        for f, nom in ((nj, "nj"), (js, "js")):
            a = self.etats(f("relatif/var/folders/x/page-shift-test-a/2026-12-09T01:00:00/drive.pdf"), nom + "a")[1]
            b = self.etats(f("relatif/var/folders/x/page-shift-test-b/2026-12-09T02:00:00/drive.pdf"), nom + "b")[1]
            self.assertNotEqual(a, b, nom)
        a = self.etats(js("texte: /ailleurs/2026-12-09T01:00:00/drive.pdf"), "ta")[1]
        b = self.etats(js("texte: /ailleurs/2026-12-09T02:00:00/drive.pdf"), "tb")[1]
        self.assertNotEqual(a, b)

    def test_chemin_apres_guillemet_et_racine_entiere(self):
        """Passage 10, constat 2 : chemin extérieur après un guillemet (non JSON) littéral ; journal non JSON égal à la
        racine entière projeté."""
        def nj(v):
            return {"1-action": {"fichiers": {"page-shift.json": v.encode()}}}
        a = self.etats(nj('source:"/ailleurs/2026-12-09T01:00:00/drive.pdf"'), "ga")[1]
        b = self.etats(nj('source:"/ailleurs/2026-12-09T02:00:00/drive.pdf"'), "gb")[1]
        self.assertNotEqual(a, b)
        a = self.etats(nj("/var/folders/x/page-shift-test-ra"), "ra")[1]
        b = self.etats(nj("/var/folders/x/page-shift-test-rb"), "rb")[1]
        self.assertEqual(a, b, "valeur entière égale à la racine : projetée")

    def test_journal_non_json_valeur_entiere(self):
        """Passage 11, constat 1 : un journal non JSON est une seule valeur. Hors ancrage au début, littéral en bloc :
        un blanc dans un chemin extérieur ne fait pas filtrer la date qui suit ; `source:"<racine>"` reste littéral."""
        def nj(v):
            return {"1-action": {"fichiers": {"page-shift.json": v.encode()}}}
        a = self.etats(nj('source:"/ailleurs/Mon livre 2026-12-09T01:00:00.pdf"'), "ea")[1]
        b = self.etats(nj('source:"/ailleurs/Mon livre 2026-12-09T02:00:00.pdf"'), "eb")[1]
        self.assertNotEqual(a, b, "blanc dans la valeur : tout reste littéral")
        a = self.etats(nj('source:"/var/folders/x/page-shift-test-sa"'), "sa")[1]
        b = self.etats(nj('source:"/var/folders/x/page-shift-test-sb"'), "sb")[1]
        self.assertNotEqual(a, b, "texte non JSON qui ne commence pas par la racine : littéral")
        a = self.etats(nj("/var/folders/x/page-shift-test-pa/doc a.pdf"), "pa")[1]
        b = self.etats(nj("/var/folders/x/page-shift-test-pb/doc a.pdf"), "pb")[1]
        self.assertEqual(a, b, "texte entier qui commence par racine + / : projeté")

    def test_racine_repetee_dans_valeur_ancree_litterale(self):
        """Passages 12 et 13, constat 1 : dans une valeur ancrée (non JSON **et** champ JSON), seul le préfixe du début est
        projeté ; la racine répétée plus loin reste littérale (deux exécutions distinctes → écart)."""
        def nj(v):
            return {"1-action": {"fichiers": {"page-shift.json": v.encode()}}}
        def js(v):
            return {"1-action": {"fichiers": {"page-shift.json": ('{"source": "%s"}' % v).encode()}}}
        r = "/var/folders/x/page-shift-test-"
        for f, nom in ((nj, "nj"), (js, "js")):
            a = self.etats(f(f"{r}{nom}a/nom tag={r}{nom}a/fin.pdf"), nom + "a")[1]
            b = self.etats(f(f"{r}{nom}b/nom tag={r}{nom}b/fin.pdf"), nom + "b")[1]
            self.assertNotEqual(a, b, nom + " : racine répétée plus loin, littérale")
            a = self.etats(f(f"{r}{nom}c/nom tag=/ailleurs/fin.pdf"), nom + "c")[1]
            b = self.etats(f(f"{r}{nom}d/nom tag=/ailleurs/fin.pdf"), nom + "d")[1]
            self.assertEqual(a, b, nom + " : préfixe seul projeté, même suffixe")
            # Passage 13, constat 1 : le reste est rendu à l'identique, sans marqueur ajouté.
            a = self.etats(f(f"{r}{nom}e/ailleurs{r}{nom}e/fin.pdf"), nom + "e")[1]
            b = self.etats(f(f"{r}{nom}f/ailleurs{r}{nom}e/fin.pdf"), nom + "f")[1]
            self.assertEqual(a, b, nom + " : même suffixe, protégé d'un seul côté")
            a = self.etats(f(f"{r}{nom}g/ailleurs{r}{nom}g/fin.pdf"), nom + "g")[1]
            b = self.etats(f(f"{r}{nom}h/ailleurslit:{r}{nom}g/fin.pdf"), nom + "h")[1]
            self.assertNotEqual(a, b, nom + " : suffixes différents, même avec « lit: »")
            u = "0f8b6c1e-3c1a-4b8e-9a52-6a4c2d7e9b10"
            a = self.etats(f(f"{r}{nom}i/ailleurs{r}{nom}i/{u}.pdf"), nom + "i")[1]
            b = self.etats(f(f"{r}{nom}j/ailleurs{r}{nom}i/{u}.pdf"), nom + "j")[1]
            self.assertEqual(a, b, nom + " : étiquette d'UUID indépendante du masquage")
            # Passage 14 : racines au format du harnais (`page-shift-test-<UUID>`), UUID dans le fragment masqué.
            ua, ub = "0F8B6C1E-3C1A-4B8E-9A52-6A4C2D7E9B10", "1F8B6C1E-3C1A-4B8E-9A52-6A4C2D7E9B10"
            a = self.etats(f(f"{r}{ua}/ailleurs{r}{ua}/fin.pdf"), ua)[1]
            b = self.etats(f(f"{r}{ub}/ailleurs{r}{ua}/fin.pdf"), ub)[1]
            self.assertEqual(a, b, nom + " : racine UUID, même suffixe protégé d'un seul côté")
            uc = "2F8B6C1E-3C1A-4B8E-9A52-6A4C2D7E9B10"
            b = self.etats(f(f"{r}{uc}/ailleurs{r}{ua}/autre.pdf"), uc)[1]
            self.assertNotEqual(a, b, nom + " : racine UUID, suffixes différents")

    def test_main_sortie_liee_jamais_sondee(self):
        """Passage 11, constat 2 : voie de génération (`main --sortie <lien>`) : refus sans aucun `exists`/`iterdir`
        sur le lien (échouerait avec l'ancien ordre, même refusé ensuite)."""
        import sys
        from unittest import mock
        cible = self.tmp / "cible"
        cible.mkdir()
        (cible / "x").write_text("x")
        lien = (self.tmp / "lien").absolute()
        os.symlink(cible, lien)
        vrai_exists, vrai_iterdir = Path.exists, Path.iterdir
        sondes = []
        def exists(p, *a, **k):
            if Path(p).absolute() == lien:
                sondes.append("exists")
            return vrai_exists(p, *a, **k)
        def iterdir(p):
            if Path(p).absolute() == lien:
                sondes.append("iterdir")
            return vrai_iterdir(p)
        with mock.patch.object(sys, "argv", ["comparer", "--sortie", str(lien)]), \
             mock.patch.object(Path, "exists", exists), mock.patch.object(Path, "iterdir", iterdir):
            self.assertEqual(c.main(), 2)
        self.assertEqual(sondes, [])
        self.assertEqual(sorted(x.name for x in cible.iterdir()), ["x"])

    def test_sortie_liee_refusee_sans_suivi(self):
        """Passage 10, constat 1 : `jouer` teste le lien avant `exists` (cible vide jamais énumérée ni écrite)."""
        cible = self.tmp / "cible"
        cible.mkdir()
        os.symlink(cible, self.tmp / "lien")
        with self.assertRaises(c.Panne):
            c.jouer(self.tmp, self.tmp / "lien", "h", None)
        self.assertEqual(list(cible.iterdir()), [])

    def test_sous_arbre_mal_type_ou_illisible(self):
        """Passage 9, constat 2 : `temporaires` présent mais pas un dossier, ou sous-dossier illisible : défaut."""
        f = self.tmp / "temporaires"
        f.write_text("x")
        self.assertTrue(c.entrees(f)[1])
        d = self.tmp / "racine" / "fermé"
        d.mkdir(parents=True)
        (d / "x").write_text("x")
        os.chmod(d, 0)
        try:
            self.assertTrue([x for x in c.entrees(self.tmp / "racine")[1] if "énumération" in x])
        finally:
            os.chmod(d, 0o755)

    def test_sortie_de_generation_non_neuve_refusee(self):
        """Passage 9, constat 1 : côté existant ou journal lié refusé avant toute écriture."""
        (self.tmp / "base").mkdir()
        with self.assertRaises(c.Panne):
            c.jouer(self.tmp, self.tmp / "base", "h", None)
        os.symlink(self.tmp / "ailleurs.log", self.tmp / "tete.log")
        with self.assertRaises(c.Panne):
            c.jouer(self.tmp, self.tmp / "tete", "h", None)
        self.assertFalse((self.tmp / "ailleurs.log").exists())

    def test_journal_non_json_chemin_hors_racine_litteral(self):
        def journal(chemin):
            return {"1-action": {"fichiers": {"page-shift.json": f"illisible {chemin} fin".encode()}}}
        a = self.etats(journal("/var/folders/x/page-shift-test-a/drive.pdf"), "a")[1]
        b = self.etats(journal("/var/folders/x/page-shift-test-b/drive.pdf"), "b")[1]
        self.assertNotEqual(a, b, "passage 11 : texte non JSON qui ne commence pas par la racine, littéral en bloc")
        x = self.etats(journal("/ailleurs/2026-12-09T01:00:00/drive.pdf"), "x")[1]
        y = self.etats(journal("/ailleurs/2026-12-09T02:00:00/drive.pdf"), "y")[1]
        self.assertNotEqual(x, y, "chemin hors racine sans filtre générique")


class PorteDuReleve(Base):
    """r8.1 point 6 : relevé écrit seulement sur série de base complète, sans écart, avant acceptation ; arbre de base
    vérifié contre `ea5c8fe`."""

    def test_porte(self):
        self.assertIsNone(c.porte_reference(None, [], "aucune"))
        self.assertIsNotNone(c.porte_reference(["retrait-nominal"], [], "aucune"))
        self.assertIsNotNone(c.porte_reference(None, ["x"], "aucune"))
        self.assertIsNotNone(c.porte_reference(None, [], "base=ea5c8fe harnais=h reference=r retraits=t"))

    def test_commit_et_arbre_de_base_faux_refuses(self):
        if not (c.DEPOT / ".git").exists():  # copie d'archive (campagne de mutants) : pas d'historique Git à lire
            self.skipTest("copie sans .git : témoin joué dans le dépôt (verifier_tout)")
        commit = c.git1(c.DEPOT, "rev-parse", "ea5c8fe^{commit}")
        arbre = c.git1(c.DEPOT, "rev-parse", "ea5c8fe^{tree}")
        prod = c.arbre_attendu(c.DEPOT, c.BASE_FIXE)
        def ecarts(**kw):
            v = {"commit_base": commit, "arbre_base": arbre, "arbre_production_base": prod, **kw}
            (self.tmp / "provenance.txt").write_text(f"base {c.BASE_FIXE}\n" + "".join(
                f"{k} {x}\n" for k, x in v.items()), encoding="utf-8")
            return [x for x in c.ecarts_provenance(self.tmp, c.BASE_FIXE, False, None) if x.startswith(("provenance : commit", "provenance : arbre"))]
        self.assertEqual(ecarts(), [])
        self.assertTrue(ecarts(commit_base="0" * 40))
        self.assertTrue(ecarts(arbre_base=prod))  # ancien format (sous-arbres) refusé pour l'arbre entier
        self.assertTrue(ecarts(arbre_production_base="0" * 40 + ",0"))

    def test_acceptation_unique_et_bien_formee(self):
        def lire(*lignes):
            f = self.tmp / "inv.txt"
            f.write_text("".join(x + "\n" for x in lignes), encoding="utf-8")
            return c.lire_tsv(f)[0]
        self.assertEqual(lire("acceptation aucune"), "aucune")
        for faux in (("acceptation aucune", "acceptation aucune"), ("acceptation oui",), ("acceptation",)):
            with self.assertRaises(c.Panne):
                lire(*faux)
        h = "a" * 64
        self.assertEqual(lire(f"acceptation base=ea5c8fe harnais={h} reference={h} retraits={h}")[:12], "base=ea5c8fe")

    def test_entete_du_releve_egale_la_serie(self):
        (self.tmp / "provenance.txt").write_text("base ea5c8fe\ncommit_base x\n", encoding="utf-8")
        self.assertEqual(c.ecarts_entete_releve("# base ea5c8fe\n# commit_base x\n", self.tmp), [])
        self.assertTrue(c.ecarts_entete_releve("# base ea5c8fe\n# commit_base y\n", self.tmp))

    def test_dump_incomplet_et_lien_avant_lecture(self):
        """r8.1 (passage 7, constats 5 et 6) : `empreintes.txt` exigé avant publication ; lien refusé avant lecture."""
        d = ecrire(self.tmp / "complet", {})
        self.assertEqual(c.ecarts_dump_complet(d), [])
        (d / "1-action" / "empreintes.txt").unlink()
        self.assertTrue(c.ecarts_dump_complet(d))
        v = ecrire(self.tmp / "vrai", {})
        l = ecrire(self.tmp / "lie", {})
        (l / "2-reprise").rename(self.tmp / "ancien")
        os.symlink(v / "2-reprise", l / "2-reprise")
        with self.assertRaises(c.Panne):
            c.flux_e3(l, "2-reprise")

    def test_comparaison_de_tete_exige_les_pieces_des_deux_cotes(self):
        """Passage 8, constat 4 : `empreintes.txt` et `racine` absents des deux côtés à une reprise = écart en voie tête."""
        sortie = self.tmp / "serie"
        for cote in ("base", "tete"):
            d = ecrire(sortie / cote / "retrait-nominal", {})
            (d / "2-reprise" / "empreintes.txt").unlink()
            import shutil
            shutil.rmtree(d / "2-reprise" / "racine")
            (sortie / cote / "scenarios-sans.txt").write_text("retrait-nominal", encoding="utf-8")
        (sortie / "tete" / "scenarios-contexte.txt").write_text("", encoding="utf-8")
        _, inventaire = c.lire_tsv(c.INVENTAIRE)
        e = c.comparer(sortie, c.BASE_FIXE, inventaire, ["retrait-nominal"])
        self.assertTrue([x for x in e if "pièce de dump absente" in x and "empreintes.txt" in x], e[:5])

    def test_dump_absent_est_une_panne(self):
        with self.assertRaises(c.Panne):
            c.flux_e3(self.tmp, "1-action")
        with self.assertRaises(c.Panne):
            c.issue(self.tmp, "1-action")


if __name__ == "__main__":
    unittest.main()
