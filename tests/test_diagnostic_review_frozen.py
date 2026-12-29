# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 4 (AV-DIAG-005) : `App/Review/ReviewModel.swift` est **figé octet pour octet** après revue.

Même règle que la sauvegarde (tranche 2) : toute modification fait échouer ce test ; la faire relire (revue R2 et
relecture finale), puis recopier ici la nouvelle empreinte dans le même commit, avec la référence de la revue.
Le comportement des opérations déplacées est éprouvé dans `ReviewKitTests/ReviewDiagnosedOperationsTests` et
`ReaderCoreTests/DiagnosedSettingsTests` ; ce gel ne remplace pas la relecture directe du câblage d'`AppModel` (aucune recherche textuelle)."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
REVIEW_MODEL = ROOT / "App/Review/ReviewModel.swift"

# Empreinte SHA-256 du contenu relu (revue `REVUES/DIAG/R2-CODEX-E3T4-*.md`).
# Accord de NOxygen59 du 25/12/2026 (« Oui, les quatre ») : second toucher pendant l'ajout, carte jamais créée.
# Accord de NOxygen59 du 29/12/2026 (« et oui tu peux modifier ») : des cartes déjà connues ne sont plus annoncées.
REVIEW_MODEL_SHA256 = "3a163fe1096947b7ccef7442ed089b06794c9004fbcf315090c848d0bdf30e8b"


class DiagnosticReviewFrozenTests(unittest.TestCase):
    def test_review_model_is_frozen(self):
        digest = hashlib.sha256(REVIEW_MODEL.read_bytes()).hexdigest()
        self.assertEqual(digest, REVIEW_MODEL_SHA256, "ReviewModel.swift a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
