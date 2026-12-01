# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""E4 option A, A1 (AV-DIAG-011, analyse de dérive `E4-A1-ANALYSE-DERIVE-GARDE.md`) :
`Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticDomain.swift` est **figé octet pour octet**. Il ne contient que le
type `DiagnosticDomain`, dont l'initialiseur `private` n'est visible que de ses membres : figer le fichier rend
l'exclusivité de création exhaustive (aucun membre, sous aucune forme, ne s'ajoute sans revue). Toute modification fait
échouer ce test ; la faire relire (revue R2 et relecture finale), puis recopier ici la nouvelle empreinte dans le même
commit, avec la référence de la revue."""

import hashlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

# Empreinte SHA-256 du contenu soumis à la revue R2 Codex d'A1, passage 3 (soumis, pas approuvé).
FROZEN = {
    "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticDomain.swift": "447e70cd4f3bc5db806f04810ef0a6e28a02e26809615fee9fa63510b0426406",
}


class DiagnosticDomainFrozenTests(unittest.TestCase):
    def test_domain_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")


if __name__ == "__main__":
    unittest.main()
