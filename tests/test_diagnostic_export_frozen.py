# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 6 (AV-DIAG-007) : `App/Library/DocumentExport.swift` est **figé octet pour octet** après
revue. Toute modification fait échouer ce test ; la faire relire (revue R2 et relecture finale), puis recopier ici la
nouvelle empreinte dans le même commit, avec la référence de la revue. Le comportement des lectures déplacées est éprouvé
dans `OCRKitTests/ExportDiagnosedReadsTests` et `ReviewKitTests/ExportCardsDiagnosticsTests`."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

# Empreinte SHA-256 du contenu soumis à la revue R2 Codex de l'étape E4 option A, A3 (`REVUES/DIAG/R2-CODEX-E4-A3-passage1-<sha>.md`, AV-DIAG-013 ; soumis, pas encore approuvé).
FROZEN = {
    "App/Library/DocumentExport.swift": "b9f4f014c9d45d0aa7661890e8c080b5882aca37fdb806c6bca05a101de25fc1",
}


class DiagnosticExportFrozenTests(unittest.TestCase):
    def test_export_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
