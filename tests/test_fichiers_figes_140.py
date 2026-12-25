# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""Quatre défauts des fichiers figés, corrigés avec l'accord de NOxygen59 du 25/12/2026.

Les deux défauts de `PageShift` sont éprouvés dans `PageShiftSafetyTests` ; ici, ce que Swift ne teste pas sur Mac."""

from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[1] / "App"


def text(path):
    return (APP / path).read_text(encoding="utf-8")


class FrozenFilesFixesTests(unittest.TestCase):
    def test_second_touch_never_marks_a_card_still_being_added(self):
        add = text("Review/ReviewModel.swift").split("    func add(", 1)[1].split("\n    }\n", 1)[0]
        waiting = add.index("if pending.contains(key) { return")
        self.assertLess(waiting, add.index("keys.insert(key)"))
        self.assertEqual(add.count("pending.contains(key)"), 1)

    def test_backup_retries_unsaved_chats_and_says_what_is_missing(self):
        source = text("Library/LibraryBackupService.swift")
        body = source.split("private static func performBackup(", 1)[1].split("\n    }\n", 1)[0]
        steps = ["await model.drainWrites()", "ChatLibrary.shared.retry(key)", "if beforeRestore, chatsMissing {", "try checkChats()",
                 "model.dictionary.database == nil", "LibraryBackup.write(source", "try checkChats() //", "missingText("]
        places = [body.index(s) for s in steps]
        self.assertEqual(places, sorted(places))
        self.assertEqual(body.count("missing: missing)"), 2)
        self.assertIn("missing == nil ? LibraryBackupHousekeeping.rotate(in: folder, keep: keep) : 0", body)
        self.assertIn("dictionaries: model.dictionary.database != nil", source)
        self.assertIn("beforeRestore: parent != nil", source)
        self.assertIn("if let missing = result.missing {", source)
        self.assertIn("safety.missing]", source)


if __name__ == "__main__":
    unittest.main()
