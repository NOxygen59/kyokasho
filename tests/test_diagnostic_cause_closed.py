# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""E4 option A, A1 (AV-DIAG-011) : la cause `systeme` du journal n'est jamais construite depuis un texte.

Deux barrières distinctes :
- **Swift** : `DiagnosticDomain.init(attested:)` est `fileprivate` ; hors de `DiagnosticEvent.swift`, seule la porte
  `@_spi(Testing) test(_:)` crée un domaine, et un client sans SPI ne la voit pas (refus du compilateur) ;
- **ce contrôle** : dans l'app et les sources des paquets, toute mention de SPI ou de `@testable` est refusée, quelle
  que soit la syntaxe (espaces, retours à la ligne, commentaires, attributs combinés), ainsi que `attested` hors du fichier
  d'origine. Le contrôle est volontairement grossier (le mot suffit) : un faux positif se règle à la main, une fuite non.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [ROOT / "App", *(ROOT / "Packages").glob("*/Sources")]
EVENT = ROOT / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticEvent.swift"

FORBIDDEN = [
    (re.compile(r"_spi\b"), "SPI (porte réservée aux tests)"),
    (re.compile(r"@\s*testable\b"), "@testable"),
    (re.compile(r"DiagnosticDomain\s*\.\s*test\b"), "porte de test"),
    (re.compile(r"\battested\b"), "constructeur du domaine"),
]


def violations(text, is_event_file=False):
    """Règles refusées dans un texte de source de production (fonction pure, éprouvée ci-dessous)."""
    found = []
    for pattern, name in FORBIDDEN:
        if is_event_file and name in ("constructeur du domaine", "SPI (porte réservée aux tests)", "porte de test"):
            continue
        if pattern.search(text):
            found.append(name)
    return found


def swift_files():
    for base in SOURCES:
        yield from base.rglob("*.swift")


class CauseClosedTests(unittest.TestCase):
    def test_production_sources_have_no_test_door(self):
        bad = [f"{f.relative_to(ROOT)}: {v}" for f in swift_files()
               for v in violations(f.read_text(encoding="utf-8"), is_event_file=(f == EVENT))]
        self.assertEqual(bad, [])

    def test_guard_refuses_syntax_variants(self):
        for text in ["@_spi(Testing) import DiagnosticKit", "@_spi( Testing )\nimport DiagnosticKit",
                     "@_spi(Testing) /* x */ @testable import DiagnosticKit", "@testable\n  import DiagnosticKit",
                     "@ testable import DiagnosticKit", "let d = DiagnosticDomain . test(\"Kyokasho.X\")",
                     "let d: DiagnosticDomain = .init(attested: \"Kyokasho.X\")"]:
            self.assertTrue(violations(text), text)
        self.assertEqual(violations("import DiagnosticKit\nlet c = DiagnosticCause.from(error)"), [])

    def test_event_file_keeps_only_its_own_creations(self):
        text = EVENT.read_text(encoding="utf-8")
        body = text[text.index("public struct DiagnosticDomain"):text.index("extension DiagnosticCause {")]
        self.assertRegex(body, r"fileprivate init\(attested raw: String\)")
        self.assertNotRegex(body, r"public\s+init")
        self.assertNotIn("ExpressibleBy", body)
        self.assertIn("@_spi(Testing) public static func test(", body)
        self.assertRegex(text, r"case systeme\(domain: DiagnosticDomain, code: Int\)")
        self.assertNotIn("@testable", text)
        # créations : `from` (3) et la porte de test (1), rien d'autre
        self.assertEqual(len(re.findall(r"DiagnosticDomain\(attested:", text)), 4)


if __name__ == "__main__":
    unittest.main()
