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

# Empreinte SHA-256 du contenu soumis à la revue `REVUES/DIAG/R2-CODEX-E4-L0L2-passage3.md` (E4 lots L1-L2, après les passages 1 et 2 À CORRIGER ; gel mis à jour avec l'accroche, AV-DIAG-010 AV10-04 ; soumis, pas approuvé).
FROZEN = {
    "App/AppModel.swift": "6a0f544ce8a41a295b65bf3a2037a7e912440cb6798713ff5e75935bf31affd5",
}


class DiagnosticAppModelFrozenTests(unittest.TestCase):
    def test_appmodel_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
