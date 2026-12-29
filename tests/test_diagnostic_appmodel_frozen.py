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

# Accord de NOxygen59 du 29/12/2026 (« et oui tu peux modifier ») : corbeille et onglets annoncés seulement s'ils changent ; sinon l'accueil
# caché se redessinait à chaque page tournée. Relectures : `REVUES/VITESSE-*.md`.
# Gel précédent : contenu soumis à la revue `REVUES/DIAG/R2-CODEX-E4-L8-<sha du commit>.md` (E4 lot L8, contrat
# `E4-L8-CONTRAT.md` r4 accepté par Codex au passage 4 : conclusion facultative de `persist`, écriture et relais passés
# par `SerialWrite` après la revue du code passage 1, réouverture accordée par
# NOxygen59 le 06/12/2026 « oui fais le L8 »). Gel précédent : revue `REVUES/DIAG/R2-CODEX-E4-L7-<sha>.md` (E4 lot L7, contrat
# `E4-L7-CONTRAT.md` r5 accepté par Codex au passage 5 : suivi du lancement, six lignes ; réouverture accordée par NOxygen59
# le 06/12/2026). Gel précédent : revue R2 Codex d'AV-DIAG-015.
FROZEN = {
    "App/AppModel.swift": "e3310031c67b58de1660159f141301c6dedab0e3ed713c1b819a8f74d0b79b03",
}


class DiagnosticAppModelFrozenTests(unittest.TestCase):
    def test_appmodel_file_is_frozen(self):
        for path, expected in FROZEN.items():
            digest = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
            self.assertEqual(digest, expected, f"{path} a changé : relecture puis mise à jour")

    def test_launch_journey_opens_after_diagnostics_and_before_restore(self):
        # E4 L7 (E4-L7-CONTRAT § 2) : dans `init()` de KyokashoApp, instructions **effectives** (commentaires de ligne et de
        # bloc, imbriqués compris, retirés) : centre, E2 (session, sonde), MetricKit, puis exactement `LaunchJourney.begin()`,
        # puis la restauration ; un seul appel effectif dans tout le fichier.
        code = strip_swift_comments((ROOT / "App/KyokashoApp.swift").read_text(encoding="utf-8"))
        self.assertEqual(code.count("LaunchJourney.begin("), 1)
        body = code[code.index("init() {"):]
        body = body[:body.index("\n    }\n")]
        raw = [l for l in body.splitlines()[1:] if l.strip()]
        lines = [l.strip() for l in raw]
        # Préfixe exécuté jusqu'à la restauration : **suite exacte** des instructions actuelles, au premier niveau
        # (8 espaces). Rejette aussi un `return`, un `#if`, un bloc ou une chaîne multiligne glissés dans ce préfixe.
        expected = ["UNUserNotificationCenter.current().delegate = NoteNotificationDelegate.shared",
                    "Diagnostics.start()", "DiagnosticSessionController.shared.install()",
                    "DiagnosticMainThreadMonitor.updateActivation()", "DiagnosticMetricKit.apply()",
                    "LaunchJourney.begin()", "LibraryBackupService.applyPendingRestoreOnce()"]
        self.assertEqual(lines[:len(expected)], expected)
        for l in raw[:len(expected)]:
            self.assertTrue(l.startswith("        ") and not l.startswith("         "), f"pas au premier niveau : {l!r}")
        self.assertEqual(lines.count("LibraryBackupService.applyPendingRestoreOnce()"), 1)

    def test_comment_stripper_on_counter_examples(self):
        # Contre-exemples de la revue Codex (passage 2) : bloc commenté, imbriqué, et commentaire de ligne.
        self.assertNotIn("begin", strip_swift_comments("a\n/* x\n/* LaunchJourney.begin() */\n y */\nb"))
        self.assertNotIn("begin", strip_swift_comments("a // LaunchJourney.begin()\n"))
        self.assertIn('"//"', strip_swift_comments('let s = "//"\n'))


def strip_swift_comments(text):
    """Retire les commentaires Swift `//` et `/* */` (imbriqués), en laissant les chaînes simples intactes."""
    out, i, depth, n = [], 0, 0, len(text)
    while i < n:
        two = text[i:i + 2]
        if depth:
            if two == "/*":
                depth += 1; i += 2
            elif two == "*/":
                depth -= 1; i += 2
            else:
                if text[i] == "\n":
                    out.append("\n")
                i += 1
        elif two == "/*":
            depth = 1; i += 2
        elif two == "//":
            while i < n and text[i] != "\n":
                i += 1
        elif text[i] == '"':
            j = i + 1
            while j < n and text[j] != '"' and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1]); i = j + 1
        else:
            out.append(text[i]); i += 1
    return "".join(out)

if __name__ == "__main__":
    unittest.main()
