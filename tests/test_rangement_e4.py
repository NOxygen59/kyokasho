# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-28 E4 : menus rangés sans perdre une commande (accueil, menu du livre, ⋯ du lecteur, noms des écrans)."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def source(path):
    return (ROOT / "App" / path).read_text(encoding="utf-8")


def between(text, start, end):
    return text.split(start, 1)[1].split(end, 1)[0]


class RangementE4Tests(unittest.TestCase):
    def test_portrait_bar_has_review_and_trash_without_import_duplicates(self):
        bar = between(source("Library/LibraryView.swift"), "private var compactBar: some View {", "// MARK: Planche")
        for action in ("showReview = true", "showTrash = true", "showDictionary = true", "showLexicon = true",
                       "ChatWindow.shared.notes = true", "statsTapped()", "showSettings = true"):
            self.assertEqual(bar.count(action), 1, action)
        for action in ("showImportOptions = true", "showDrive = true"):
            self.assertNotIn(action, bar)

    def test_sidebar_has_one_review_entry(self):
        home = source("Library/LibraryView.swift")
        self.assertEqual(between(home, "private var studyRows", "private var newSidebarFooter").count("showReview = true"), 1)
        self.assertNotIn("showReview = true", between(home, "private var newSidebarFooter", "private func footerTile"))

    def test_bench_lives_in_diagnostics(self):
        self.assertNotIn("BenchView", source("Library/LibraryView.swift"))
        help_view = source("Settings/SettingsNavigation.swift").split("struct ReaderHelpSettingsView", 1)[1]
        self.assertIn("BenchView()", help_view)
        self.assertIn("BenchView()", source("Settings/SettingsView.swift"))  # Options OCR avancées

    def test_book_menu_keeps_every_command(self):
        menu = between(source("Library/LibraryView.swift"), "private func menu(for document: LibraryDocument)",
                       "private func shelfPicker")
        for action in ("model.openDocumentId = document.id", "ChatWindow.shared.documentId = document.id", "analyzing = document",
                       "cardsDocument = document", "renaming = document", "moveMenuItems([document])",
                       "shelfPicker(for: document)", "settingPageOne = document", "addingPages = document",
                       "editingPages = PageEditTarget", "exporting = document", "exportingOvis = document",
                       "deleting = document"):
            self.assertEqual(menu.count(action), 1, action)

    def test_reader_separates_page_and_book(self):
        menu = between(source("Reader/ReaderScreen.swift"), "private func moreMenuItems(", "private func runMenuCommand")
        page, book = menu.split('Label("Cette page"', 1)
        for command in (".pageCards", ".toggleSplit", ".firstPageHere", ".firstPageReset"):
            self.assertIn(f"perform?({command})", page)
        for command in (".bookText", ".documentCards", ".pageOrientation"):
            self.assertNotIn(f"perform?({command})", page)
            self.assertIn(f"perform?({command})", between(book, "Menu {", 'Label("Ce livre"'))
        # CBZ : ni texte ni pages à gérer, ses réglages restent directement dans le menu.
        self.assertIn("if !capabilities.study && !capabilities.pageEditing { documentSettingsItem }", menu)

    def test_book_engine_never_bypasses_the_open_reader(self):
        reader = between(source("Reader/ReaderScreen.swift"), "case .bookText:\n", "case .lineEditor")
        self.assertIn("await reader.setBookEngine($0)", reader)
        self.assertNotIn("model.setOCREngine", reader)
        self.assertIn("await model.setOCREngine(document.id, $0)", source("Library/LibraryView.swift"))
        # L'analyse lancée de cet écran suit le moteur qui vient d'être choisi, pas la copie d'ouverture.
        sheet = source("Library/DocumentAnalysisSheet.swift")
        self.assertIn("current.settingsOverride.ocrEngine = engine", sheet)
        # Revues Codex : une écriture à la fois, la réponse est celle de ce choix (jamais l'erreur d'une autre opération).
        self.assertIn("if await !setEngine(choice) {", sheet)
        self.assertIn("if engineRefused {", sheet)
        self.assertIn(".disabled(savingEngine)  //", sheet)
        self.assertNotIn("model.$lastError", sheet)

    def test_reader_writes_only_changed_settings(self):
        # Enregistrer la fiche entière depuis la copie du lecteur ramènerait d'anciens réglages (revue Codex).
        display = source("Reader/ReaderController+Display.swift")
        self.assertIn("updateSettings(documentId: id, from: previous, to: new)", display)
        self.assertNotIn("$0.save(doc)", display)

    def test_screen_titles_match_their_settings_row(self):
        rows = between(source("Settings/SettingsNavigation.swift"), "enum SettingsRoute", "var subtitle")
        names = dict(re.findall(r'case \.(\w+): return String\(localized: "([^"]+)"\)', rows))
        for route, path in {"theme": "Design/Themes.swift", "intro": "Settings/IntroViews.swift",
                            "reading": "Settings/SettingsView.swift", "pencil": "Settings/SettingsView.swift",
                            "ocr": "Settings/SettingsView.swift", "models": "Settings/SettingsView.swift",
                            "about": "Settings/SettingsView.swift", "lexicon": "Dictionary/DomainLexicon.swift",
                            "cards": "Review/ReviewSettingsView.swift", "storage": "Settings/StorageUsage.swift"}.items():
            self.assertIn(f'.navigationTitle("{names[route]}")', source(path), route)


if __name__ == "__main__":
    unittest.main()
