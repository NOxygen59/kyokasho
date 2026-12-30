# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""La recherche d'Étudier ne bloque plus la frappe : elle tourne hors du fil de l'écran."""
import unittest
from pathlib import Path

VIEW = (Path(__file__).resolve().parents[1] / "App/Study/StudyView.swift").read_text()


class StudySearchTests(unittest.TestCase):
    def test_the_search_runs_off_the_main_thread(self):
        find = VIEW.split("nonisolated private static func find(")[1].split("private func hint(")[0]
        self.assertEqual(VIEW.count("StudySearch."), find.count("StudySearch."), "une comparaison dans l'affichage bloque chaque lettre")
        self.assertIn(".task(id: searchKey) {", VIEW)

    def test_an_abandoned_search_does_not_replace_the_next(self):
        task = VIEW.split(".task(id: searchKey) {")[1].split(".task(id:")[0]
        self.assertIn("if !Task.isCancelled { found = answer }", task)

    def test_nothing_found_is_said_only_of_the_text_on_screen(self):
        self.assertIn("if found.key == searchKey, found.lessons.isEmpty", VIEW)


if __name__ == "__main__":
    unittest.main()
