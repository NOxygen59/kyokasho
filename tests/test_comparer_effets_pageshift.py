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


if __name__ == "__main__":
    unittest.main()
