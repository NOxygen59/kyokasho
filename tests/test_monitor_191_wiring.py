# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""1.9.1, partie performances (accord de NOxygen59 du 29/12/2026, maquette `MAQUETTE-1.9.1.html`) : ce que Swift ne teste pas sur
Mac. Les calculs sont éprouvés dans `ScreenStallsTests` et `DiagnosticJourneyTests`."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class Monitor191WiringTests(unittest.TestCase):
    def setUp(self):
        self.monitor = read("App/Reader/ResourceMonitor.swift")

    def test_new_lines_follow_the_mockup_order_above_the_works(self):
        body = self.monitor.split("private struct MonitorActivityList", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(body.index("ForEach(measures"), body.index("ForEach(lines"))
        measures = self.monitor.split("private var measures:", 1)[1].split("\n    }\n", 1)[0]
        names = ["Mémoire restante", "Chaleur", "Blocages", "Ouverture du livre", "Recherche d'un mot"]
        places = [measures.index(f'String(localized: "{name}")') for name in names]
        self.assertEqual(places, sorted(places))

    def test_every_new_line_is_explained(self):
        for name in ("Mémoire restante", "Chaleur", "Blocages", "Ouverture, recherche"):
            self.assertIn(f'("{name}", "', self.monitor)
        works = re.search(r'\("kyo\.<travail>", "([^"]+)"\)', self.monitor).group(1)
        for kind in ("study", "dictionary", "translation"):
            self.assertIn(kind, works)

    def test_durations_come_from_the_diagnostic_journeys(self):
        self.assertIn('duration("lecteur_ouverture")', self.monitor)
        self.assertIn('duration("dictionnaire_recherche")', self.monitor)
        self.assertIn('DiagnosticJourney(.lecteur, "lecteur_ouverture")',
                      read("Packages/KyokashoKit/Sources/ReaderCore/ReaderOpeningJourney.swift"))

    def test_stalls_ignore_background_and_closed_monitor_and_never_redraw(self):
        start = self.monitor.split("    func start() {", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("stalls.interrupt()", start)
        self.assertIn("self?.stalls.frame(at: CACurrentMediaTime())", start)
        self.assertIn("(UIApplication.willResignActiveNotification, false), (UIApplication.didBecomeActiveNotification, true)", self.monitor)
        self.assertNotRegex(self.monitor, r"@Published[^\n]*stalls")

    def test_every_word_search_is_measured_once(self):
        popup = read("App/Dictionary/LookupPopup.swift")
        measured = popup.split("    private static func measured(", 1)[1].split("\n    }\n", 1)[0]
        steps = ['DiagnosticJourney(.dictionnaire, "dictionnaire_recherche")', "begin(.dictionary)", "await search()",
                 "ActivityCenter.shared.end(activity)", 'journey.succeed("dictionnaire_recherche", counts: [DiagnosticCount("resultats", results.count)])']
        self.assertEqual([measured.index(step) for step in steps], sorted(measured.index(step) for step in steps))
        self.assertNotRegex(measured, r"\bguard\b|\bthrows\b")
        for step in (steps[0], steps[1]):
            self.assertEqual(popup.count(step), 1)
        # Mot japonais, repli des deux pages de kanji ; la recherche en français lit le dictionnaire sans `lookup`.
        self.assertEqual(popup.count("Self.measured { await self.dictionary.lookup("), 3)
        self.assertEqual(popup.count("dictionary.lookup("), 3, "une recherche non mesurée")
        french = popup.split("    func pushFrench(", 1)[1].split("    func start(", 1)[0]
        self.assertLess(french.index("await Self.measured {"), french.index("DictionaryOperations.findTerms("))

    def test_explanations_scroll_when_the_window_is_too_low(self):
        logo = self.monitor.split("private struct MonitorLogo", 1)[1]
        self.assertRegex(logo, r"ViewThatFits\(in: \.vertical\) \{\s+entries\s+ScrollView \{ entries \}\s+\}")

    def test_recent_works_are_closed_by_a_defer(self):
        for path, kind, count in (("App/Study/StudyLibrary.swift", "study", 1), ("App/Dictionary/LookupPopup.swift", "translation", 1),
                                  ("App/Study/DeepL.swift", "translation", 1), ("App/Study/TextTranslator.swift", "translation", 1),
                                  ("App/Grammar/GrammarModel.swift", "translation", 1)):
            with self.subTest(path=path):
                pattern = (r"let activity = ActivityCenter\.shared\.begin\(\." + kind
                           + r"\)\n\s+defer \{ ActivityCenter\.shared\.end\(activity\) \}")
                self.assertEqual(len(re.findall(pattern, read(path))), count)


if __name__ == "__main__":
    unittest.main()
