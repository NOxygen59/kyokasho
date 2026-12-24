# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""Câblage des corrections de la vérification générale (vague 139, constats 1, 2, 5, 6, 7 et 9).

Les règles sont testées dans les paquets Swift ; ici, seulement leur emploi par l'app, qui n'est pas compilée par `swift test`.
"""

from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[1] / "App"


def source(path):
    return (APP / path).read_text(encoding="utf-8")


class Vague139FiabiliteTests(unittest.TestCase):
    def test_automatic_readings_leave_the_memory_to_the_one_at_work(self):
        scan = source("Library/DocumentScan.swift")
        # Avant chaque lecture : l'analyse d'un autre livre peut commencer au milieu de celui-ci.
        self.assertEqual(scan.count("try await checkAnalysis()"), 3)
        self.assertRegex(scan, r"func checkAnalysis\(\) async throws \{\s+try await awaitTurn\(\)")
        ocr = source("Reader/ReaderController+OCR.swift")
        reread = ocr.split("func rereadDoubtful(", 1)[1].split("private func startReread(", 1)[0]
        explicit = reread.index("guard !force else { startReread(")
        self.assertLess(explicit, reread.index("AITurn.rereadWaits("), "une demande de l'utilisateur n'attend jamais")

    def test_definition_translations_never_fail_silently(self):
        store = source("Dictionary/DefinitionTranslation.swift")
        self.assertIn("KeptJSONFile<[String: Entry]>", store)
        self.assertIn('.appendingPathComponent("definition-translations.json")', store)
        self.assertNotRegex(store, r"\btry\?")
        block = store.split("static func block(", 1)[1].split("static let style", 1)[0]
        self.assertIn("DefinitionTranslations.shared.failure", block)

    def test_whole_document_reading_tells_the_failed_pages(self):
        reading = source("Reader/ReaderController+Search.swift").split("func ocrWholeDocument()", 1)[1].split("func cancelWhole", 1)[0]
        self.assertNotIn("try? await service.startingPage", reading)
        self.assertIn("failures.add(error, stopped: Task.isCancelled)", reading)
        self.assertIn("readFailures.pages[reader.document.id]", source("Study/StudyPanel.swift"))

    def test_search_includes_the_corrected_pdf_text(self):
        search = source("Reader/ReaderController+Search.swift")
        engines = search.split("static let searchEngines = [", 1)[1].split("]", 1)[0]
        self.assertTrue(engines.endswith("OCREngineID.pdfText"))

    def test_unreadable_cards_are_not_announced_as_none(self):
        self.assertNotIn("try? review.store", source("Review/DocumentCardsView.swift"))
        settings = source("Review/ReviewSettingsView.swift").split("struct TemplateEditorView", 1)[0]
        self.assertNotIn("try? review.store", settings)

    def test_same_install_error_is_shown_once(self):
        for path in ("Settings/OCRModelsView.swift", "Settings/ReadingKitViews.swift"):
            self.assertRegex(source(path), r"ForEach\(Set\([\w.]+\.compactMap \{ downloads\.errors\[\$0\.id\] \}\)\.sorted\(\), id: \\\.self\)", path)


if __name__ == "__main__":
    unittest.main()
