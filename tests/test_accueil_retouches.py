# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Retouches de l'accueil acceptées par NOxygen59 le 13/12/2026 (Reprendre replié, étiquette Manuel, alignement)."""
import unittest
from pathlib import Path

LIBRARY = Path(__file__).resolve().parents[1] / "App/Library"


class HomeTouchUpTests(unittest.TestCase):
    def test_collapsed_resume_row_shows_cover_and_title(self):
        row = (LIBRARY / "ResumeRow.swift").read_text(encoding="utf-8")
        self.assertIn("ResumePills(items: items)", row.split("if collapsed {", 1)[1].split("} else {", 1)[0])
        collapsed = row.split("struct ResumePills: View {", 1)[1].split("struct ResumeCover", 1)[0]
        self.assertIn("ResumeCover(document: document", collapsed)
        self.assertIn("ResumeRow.shortTitle(document.title)", collapsed)
        self.assertIn("ScrollView(.horizontal", collapsed)  # plus large que les initiales : défile
        self.assertNotIn("glyph(", row)

    def test_category_mark_only_when_it_distinguishes(self):
        home = (LIBRARY / "LibraryView.swift").read_text(encoding="utf-8")
        self.assertIn("let category = document.category, studyCategoriesDiffer {", home)
        rule = home.split("private var studyCategoriesDiffer: Bool {", 1)[1].split("\n    }", 1)[0]
        self.assertIn("!$0.isInMangaSpace", rule)
        self.assertIn("$0.category != first.category", rule)

    def test_grid_is_aligned_with_titles(self):
        home = (LIBRARY / "LibraryView.swift").read_text(encoding="utf-8")
        self.assertIn("GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 22)", home)
        self.assertIn("home == nil ? 26 :", home)
        self.assertIn("LazyVGrid(columns: [Self.gridItem(home)], alignment: .leading,", home)


if __name__ == "__main__":
    unittest.main()
