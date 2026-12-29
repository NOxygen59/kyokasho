# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Extrait de KanjiVG rangé dans le paquet : une ligne par kanji, crédit en tête, mauvaise archive refusée."""

import gzip
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))
from build_kanji_strokes import build  # noqa: E402

XML = """<?xml version="1.0"?><kanjivg xmlns:kvg='http://kanjivg.tagaini.net'>
<kanji id="kvg:kanji_090e8"><g kvg:element="部"><g><g kvg:element="咅"><path d="M1,2c3-4"/></g></g>
<g kvg:element="⻏" kvg:original="邑"><path d="M5,6"/></g></g></kanji>
<kanji id="kvg:kanji_056fd"><g kvg:element="国"><g kvg:element="囗" kvg:part="1"><path d="M1,1"/></g>
<g kvg:element="玉"><path d="M2,2"/></g><g kvg:element="囗" kvg:part="2"><path d="M3,3"/></g></g></kanji>
<kanji id="kvg:kanji_090e8-Kaisho"><g><path d="M9,9"/></g></kanji>
<kanji id="kvg:kanji_03042"><g><path d="M7,7"/></g></kanji></kanjivg>"""


class BuildKanjiStrokesTests(unittest.TestCase):
    def make(self, folder, xml):
        path = Path(folder) / "kanjivg.xml.gz"
        path.write_bytes(gzip.compress(xml.encode()))
        return path, hashlib.sha256(path.read_bytes()).hexdigest()

    def test_one_line_per_kanji(self):
        with tempfile.TemporaryDirectory() as folder:
            path, digest = self.make(folder, XML)
            credit, *lines = build(path, digest).splitlines()
            self.assertIn("CC BY-SA 3.0", credit)
            # Ni variante d'écriture, ni kana ; 囗 en deux morceaux n'est dit qu'une fois.
            self.assertEqual(lines, ["部\t咅 ⻏邑\tM1,2c3-4|M5,6", "国\t囗 玉\tM1,1|M2,2|M3,3"])
            with self.assertRaises(ValueError):
                build(path)

    def test_only_drawings_reach_the_page(self):
        with tempfile.TemporaryDirectory() as folder:
            path, digest = self.make(folder, XML.replace("M5,6", "M5,6&quot;&gt;&lt;script&gt;"))
            with self.assertRaises(ValueError):
                build(path, digest)


if __name__ == "__main__":
    unittest.main()
