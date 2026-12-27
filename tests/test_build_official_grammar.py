# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Extrait de la base du NINJAL rangé dans le paquet : lectures retirées, tournure gardée, mauvaise archive refusée."""

import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from build_official_grammar import build, form  # noqa: E402

XML = """<Entry><SentencePattern>～おかげで</SentencePattern>
<Sense><Usage>autre</Usage></Sense>
<Sense><Usage>いい〓結果〔けっか〕になる</Usage><UsageNotes></UsageNotes><Style></Style>
<Connection><ConnectionType>Vおかげで</ConnectionType>
<ExampleSet><Example>〓晴〔は〕れた｛おかげで｝</Example></ExampleSet><ExampleSet><Example>sans tournure</Example></ExampleSet></Connection></Sense></Entry>"""


class BuildOfficialGrammarTests(unittest.TestCase):
    def test_extracts_the_linked_sense(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "a.zip"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("a.xml", XML)
            found = build(path, {"okage-de": ["a.xml#1"]}, hashlib.sha256(path.read_bytes()).hexdigest())
            self.assertEqual(found["okage-de"], [{"title": "〜おかげで", "usage": "いい結果になる", "notes": "", "style": "",
                                                  "forms": [{"form": "Vおかげで", "examples": ["晴れた｛おかげで｝"]}]}])
            with self.assertRaises(ValueError):
                build(path, {})

    def test_dropped_part_stays_marked(self):
        self.assertEqual(form("Ｖ<s>ます</s>＋たい"), "Ｖ~~ます~~＋たい")
        self.assertEqual(form("V<s>ます</s/>＋ようがない"), "V~~ます~~＋ようがない")  # balise mal fermée dans la base

    def test_links_only_name_existing_points(self):
        points = {p["id"] for p in json.loads((ROOT / "Packages/KyokashoKit/Sources/GrammarKit/Resources/points.json").read_text())}
        links = json.loads((ROOT / "packaging/grammaire-officielle-liens.json").read_text())
        self.assertLessEqual(set(links), points)
        self.assertTrue(all(1 <= len(v) <= 3 for v in links.values()))

    def test_package_carries_it(self):
        self.assertIn("tools/build_official_grammar.py", (ROOT / "build_ipa.sh").read_text())


if __name__ == "__main__":
    unittest.main()
