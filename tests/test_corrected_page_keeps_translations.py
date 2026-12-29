# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Une nouvelle lecture d'IA sous une correction à la main n'efface pas les traductions de cette correction.

Ce contrôle lit la source de l'app (non compilée par `swift test`) : il prouve le câblage, pas le comportement sur l'iPad.
"""

from pathlib import Path
import unittest

STORE = Path(__file__).resolve().parents[1] / "App/Library/DocumentAITextStore.swift"


class CorrectedPageKeepsTranslationsTests(unittest.TestCase):
    def test_model_write_spares_translations_of_a_correction(self):
        source = STORE.read_text(encoding="utf-8")
        body = source[source.index("static func write(_ text: String"):source.index("static func removePages(")]
        guard = "if reader == ModelSpec.ovisocr2.id, !hasCorrection(documentId: documentId, page: page) {"
        self.assertIn(guard, body)
        self.assertLess(body.index(guard), body.index("removeTranslations("))

    def test_changing_or_dropping_the_correction_still_clears_them(self):
        source = STORE.read_text(encoding="utf-8")
        for start, end in (("static func writeCorrection(", "static func removeCorrection("),
                           ("static func removeCorrection(", "private static func removeTranslations(")):
            self.assertIn("removeTranslations(", source[source.index(start):source.index(end)])

    def test_redoing_the_layout_writes_before_dropping_the_correction(self):
        source = (STORE.parents[1] / "Study/AILayoutView.swift").read_text(encoding="utf-8")
        # Écriture refusée (disque plein) : la correction à la main doit encore être là.
        self.assertLess(source.index("try DocumentAITextStore.write(text, documentId: documentId, reader: ModelSpec.ovisocr2.id, page: source)"),
                        source.index("DocumentAITextStore.removeCorrection("))


if __name__ == "__main__":
    unittest.main()
