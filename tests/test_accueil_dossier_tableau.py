# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""Dossier dans un panneau posé sur l'accueil, tableau de bord à trois onglets (vague 139)."""

import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


def read(path):
    return (APP / path).read_text(encoding="utf-8")


class FolderPanelTests(unittest.TestCase):
    home = read("Library/LibraryView.swift")

    def between(self, start, end):
        return self.home.split(start, 1)[1].split(end, 1)[0]

    def test_home_below_does_not_change(self):
        # La grille, les cartes du bas et les commandes ne regardent plus le dossier ouvert, ni la sélection faite dedans.
        for start, end in (("private func main(", ".appSheet(isPresented"), ("private var showsHomeCards", "private func showSpace"),
                           ("private func buildHomeContent", "private func toggleSelecting"),
                           ("private var newHeader", "private var libraryTools")):
            part = self.between(start, end)
            self.assertNotIn("currentFolder", part)
            self.assertNotIn("openFolderId", part)
            self.assertNotRegex(part, r"(?<![\w.])selecting(?!:)\b")

    def test_selection_belongs_to_one_place(self):
        self.assertIn("private var selectingHome: Bool { selecting && currentFolder == nil }", self.home)
        card = self.between("private func documentCard(", ".appContextMenu")
        self.assertIn("let selecting = self.selecting && currentFolder?.id == folderId", card)
        self.assertIn("folderId: folderId,", card)
        self.assertIn("if id == nil {\n            selecting = false", self.between("private func showFolder(", "\n    }\n"))

    def test_panel_closes_with_its_folder(self):
        layer = self.between("private func folderLayer(", "private func folderPanel(")
        self.assertIn("onChange(of: currentFolder?.id) { if $0 == nil, openFolderId != nil { showFolder(nil) } }", layer)
        self.assertIn(".onTapGesture { showFolder(nil) }", layer)
        self.assertIn("reduceMotion ? .opacity :", layer)


class DashboardTests(unittest.TestCase):
    def test_three_tabs_and_shared_time(self):
        dashboard = read("Library/DashboardView.swift")
        self.assertIn("case reading, review, library\n", dashboard)
        self.assertNotIn("Position de reprise", dashboard)
        # Un seul calcul du temps d'aujourd'hui, testé dans ReadingStatsTests.
        for page in (dashboard, read("Library/LibraryView.swift")):
            self.assertIn("ReadingStats.time(on: now, sessions:", page)

    def test_performance_lives_in_settings(self):
        settings = read("Settings/SettingsNavigation.swift")
        self.assertIn("return [.diagnostics, .performance, .contributors, .about]", settings)
        self.assertIn("case .performance: PerformanceView()", settings)


if __name__ == "__main__":
    unittest.main()
