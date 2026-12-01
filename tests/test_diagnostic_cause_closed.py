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


def struct_body(text):
    """Corps de `public struct DiagnosticDomain` (de l'en-tête à l'accolade fermante de même niveau)."""
    start = text.index("public struct DiagnosticDomain")
    depth, i = 0, text.index("{", start)
    for j in range(i, len(text)):
        depth += {"{": 1, "}": -1}.get(text[j], 0)
        if depth == 0:
            return text[start:j + 1], text[:start] + text[j + 1:]
    raise ValueError("struct non fermée")


def event_violations(text):
    """Règles du fichier d'origine (fonction pure, éprouvée ci-dessous) : créations seulement dans le type, par
    `reduce` et `test` ; initialiseur `private` ; aucune extension ; aucune autre fonction statique ni initialiseur."""
    found = []
    body, outside = struct_body(text)
    if re.search(r"\battested\b", outside):
        found.append("création hors du type")
    if re.search(r"extension\s+DiagnosticDomain\b", text):
        found.append("extension de DiagnosticDomain")
    if not re.search(r"private init\(attested raw: String\)", body) or re.search(r"(public|internal|fileprivate)\s+init", body):
        found.append("initialiseur non private")
    if len(re.findall(r"\binit\s*\(", body)) != 1:
        found.append("autre initialiseur")
    statics = re.findall(r"static\s+func\s+(\w+)", body)
    if sorted(statics) != ["reduce", "test"]:
        found.append(f"fonctions statiques {statics}")
    if re.search(r"\bfunc\s+(?!reduce\b|test\b)\w+", body):
        found.append("autre fonction dans le type")
    if "@testable" in text or "ExpressibleBy" in body:
        found.append("@testable ou littéral")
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

    def test_event_file_keeps_creations_inside_the_type(self):
        text = EVENT.read_text(encoding="utf-8")
        self.assertEqual(event_violations(text), [])
        self.assertRegex(text, r"case systeme\(domain: DiagnosticDomain, code: Int\)")
        self.assertIn("@_spi(Testing) public static func test(", struct_body(text)[0])
        self.assertRegex(text, r"public static func from\(_ error: Error\) -> DiagnosticCause \{ DiagnosticDomain\.reduce\(error\) \}")

    def test_event_guard_refuses_creations_elsewhere_in_the_file(self):
        text = EVENT.read_text(encoding="utf-8")
        anchor = "extension DiagnosticCause {"
        for injected in ['extension DiagnosticCause { static func x() -> DiagnosticDomain { .init(attested: "Kyokasho.X") } }\n',
                         'extension DiagnosticDomain { static var y: DiagnosticDomain { .test("Kyokasho.Y") } }\n']:
            self.assertTrue(event_violations(text.replace(anchor, injected + anchor, 1)), injected)
        body = struct_body(text)[0]
        widened = text.replace(body, body.replace("private init(attested", "fileprivate init(attested"))
        self.assertIn("initialiseur non private", event_violations(widened))
        extra = text.replace(body, body.replace("    /// **Tests seulement**",
                                                '    static func z() -> DiagnosticDomain { .init(attested: "Kyokasho.Z") }\n    /// **Tests seulement**'))
        self.assertTrue(event_violations(extra))


if __name__ == "__main__":
    unittest.main()
