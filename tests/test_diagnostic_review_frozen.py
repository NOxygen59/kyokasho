# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 4 (AV-DIAG-005) : `App/Review/ReviewModel.swift` est **figé octet pour octet** après revue.

Même règle que la sauvegarde (tranche 2) : toute modification fait échouer ce test ; la faire relire (revue R2 et
relecture finale), puis recopier ici la nouvelle empreinte dans le même commit, avec la référence de la revue.
Le comportement des opérations déplacées est éprouvé dans `ReviewKitTests/ReviewDiagnosedOperationsTests` et
`ReaderCoreTests/DiagnosedSettingsTests` ; ce gel ne remplace pas la relecture du câblage d'`AppModel`."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
REVIEW_MODEL = ROOT / "App/Review/ReviewModel.swift"

# Empreinte SHA-256 du contenu relu (revue `REVUES/DIAG/R2-CODEX-E3T4-*.md`).
REVIEW_MODEL_SHA256 = "774232d02893a535dbbbf779ec13e20fa7d411fc7ab7c7a9d71b6d60f8e57614"


class DiagnosticReviewFrozenTests(unittest.TestCase):
    def test_review_model_is_frozen(self):
        digest = hashlib.sha256(REVIEW_MODEL.read_bytes()).hexdigest()
        self.assertEqual(digest, REVIEW_MODEL_SHA256, "ReviewModel.swift a changé : relecture puis mise à jour")

    def test_app_model_installs_the_card_error_channel(self):
        app = (ROOT / "App/AppModel.swift").read_text(encoding="utf-8")
        self.assertIn("review.onError = { [weak self] message in self?.lastError = message }", app)
        self.assertLess(app.index("review = ReviewModel(appDatabase: database)"), app.index("review.onError = {"))


if __name__ == "__main__":
    unittest.main()
