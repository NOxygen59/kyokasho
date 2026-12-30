# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""La série de jours compte aussi Étudier, les examens et les cartes révisées, partout où elle s'affiche."""
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


class StreakTests(unittest.TestCase):
    def test_every_streak_shown_counts_study_days(self):
        for name in ("Library/LibraryView.swift", "Library/DashboardView.swift"):
            source = (APP / name).read_text()
            self.assertEqual(source.count("ReadingStats("), source.count("studyDays: readingTime.studyDays"), name)

    def test_the_dashboard_shows_a_streak_without_reading(self):
        empty = (APP / "Library/DashboardView.swift").read_text().split("if stats.sessionCount == 0 {")[1].split("} else {")[0]
        self.assertIn("if stats.bestStreak > 0 { streakTile(stats) }", empty)

    def test_studying_and_reviewing_both_mark_the_day(self):
        for name in ("Study/StudyView.swift", "Review/ReviewScreen.swift"):
            self.assertIn("ReadingTimeTracker.shared.studied(", (APP / name).read_text(), name)


if __name__ == "__main__":
    unittest.main()
