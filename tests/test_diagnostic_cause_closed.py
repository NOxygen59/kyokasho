# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59


"""E4 option A, A1 (AV-DIAG-011) : la cause `systeme` du journal n'est jamais construite depuis un texte.

`DiagnosticDomain` naît seulement dans `DiagnosticCause.from(_:)` ; la porte `@_spi(Testing) test(_:)` est réservée aux
cibles de tests. Ce contrôle refuse toute autre voie dans l'app et les paquets.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [ROOT / "App", *(ROOT / "Packages").glob("*/Sources")]
EVENT = ROOT / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticEvent.swift"


def swift_files():
    for base in SOURCES:
        yield from base.rglob("*.swift")


class CauseClosedTests(unittest.TestCase):
    def test_no_test_door_outside_tests(self):
        bad = []
        for f in swift_files():
            text = f.read_text(encoding="utf-8")
            for pattern in (r"@_spi\(Testing\)\s+(@testable\s+)?import", r"@testable\s+import", r"DiagnosticDomain\.test\(",
                            r"\.test\(\s*\"", r"\bdomain:\s*\.test\("):
                if re.search(pattern, text):
                    bad.append(f"{f.relative_to(ROOT)}: {pattern}")
        self.assertEqual(bad, [])

    def test_domain_built_only_in_event_file(self):
        bad = [str(f.relative_to(ROOT)) for f in swift_files()
               if f != EVENT and re.search(r"DiagnosticDomain\s*\(", f.read_text(encoding="utf-8"))]
        self.assertEqual(bad, [])

    def test_domain_has_no_public_initializer(self):
        text = EVENT.read_text(encoding="utf-8")
        body = text[text.index("public struct DiagnosticDomain"):text.index("extension DiagnosticCause {")]
        self.assertNotRegex(body, r"public\s+init")
        self.assertNotIn("ExpressibleBy", body)
        self.assertIn("@_spi(Testing) public static func test(", body)
        self.assertRegex(text, r"case systeme\(domain: DiagnosticDomain, code: Int\)")


if __name__ == "__main__":
    unittest.main()
