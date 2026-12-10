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

# Empreinte SHA-256 du contenu soumis à la revue R2 Codex d'E4 option A, A4 (commentaires seulement : réservation/remise/écriture,
# `E4-CONTRAT-v5.md` ; soumis, pas approuvé). A3 approuvée (`R2-CODEX-E4-A3-passage3-3064cf6.md`). Les effets fichiers sont
# gardés à part contre la base `63b80b7` (`test_diagnostic_e4_a4_guards.py`).
# Amendement D-6 (accord de NOxygen59 du 10/12/2026, `NUIT-2026-12-10-ETAT.md`) : nettoyage de `tmp/Export/<uuid>`
# d'un run fermé, remplacé ou en échec ; empreinte soumise à la R2 Codex D-6.
FROZEN = {
    "App/Library/DocumentExport.swift": "42caa20957c366fce3104154314460cd6ff9aa8c1a7e1892d6fcaa8b6061be08",
}


class DiagnosticExportFrozenTests(unittest.TestCase):
    def test_export_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
