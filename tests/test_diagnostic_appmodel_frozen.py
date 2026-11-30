# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 7 (AV-DIAG-008) : `App/AppModel.swift` est **figé octet pour octet** après
revue. Toute modification fait échouer ce test ; la faire relire (revue R2 et relecture finale), puis recopier ici la
nouvelle empreinte dans le même commit, avec la référence de la revue. Le comportement des lectures déplacées est éprouvé
dans `ReaderCoreTests/AppModelOperationsTests` ; ce gel ne remplace pas la relecture directe du câblage du message de réglages."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

# Empreinte SHA-256 du contenu soumis à la revue `REVUES/DIAG/R2-CODEX-E3T7-passage3.md` (passages précédents : `R2-CODEX-E3T7-4c4c01f.md` et `R2-CODEX-E3T7-passage2-c4be57b.md`, À CORRIGER, sans changement de ce fichier).
FROZEN = {
    "App/AppModel.swift": "7b65ea6b7f13f6408d46e11dd6d2bbfe15c1db37dea6d025dc8e30795b13750a",
}


class DiagnosticAppModelFrozenTests(unittest.TestCase):
    def test_appmodel_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
