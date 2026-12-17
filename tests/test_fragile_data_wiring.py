# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""Contrats de branchement SwiftUI hors des cibles de test Mac."""
import json
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[1] / 'App'


class FragileDataWiringTests(unittest.TestCase):
    def test_package_restores_after_install_and_checks_drafts_before_exchange(self):
        code = (APP / 'Library/DocumentPackageService.swift').read_text()
        self.assertLess(code.index('checkedDrafts('), code.index('PackageExchange.install('))
        self.assertLess(code.index('NoteDraftStore.shared.copyFile('), code.index('PackageExchange.install('))
        self.assertLess(code.index('database.installPackage('), code.index('restoreFromTrash('))

    def test_replacement_alert_and_confirmation_are_localized(self):
        strings = json.loads((APP / 'Resources/Localizable.xcstrings').read_text())['strings']
        for text, file in [('Les pages retirées ne pourront plus être remises.', 'Library/LibraryView.swift'),
                           ('Relancer et effacer mes corrections', 'Study/StudyPanel.swift')]:
            key = next(key for key in strings if key.endswith(text))
            self.assertIn(key, (APP / file).read_text())
            for language in ('fr', 'en', 'zh-Hans'):
                self.assertTrue(strings[key]['localizations'][language]['stringUnit']['value'])

    def test_corrected_ocr_requires_destructive_submenu(self):
        code = (APP / 'Study/StudyPanel.swift').read_text().split('if indicator.corrected {', 1)[1]
        corrected, other = code.split('} else {', 1)
        self.assertIn('Menu {', corrected)
        self.assertLess(corrected.index('role: .destructive'), corrected.index('force: true'))
        self.assertIn('force: true', other)

    def test_ink_blocks_unreadable_pages_and_requeues_failed_batch(self):
        code = (APP / 'Reader/InkOverlay.swift').read_text()
        for guard in ('unreadable.insert(source)', '!unreadable.contains(source)', 'on && writable(view.sourcePage)',
                      'editing && writable(source)', 'guard writable(source) else { return }'):
            self.assertIn(guard, code)
        failure = code.split('model.persist(conclusion:', 1)[1].split('}) { db in', 1)[0]
        self.assertLess(failure.index('guard let error'), failure.index('dirty.formUnion(pages)'))

    def test_undo_pops_only_after_success(self):
        code = (APP / 'Review/ReviewScreen.swift').read_text().split('private func undo()', 1)[1].split('catch')[0]
        self.assertLess(code.index('undoStack.last'), code.index('try ReviewJourney.undo('))
        self.assertLess(code.index('try ReviewJourney.undo('), code.index('undoStack.removeLast()'))

    def test_translation_reloads_only_matching_page(self):
        code = (APP / 'Study/AILayoutView.swift').read_text().split('if markdown != nil { languageRow }')[1]
        event = code.split('publisher(for: .aiPageRead)', 1)[1].split('private func refreshTranslation')[0]
        self.assertIn('read.documentId == reader.document.id, read.page == source', event)
        self.assertIn('refreshTranslation()', event)
