# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""« Sélectionner » sert aussi à exporter (demande de NOxygen59 du 27/12/2026) ; lectures IA des livres vues d'une fiche."""

import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


def read(name):
    return (APP / name).read_text(encoding="utf-8")


class BatchExportTests(unittest.TestCase):
    def test_selection_bar_exports(self):
        library = read("Library/LibraryView.swift")
        bar = library.split("private var selectionActions", 1)[1].split("/// Documents choisis qu'on peut exporter", 1)[0]
        self.assertIn('Label("Exporter", systemImage: "square.and.arrow.up")', bar)
        self.assertIn("if chosen.count == 1 { exporting = chosen[0] } else { exportingBatch = ExportBatch(documents: chosen, skipped: batch.selected.count - chosen.count) }", bar)
        self.assertIn("$0.capabilities.export", library.split("private var exportableSelection", 1)[1].split("}\n", 2)[0])

    def test_one_failure_does_not_stop_the_others(self):
        sheet = read("Library/BatchExportSheet.swift")
        loop = sheet.split("private func start()", 1)[1].split("private func prepare(", 1)[0]
        self.assertIn("missed.append(document.title)", loop)
        # Un fichier fini juste à la fermeture est compté, donc effacé.
        self.assertLess(loop.index("made.append(file)"), loop.index("guard !Task.isCancelled else { break }"))
        self.assertIn("guard !Task.isCancelled else { return discard(made) }", loop)
        prepare = sheet.split("private func prepare(", 1)[1]
        # Un parcours par document, fermé une seule fois ; deux livres du même titre ne s'écrasent pas.
        self.assertEqual(prepare.count("DiagnosticJourney("), 1)
        self.assertEqual(prepare.count(".close(journey)"), 1)
        self.assertIn("while taken.contains(unique.lowercased())", prepare)
        # Lectures de la base hors du fil principal ; livre vide et iPad plein refusés avant d'écrire ; titre « .. » neutralisé.
        self.assertLess(prepare.index("Task.detached"), prepare.index("ExportReads.annotations("))
        self.assertLess(prepare.index("try Self.check(source"), prepare.index("DocumentExport.folder()"))
        self.assertIn('title.hasPrefix(".")', prepare)
        # Changer de format efface les fichiers qui ne seront plus proposés.
        self.assertIn("Button { discard(files); format = choice;", sheet)


class BookTextsTests(unittest.TestCase):
    def test_a_book_is_kept_only_when_read_whole_and_unchanged(self):
        pages = read("Dictionary/CardLinksLoader.swift").split("private func pages(of id: String) throws", 1)[1].split("/// Nombre de pages où", 1)[0]
        self.assertIn("kept.changed == changed", pages)
        self.assertIn("ovisReadForExport", pages)
        self.assertLess(pages.index("guard isWhole"), pages.index("books[id] = (Date(), changed, size, pages)"))
        self.assertLess(pages.index("for number in numbers"), pages.rindex("try Task.checkCancellation()"))

    def test_a_late_touch_never_opens_another_page(self):
        self.assertIn('guard row == session.rowID("l-1-0"), let shelf = bookShelf', read("Dictionary/LookupPopup.swift"))


if __name__ == "__main__":
    unittest.main()
