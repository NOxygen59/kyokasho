# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Corrections de l'analyse générale (AV-UX-C-14) dans le code de l'app, que `swift test` ne compile pas."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class AnalysisFixesTests(unittest.TestCase):
    def test_backup_date_only_after_the_copy(self):
        source = read("App/Library/LibraryBackupService.swift")
        write = "UserDefaults.standard.set(Date(), forKey: lastBackupKey)"
        self.assertEqual(source.count(write), 1)
        self.assertLess(source.index("try fm.copyItem(at: zip, to: target)"), source.index(write))

    def test_a_new_folder_starts_without_a_date(self):
        source = read("App/Library/LibraryBackupService.swift")
        choose = source.split("static func setFolder(", 1)[1].split("\n    }", 1)[0]
        self.assertIn("removeObject(forKey: lastBackupKey)", choose)
        self.assertIn("{ choosing = true }.disabled(working)", source)

    def test_old_backup_date_is_not_reused_and_errors_leave_after_a_success(self):
        self.assertNotIn('Key = "backup.lastDate"', read("App/Library/LibraryBackupService.swift"))
        self.assertIn("func addPicked() {\n        error = nil", read("App/Dictionary/LexiconHarvestView.swift"))
        translate = read("App/Library/DocumentAnalysisService.swift").split("func translateAll(", 1)[1]
        self.assertLess(translate.index("lastError = nil"), translate.index("progress = Progress("))

    def test_analysis_progress_counts_pages_of_the_range(self):
        self.assertNotIn("step(done: p + 1)", read("App/Library/DocumentAnalysisService.swift"))

    def test_translation_and_corrections_wait_for_backup_and_page_changes(self):
        source = read("App/Library/DocumentAnalysisService.swift")
        for name in ("func translateAll(", "func applyOvisToDocument("):
            head = source.split(name, 1)[1].split("progress = Progress(", 1)[0]
            self.assertIn("!PageShift.isBusy(document.id), !LibraryBackupService.inProgress", head, name)

    def test_large_model_hash_releases_each_block(self):
        source = read("Packages/KyokashoKit/Sources/OCRKit/ModelStore.swift")
        self.assertIn("autoreleasepool", source.split("static func sha256(of file: URL)", 1)[1].split("return hasher", 1)[0])

    def test_card_template_and_lexicon_failures_are_shown(self):
        self.assertNotIn("try? review.store.save(template)", read("App/Review/ReviewSettingsView.swift"))
        self.assertNotIn("try? review.store.cards(deckId", read("App/Review/CardBrowserView.swift"))
        lexicon = read("App/Dictionary/DomainLexicon.swift")
        self.assertNotIn("try? ", lexicon)
        self.assertIn("if lexicon.save(entry) { dismiss() }", lexicon)


class OnlineUsagePageTests(unittest.TestCase):
    """E6 : la page « Ce qui part en ligne » doit rester vraie."""

    def test_every_file_that_uses_the_network_is_known(self):
        marks = ("URLSession.shared", "URLSession = .shared", "URLSession(configuration", ".load(URLRequest")
        files = [*ROOT.glob("App/**/*.swift"), *ROOT.glob("Packages/*/Sources/**/*.swift")]
        using = {path.name for path in files if any(mark in path.read_text(encoding="utf-8") for mark in marks)}
        self.assertEqual(using, {"ReaderSheets.swift", "GitHubUpdate.swift", "AppUpdate.swift", "DeepL.swift", "MorphologyService.swift",
                                 "DictionaryCatalogService.swift", "DictionaryDiagnosedOperations.swift", "GoogleDrive.swift",
                                 "ModelStore.swift"},
                         "nouvel accès réseau : ajouter sa ligne à OnlineUsageView, puis ici")
        self.assertIn("auth/drive.readonly", read("App/Drive/GoogleDrive.swift"), "« Rien n'y est envoyé »")

    def test_empty_search_is_not_an_empty_library(self):
        source = read("App/Library/LibraryView.swift")
        self.assertIn("if query.isEmpty { emptyLibrary } else { noSearchResult(query) }", source)
        self.assertIn('Button { search = "" }', source)


class RetiredToolsTests(unittest.TestCase):
    """NOxygen59, 22/12/2026 : plus de DE-GAN, plus de noms d'anciennes IA dans les textes généraux."""

    def test_retired_names_are_gone_from_the_interface(self):
        # Historique, effacement du modèle et reprise du réglage : seuls endroits où le nom reste.
        kept = {"ReleaseHistory.swift", "RetiredModel.swift", "ScanSharpening.swift"}
        for path in [*ROOT.glob("App/**/*.swift"), *ROOT.glob("Packages/*/Sources/**/*.swift")]:
            if path.name not in kept:
                self.assertNotRegex(path.read_text(encoding="utf-8"), r"(?i)de-?gan\b", path.name)
        self.assertIn("return Method(rawValue: raw) ?? .color", read("App/Reader/ScanSharpening.swift"), "ancien réglage « degan »")
        settings = read("App/Settings/SettingsView.swift")
        self.assertEqual(settings.count("downloads.installed.contains(ModelSpec.ovisocr2.id)"), 2, "ancien lecteur : seulement s'il est installé")
        for path in ROOT.glob("App/Library/*.swift"):
            self.assertNotRegex(path.read_text(encoding="utf-8"), r'"[^"\n]*(OvisOCR2|corrections Ovis|Qwen3-VL)', path.name)


if __name__ == "__main__":
    unittest.main()
