# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""E4 option A, A1 (AV-DIAG-011) : la cause `systeme` du journal n'est jamais construite depuis un texte.

Deux barrières distinctes :
- **Swift** : `DiagnosticDomain.init(attested:)` est `private` : seuls les membres du type le voient, c'est-à-dire
  `reduce(_:)` (appelée par `DiagnosticCause.from(_:)`) et la porte `@_spi(Testing) test(_:)` ; un client sans SPI ne
  voit pas la porte (refus du compilateur). Ce contrôle vérifie que le type n'a **pas d'autre membre** capable de créer,
  et **aucune extension** (une extension du même fichier verrait l'initialiseur `private`) ;
- **ce contrôle** : dans l'app et les sources des paquets, toute mention de SPI ou de `@testable` est refusée, quelle
  que soit la syntaxe (espaces, retours à la ligne, commentaires, attributs combinés), ainsi que `attested` hors du fichier
  d'origine. Le contrôle est volontairement grossier (le mot suffit) : un faux positif se règle à la main, une fuite non.
"""
"""E4 option A, A1 (AV-DIAG-011, analyse de dérive `E4-A1-ANALYSE-DERIVE-GARDE.md`) : la cause `systeme` du journal
n'est jamais construite depuis un texte.

Barrières distinctes :
- **Swift** : `DiagnosticDomain.init(attested:)` est `private` ; seuls les membres du type le voient ; il n'existe
  **aucune** porte de test (supprimée par décision de NOxygen59, 01/12) ;
- **gel** : `DiagnosticDomain.swift` ne contient que ce type et il est figé octet pour octet
  (`test_diagnostic_domain_frozen.py`) : aucun membre ne s'ajoute, sous aucune forme, sans revue R2 ;
- **ce contrôle** : partout (fichier du type compris pour la SPI et la porte), toute mention de SPI, de
  `@testable`, de la porte de test, de l'initialiseur ou d'une extension de `DiagnosticDomain` est refusée dans l'app et
  les sources des paquets, quelle que soit la syntaxe. Volontairement grossier (le mot suffit).
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = [ROOT / "App", *(ROOT / "Packages").glob("*/Sources")]
DOMAIN = ROOT / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticDomain.swift"

FORBIDDEN = [
    (re.compile(r"_spi\b"), "SPI (porte réservée aux tests)"),
    (re.compile(r"@\s*testable\b"), "@testable"),
    (re.compile(r"DiagnosticDomain\s*\.\s*test\b"), "porte de test"),
    (re.compile(r"\battested\b"), "constructeur du domaine"),
    (re.compile(r"extension\s+DiagnosticDomain\b"), "extension de DiagnosticDomain"),
    (re.compile(r"(struct|class|enum)\s+DiagnosticDomain\b"), "autre déclaration de DiagnosticDomain"),
]


def violations(text):
    """Règles refusées dans une source de production hors `DiagnosticDomain.swift` (fonction pure, éprouvée)."""
    return [name for pattern, name in FORBIDDEN if pattern.search(text)]


def swift_files():
    for base in SOURCES:
        yield from base.rglob("*.swift")


class CauseClosedTests(unittest.TestCase):
    def test_production_sources_have_no_test_door(self):
        bad = [f"{f.relative_to(ROOT)}: {v}" for f in swift_files() if f != DOMAIN
               for v in violations(f.read_text(encoding="utf-8"))]
        self.assertEqual(bad, [])

    def test_guard_refuses_syntax_variants(self):
        for text in ["@_spi(Testing) import DiagnosticKit", "@_spi( Testing )\nimport DiagnosticKit",
                     "@_spi(Testing) /* x */ @testable import DiagnosticKit", "@testable\n  import DiagnosticKit",
                     "@ testable import DiagnosticKit", "let d = DiagnosticDomain . test(\"Kyokasho.X\")",
                     "let d: DiagnosticDomain = .init(attested: \"Kyokasho.X\")",
                     "extension DiagnosticDomain { subscript(s: String) -> Int { 0 } }",
                     "extension  DiagnosticDomain { static var y: Int { 0 } }", "public struct DiagnosticDomain {}"]:
            self.assertTrue(violations(text), text)
        self.assertEqual(violations("import DiagnosticKit\nlet c = DiagnosticCause.from(error)"), [])

    def test_domain_file_holds_only_the_type(self):
        text = DOMAIN.read_text(encoding="utf-8")
        self.assertRegex(text, r"private init\(attested raw: String\)")
        self.assertEqual(violations(text), ["constructeur du domaine", "autre déclaration de DiagnosticDomain"],
                         "le fichier du type : ni SPI, ni porte de test, ni @testable, ni extension")
        self.assertEqual(re.findall(r"static\s+func\s+(\w+)", text), ["reduce"])
        self.assertNotRegex(text, r"(public|internal|fileprivate)\s+init")
        self.assertEqual(len(re.findall(r"^(public |internal )?(struct|class|enum|extension|func|let|var)\b", text, re.M)), 1,
                         "une seule déclaration de premier niveau : le type")
        event = (ROOT / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticEvent.swift").read_text(encoding="utf-8")
        self.assertRegex(event, r"case systeme\(domain: DiagnosticDomain, code: Int\)")
        self.assertRegex(event, r"public static func from\(_ error: Error\) -> DiagnosticCause \{ DiagnosticDomain\.reduce\(error\) \}")


if __name__ == "__main__":
    unittest.main()
