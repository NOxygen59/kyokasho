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

    def test_word_search_has_one_outcome_on_every_exit(self):
        push = read("App/Dictionary/LookupPopup.swift").split("    func push(", 1)[1].split("func pushKanji", 1)[0]
        self.assertEqual(push.count('DiagnosticJourney(.dictionnaire, "dictionnaire_recherche")'), 1)
        self.assertIn('guard requestID == request, stack.count == depth else { journey.cancel("dictionnaire_recherche"); return }', push)
        self.assertEqual(push.count('journey.succeed("dictionnaire_recherche", counts: [DiagnosticCount("resultats", results.count)])'), 1)
        self.assertNotIn("Diagnostics.log(", push)

    def test_french_search_is_measured_too(self):
        french = read("App/Dictionary/LookupPopup.swift").split("    func pushFrench(", 1)[1].split("    func start(", 1)[0]
        refused = french.index("stack.removeLast()")
        opened = french.index('DiagnosticJourney(.dictionnaire, "dictionnaire_recherche")')
        self.assertLess(refused, opened, "rien n'est ouvert quand la recherche ne part pas")
        self.assertIn('!stack.isEmpty else { journey.cancel("dictionnaire_recherche"); return }', french)
        self.assertEqual(french.count('journey.succeed("dictionnaire_recherche", counts: [DiagnosticCount("resultats", results.count)])'), 1)
        self.assertLess(french.index("begin(.dictionary)"), french.index("ActivityCenter.shared.end(activity)"))

    def test_recent_works_are_closed_by_a_defer(self):
        for path, kind, count in (("App/Study/StudyLibrary.swift", "study", 1), ("App/Dictionary/LookupPopup.swift", "translation", 1),
                                  ("App/Study/DeepL.swift", "translation", 1), ("App/Study/TextTranslator.swift", "translation", 1),
                                  ("App/Grammar/GrammarModel.swift", "translation", 1)):
            with self.subTest(path=path):
                pattern = (r"let activity = ActivityCenter\.shared\.begin\(\." + kind
                           + r"\)\n\s+defer \{ ActivityCenter\.shared\.end\(activity\) \}")
                self.assertEqual(len(re.findall(pattern, read(path))), count)
        # La recherche finit avec la lecture du dictionnaire, pas après le temps passé sur le mot.
        push = read("App/Dictionary/LookupPopup.swift").split("    func push(", 1)[1].split("func pushKanji", 1)[0]
        lookup = push.index("await dictionary.lookup(query)")
        self.assertLess(push.index("begin(.dictionary)"), lookup)
        self.assertLess(lookup, push.index("ActivityCenter.shared.end(activity)"))
        self.assertLess(push.index("ActivityCenter.shared.end(activity)"), push.index("guard requestID == request"))


if __name__ == "__main__":
    unittest.main()
