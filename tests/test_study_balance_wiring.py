# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Le total des leçons faites et le bilan des points faibles (maquette validée, choix A : page de l'examen)."""
import unittest
from pathlib import Path

STUDY = Path(__file__).resolve().parents[1] / "App" / "Study"


class BalanceTests(unittest.TestCase):
    def test_the_balance_sits_under_the_ticket_and_scrolls(self):
        exam = (STUDY / "StudyExamView.swift").read_text()
        column = exam.split("ticket; balance")[0].rsplit("ScrollView {", 1)
        self.assertEqual(len(column), 2, "à l'horizontale, le bilan dépasse de l'écran sans défilement")
        self.assertLess(len(column[1]), 80)

    def test_mistakes_and_balance_come_from_one_place(self):
        exam = (STUDY / "StudyExamView.swift").read_text()
        self.assertIn("library.balance(level).missed", exam)
        self.assertIn("if mode == .mistakes { return redo() }", exam, "la tuile « Mes erreurs » et le bouton du bilan lancent le même exercice")
        self.assertIn("questions ratées\")) { redo() }", exam)

    def test_a_blank_copy_can_still_be_redone(self):
        card = (STUDY / "StudyExamView.swift").read_text().split("private var balance: some View")[1].split("private func row(")[0]
        self.assertIn("\n            if !balance.missed.isEmpty {", card, "le bouton ne dépend pas du nombre de réponses données")

    def test_a_card_opens_as_its_row_in_the_list(self):
        place = (STUDY / "StudyExamView.swift").read_text().split("private func place(")[1].split("private func redo")[0]
        self.assertIn('?? "fiche/\\(lesson.id)") { return .item(item.id) }', place, "ouverte autrement, la fiche restait « Pas commencée »")

    def test_a_lesson_only_opened_is_not_done(self):
        summary = (STUDY / "StudyView.swift").read_text().split("var summary: some View")[1][:1200]
        self.assertIn("library.status($0, grammar) == .done", summary)


if __name__ == "__main__":
    unittest.main()
