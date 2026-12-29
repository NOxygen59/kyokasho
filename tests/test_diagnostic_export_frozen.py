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
# Amendement LENT (accord de NOxygen59 du 13/12/2026 : « ok pour corriger LENT aussi ») : OCR lu pour le Markdown
# seulement ; revue `R2-CODEX-S6-LENT-P5.md`.
# Amendement R-1 (recette 1.7.0, demande de NOxygen59 du 14/12/2026) : les deux `Stepper` des pages deviennent
# `PageRangeFields` (numéro à taper) ; rien d'autre ne change. Empreinte soumise à la revue Codex du lot.
# Amendement E6 (AV-UX-C-15, maquette acceptée le 22/12/2026) : formats en trois groupes, libellés dans `ExportChoices.swift`.
# Fenêtres dessinées par l'app (demande de NOxygen59 du 29/12/2026, maquette acceptée le même jour) : noms d'appel des
# fenêtres, habillage des listes et fenêtre « Exporter » (maquette 4) à la place du partage direct.
FROZEN = {
    "App/Library/DocumentExport.swift": "31f9de5b6f3ccd2bfcd43c4e2c42ff913176af5e7df754eb394e3623a8b39739",
}


class DiagnosticExportFrozenTests(unittest.TestCase):
    def test_export_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
