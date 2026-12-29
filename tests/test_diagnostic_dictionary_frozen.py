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

# Empreintes SHA-256 du contenu soumis à la revue `REVUES/DIAG/R2-CODEX-E4-L6-<sha du commit>.md` (E4 lot L6, contrat
# `E4-L6-CONTRAT.md` ; réouverture accordée par NOxygen59, chat, 04/12/2026 : « Oui, installations »). Avant : `R2-CODEX-E3T5-passage4`.
# `DictionaryModel.swift` rouvert pour PLAN-DICO-FR-001 (amendement accordé par NOxygen59, chat, 10/12/2026 : « je valide ») :
# recherche française et exclusion du dictionnaire français → français ; revue `REVUES/DICO-FR/R2-CODEX-DICOFR-*.md`.
# `DictionaryCatalogService.swift` rouvert pour l'étiquette du dictionnaire japonais → japonais (« JA »), accord de NOxygen59,
# chat, 25/12/2026 : « oui code la, elle est juste par-faite ».
# Fenêtres dessinées par l'app (demande de NOxygen59 du 29/12/2026, maquette acceptée le même jour) : noms d'appel des
# fenêtres et habillage des listes seulement.
FROZEN = {
    "App/Dictionary/DictionaryModel.swift": "74cbc7e70f72a2c639ecaa5a853bd41561e19f01dd9aaf4d9a3402317db844f5",
    "App/Dictionary/DictionaryCatalogService.swift": "1b7a67b02953583f3502e8cc3d11479fbd9bc781d05dcb7beb48f0bb6612e2a4",
}


class DiagnosticDictionaryFrozenTests(unittest.TestCase):
    def test_dictionary_files_are_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
