# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""La base livrée avec l'app est celle attendue, et sa fiche dit ses manuels."""

import hashlib
import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
from copy_study_base import copy  # noqa: E402


class CopyStudyBaseTests(unittest.TestCase):
    def make(self, root, books, parts=("pages.json", "lecons.jsonl", "phrases.jsonl")):
        path = Path(root) / "Ma base.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("LISEZ-MOI.md", "x")
            for book in books:
                archive.writestr(f"livres/{book['id']}/livre.json", json.dumps(book))
                for part in parts:
                    archive.writestr(f"livres/{book['id']}/{part}", "")
        return path, hashlib.sha256(path.read_bytes()).hexdigest()

    def test_card_lists_the_manuals(self):
        with tempfile.TemporaryDirectory() as root:
            path, digest = self.make(root, [{"id": "b", "title": "B", "level": "N4", "control": 6, "layout": "x"}, {"id": "a", "title": "A", "level": "N1"}])
            copy(path, digest, root)
            self.assertEqual(json.loads((Path(root) / "base-etude.json").read_text(encoding="utf-8"))["manuals"],
                             [{"id": "a", "title": "A", "level": "N1", "control": 0}, {"id": "b", "title": "B", "level": "N4", "control": 6}])
            self.assertEqual((Path(root) / "base-etude.zip").read_bytes(), path.read_bytes())

    def test_another_or_empty_base_is_refused(self):
        with tempfile.TemporaryDirectory() as root:
            path, digest = self.make(root, [{"id": "a", "title": "A", "level": "N1"}])
            with self.assertRaises(SystemExit):
                copy(path, "0" * 64, root)
            path, digest = self.make(root, [{"id": "a", "title": "A", "level": "N1"}], parts=("lecons.jsonl", "phrases.jsonl"))
            with self.assertRaises(SystemExit):
                copy(path, digest, root)
            path, digest = self.make(root, [])
            with self.assertRaises(SystemExit):
                copy(path, digest, root)
            self.assertFalse((Path(root) / "base-etude.zip").exists())


if __name__ == "__main__":
    unittest.main()
