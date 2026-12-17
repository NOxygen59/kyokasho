# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Revue des dangers du 17/12/2026 (A1, A3 à A5, B6) : l'IA n'écrase jamais un texte plus récent ou meilleur.

Ce contrôle lit la source de l'app (non compilée par `swift test`) : il prouve le câblage, pas le comportement sur l'iPad.
"""

from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[1] / "App"


def part(path, start, end):
    source = (APP / path).read_text(encoding="utf-8")
    return source[source.index(start):source.index(end, source.index(start))]


class NewerTextTests(unittest.TestCase):
    def in_order(self, body, *steps):
        places = [body.index(step) for step in steps]
        self.assertEqual(places, sorted(places))

    def test_redone_layout_stops_if_the_page_was_corrected_meanwhile(self):
        body = part("Study/AILayoutView.swift", "private func read() {", "// MARK: HTML")
        self.in_order(body, "let before = try DocumentAITextStore.sourceForTranslation(", "kit.read(", "replacing: before != nil",
                      "== before else { throw DocumentAITextStore.SourceChanged() }", "try DocumentAITextStore.write(text",
                      "DocumentAITextStore.removeCorrection(")

    def test_translations_are_written_only_for_the_text_still_shown(self):
        body = part("Library/DocumentAITextStore.swift", "static func writeTranslation(", "static func removePages(")
        self.in_order(body, "== japanese else { throw SourceChanged() }", "throw TruncatedOutput()", "try write(")
        view = part("Study/AILayoutView.swift", "private func translate() {", "study.aiLayoutFrench")
        self.in_order(view, "replacing = hasFrench", "replacing: replacing", "DocumentAITextStore.writeTranslation(")
        batch = part("Library/DocumentAnalysisService.swift", "func translateAll(", "static func translationCount(")
        self.assertIn("DocumentAITextStore.writeTranslation(translated, of: md", batch)

    def test_failed_writes_are_never_silent(self):
        for path in APP.rglob("*.swift"):
            self.assertNotIn("try? ActivityCenter.shared.measure", path.read_text(encoding="utf-8"), path.name)
        body = part("Library/DocumentAITextStore.swift", "static func removeCorrection(", "private static func removeTranslations(")
        self.in_order(body[body.index("catch"):], 'Diagnostics.failure("correction_effacement"', "return", "removeTranslations(")

    def test_package_import_waits_for_the_ai_before_touching_files(self):
        body = part("Library/DocumentPackageService.swift", "func installPackage(", "private func packageError(")
        self.in_order(body, "beginDeletion(documentId: id)", "endDeletion(documentId: id)", "AITaskCenter.shared.cancel(documentId: id)",
                      "await DocumentAnalysisService.shared.cancelAndFinish(documentId: id)", "await drainWrites()",
                      "DocumentPackageService.export(", "keepingCorrections: true")


if __name__ == "__main__":
    unittest.main()
