# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 5 (AV-DIAG-006) : `DictionaryModel.swift` et `DictionaryCatalogService.swift` sont **figés
octet pour octet** après revue. Toute modification fait échouer ce test ; la faire relire (revue R2 et relecture finale),
puis recopier ici les nouvelles empreintes dans le même commit, avec la référence de la revue. Le comportement des
opérations déplacées est éprouvé dans `DictionaryKitTests/DictionaryDiagnosedOperationsTests` ; ce gel ne remplace pas la
relecture directe du câblage d'`AppModel`."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

# Empreintes SHA-256 du contenu soumis à la revue `REVUES/DIAG/R2-CODEX-E3T5-passage2-<sha>.md` (passage 1 : `R2-CODEX-E3T5-e26c310.md`).
FROZEN = {
    "App/Dictionary/DictionaryModel.swift": "42d521a19d9e233da6d131c82e7516138e7b2f88364493abc0d4ab732cdba67a",
    "App/Dictionary/DictionaryCatalogService.swift": "6268eecd56f5f5d8377741686721583240b4024157b53c39a7d8d3e0766256fa",
}


class DiagnosticDictionaryFrozenTests(unittest.TestCase):
    def test_dictionary_files_are_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
