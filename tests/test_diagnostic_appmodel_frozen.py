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

# Empreinte SHA-256 du contenu soumis à la revue R2 Codex d'E4 option A, A2 (boucle d'import déplacée dans `ReaderCore/ImportBatch`, AV-DIAG-012 ; approuvée, `R2-CODEX-E4-A2-passage4-422d5a3.md`).
FROZEN = {
    "App/AppModel.swift": "b2fc5101739e97f3d9ef62b2b60e6eb6d3a40d8be5a9db7fd1b3a1a68ba334b4",
}


class DiagnosticAppModelFrozenTests(unittest.TestCase):
    def test_appmodel_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
