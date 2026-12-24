# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Vague 139, nettoyage du cache : ce que `CacheCleanupTests` ne peut pas exécuter (`App/` n'a pas de cible de tests)."""
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"
CLEANER = (APP / "Library/CacheCleaner.swift").read_text(encoding="utf-8")


class CacheCleaningWiringTests(unittest.TestCase):
    def test_every_activity_blocks_the_cleaning(self):
        busy = CLEANER.split("static func isBusy(", 1)[1].split("\n    }\n", 1)[0]
        for activity in ("UpdateInstaller.shared.state", "MorphologyService.shared.state", "libraryMutationInProgress",
                         "LibraryBackupService.inProgress", "PageShift.operationInProgress", "AITaskCenter.shared.jobs",
                         "deletingDocumentIds", "DocumentAnalysisService.shared.progress", "ModelDownloads.shared.progress",
                         "DictionaryCatalogService.shared.working", "dictionary.importState", "LibraryRestore.markerURL"):
            self.assertIn(activity, busy)

    def test_each_removal_rechecks_in_the_same_main_thread_turn(self):
        loop = CLEANER.split("for removal in removals {", 1)[1].split("let counts =", 1)[0]
        check, rest = loop.split("guard !Task.isCancelled, mayClean(model) else { interrupted = true; break }", 1)
        between, _ = rest.split("ReaderController.ifNoPreparation({ Result { try FileManager.default.removeItem(", 1)
        self.assertNotIn("await", between)
        self.assertIn("model.tabs.ids.contains(id) { continue }", between)
        self.assertEqual(CLEANER.count("removeItem("), 1)

    def test_an_emergency_database_never_makes_books_look_deleted(self):
        self.assertIn("guard persistent else { return nil }", CLEANER)
        self.assertIn("model.libraryLoaded && model.persistentStorageAvailable", CLEANER)

    def test_manual_button_is_refused_during_a_task(self):
        clear = (APP / "Settings/StorageUsage.swift").read_text(encoding="utf-8").split("private func clear() async {", 1)[1]
        clear = clear.split("StorageUsage.clearCaches(", 1)[0]
        self.assertEqual(clear.count("busy = CacheCleaner.isBusy(model)\n        guard !busy else { return }"), 2)

    def test_schedule_is_mounted_and_message_only_covers_the_first_build(self):
        self.assertIn(".modifier(CacheCleaning())", (APP / "Library/LibraryView.swift").read_text(encoding="utf-8"))
        self.assertIn("switch reader.pdf == nil ? reader.preparation : .usual {",
                      (APP / "Reader/ReaderScreen.swift").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
