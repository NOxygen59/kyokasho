# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-3 : une rotation en défilement continu, page affichée entière, ne doit plus renvoyer ailleurs (268 → 1 au
simulateur). Le recalage « page entière » revient à la page capturée avant le changement de taille."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ReaderRotationKeepsPageTests(unittest.TestCase):
    def test_fitted_relayout_returns_to_captured_page(self):
        source = (ROOT / "App/Reader/ReaderController.swift").read_text(encoding="utf-8")
        block = re.search(r"if viewport\.fitted \{(.*?)\} else if preserve", source, re.S)
        self.assertIsNotNone(block)
        body = block.group(1)
        self.assertIn("self.fitToPage()", body)
        self.assertIn("self.go(to: viewport.page)", body)
        self.assertLess(body.index("self.fitToPage()"), body.index("self.go(to: viewport.page)"))
        # Seul le défilement continu saute ; le mode paginé garde sa page et n'est pas touché.
        guard = body.index(".singlePageContinuous")
        self.assertLess(guard, body.index("self.go(to: viewport.page)"))
        self.assertIn(".twoUpContinuous", body)


if __name__ == "__main__":
    unittest.main()
