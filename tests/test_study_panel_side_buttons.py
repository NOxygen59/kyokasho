# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Côté de la fenêtre texte OCR en un toucher (demande de NOxygen59, 11/12/2026)."""
import unittest
from pathlib import Path

PANEL = (Path(__file__).resolve().parents[1] / "App/Reader/DetachedPanel.swift").read_text(encoding="utf-8")


class StudyPanelSideButtons(unittest.TestCase):
    def test_one_button_per_side_except_the_occupied_one(self):
        self.assertIn("if !(mode == .docked && panelOnLeft) { sideButton(left: true) }", PANEL)
        self.assertIn("if !(mode == .docked && !panelOnLeft) { sideButton(left: false) }", PANEL)

    def test_buttons_in_visual_order(self):
        left = PANEL.index("sideButton(left: true) }")
        detach = PANEL.index('button("macwindow"')
        right = PANEL.index("sideButton(left: false) }")
        self.assertLess(left, detach)
        self.assertLess(detach, right)

    def test_side_button_sets_the_same_setting_and_docks(self):
        self.assertIn("panelOnLeft = left\n            mode = .docked", PANEL)


if __name__ == "__main__":
    unittest.main()
