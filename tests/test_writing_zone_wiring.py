# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""La zone pour écrire à la main : repliée, dépliée sur un mot ou un kanji, ou en fenêtre d'une page à l'autre."""
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


class WritingZoneTests(unittest.TestCase):
    def test_the_window_outlives_the_page(self):
        view = (APP / "Study/StudyView.swift").read_text()
        # Posée sur la fiche (`.id(place)`), elle repartait à zéro à chaque page.
        self.assertIn("WritingWindow(place: $writing", view.split("private var study")[1].split("private var header")[0])
        self.assertNotIn("WritingWindow", view.split("private var panel")[1])

    def test_every_word_and_kanji_can_unfold_it(self):
        self.assertEqual((APP / "Study/StudyWordView.swift").read_text().count("        writable {"), 2)

    def test_the_ink_lives_apart_from_the_canvas(self):
        zone = (APP / "Study/WritingZone.swift").read_text()
        # SwiftUI fabrique deux feuilles et en jette une : le trait partait avec, ou arrivait coupé dans une feuille plus petite.
        self.assertIn("WritingPad.shared.ink.transformed(using: fit)", zone)
        self.assertIn("drawing.transformed(using: fit.inverted())", zone)
        self.assertIn("pad.canvases.contains(self)", zone, "une feuille du mot d'avant remettait son vieux dessin")
        self.assertIn("ink + mine.dropFirst(known) : Array(ink.prefix(count) + ink.dropFirst(known))", zone, "le dernier trait du coin se perdait dans la fenêtre")
        self.assertIn("scaleX: shown.height / WritingPad.side, y: shown.height / WritingPad.side", zone, "la première case de la fenêtre reprend le trait du coin")

    def test_it_sits_on_the_left_with_a_second_box_in_the_window_only(self):
        """Demande de NOxygen59 (31/12/2026) : au bord droit de l'iPad, écrire est presque impossible."""
        zone, word = (APP / "Study/WritingZone.swift").read_text(), (APP / "Study/StudyWordView.swift").read_text()
        self.assertIn("{ corner; head }", word)
        self.assertIn(".overlay(alignment: .topLeading) { corner }", word)
        corner, window = zone.split("struct WritingCorner")[1].split("struct WritingWindow")[0], zone.split("struct WritingWindow")[1].split("struct WritingEraser")[0]
        self.assertLess(corner.index("WritingSheet("), corner.index("WritingEraser()"))
        self.assertNotIn("boxes:", corner)
        self.assertIn("boxes: 2", window)
        self.assertNotIn('"window.writing"', window, "la place gardée à droite l'emportait")

    def test_pencil_only_unless_asked_and_nothing_is_kept(self):
        zone = (APP / "Study/WritingZone.swift").read_text()
        self.assertIn("fingerDraws ? .anyInput : .pencilOnly", zone)
        self.assertIn("require(toFail: drawingGestureRecognizer)", zone, "le défilement de la page prenait le trait")
        self.assertIn(".padding([.bottom, .trailing], 28)", zone, "la poignée de la fenêtre prenait les traits du coin")
        self.assertNotIn("dataRepresentation", zone)
        study = (Path(__file__).resolve().parents[1] / "App/Study/StudyView.swift").read_text()
        self.assertEqual(study.count("writing = .window"), study.count("WritingPad.shared.close()"), "les traits du mot d'avant revenaient dans la fenêtre")
        self.assertNotIn(".monoline", zone, "réservé à iOS 17")


if __name__ == "__main__":
    unittest.main()
