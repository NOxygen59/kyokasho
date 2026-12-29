# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""1.9.1, partie diagnostic (accord de NOxygen59 du 29/12/2026) : chaque endroit listé dans le plan écrit sa réussite, son
échec et sa durée ; et un nouvel échec avalé sans trace fait échouer cette suite."""

import re
import unittest
from collections import Counter
from pathlib import Path

from test_diagnostic_appmodel_frozen import strip_swift_comments

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "tests" / "echecs_ignores.txt"
# `try?` avale l'erreur ; une attente interrompue n'en est pas une.
IGNORED = re.compile(r"\btry\?(?!\s*await Task\.sleep)")


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def ignored(code):
    return len(IGNORED.findall(strip_swift_comments(code)))


def ignored_failures():
    found = Counter()
    for path in sorted((ROOT / "App").rglob("*.swift")):
        if count := ignored(path.read_text(encoding="utf-8")):
            found[path.relative_to(ROOT).as_posix()] = count
    return found


class Diagnostic191WiringTests(unittest.TestCase):
    def test_dictionary_list_closes_its_journey_on_every_exit(self):
        load = read("App/Dictionary/LexiconView.swift").split("    private func loadNext() async {", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(load.index("feed.beginLoading() else { return }"), load.index('DiagnosticJourney(.dictionnaire, "lexique_liste")'))
        self.assertIn('journey.succeed("lexique_liste", counts: [DiagnosticCount("resultats", page.words.count)])', load)
        self.assertIn('} else { journey.cancel("lexique_liste") }', load)
        self.assertEqual(load.count('journey.fail("lexique_liste", error)'), 1)
        self.assertEqual(load.count('journey.cancel("lexique_liste")'), 2)

    def test_unreadable_glossary_file_is_logged(self):
        body = read("App/Dictionary/LexiconHarvestView.swift").split("    private func importGlossary(", 1)[1].split("\n    }\n", 1)[0]
        self.assertNotIn("try?", body)
        self.assertEqual(body.count('journey.fail("lexique_fichier", error)'), 2, "fichier refusé par le système, ou lecture ratée")
        self.assertIn('journey.refuse("lexique_fichier", cause: .donneesInvalides)', body)
        self.assertIn('journey.succeed("lexique_fichier", counts: [DiagnosticCount("resultats", found.count)])', body)

    def test_deepl_quota_failure_is_logged_once_at_the_source(self):
        usage = read("App/Study/DeepL.swift").split("    func usage() async throws", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("if !DiagnosticCause.from(error).isCancellation {", usage)
        self.assertIn('Diagnostics.failure("deepl_quota", zone: .traduction, error: error, documentId: nil, once: true)', usage)
        self.assertIn("throw error", usage)

    def test_study_openings_have_a_duration(self):
        library = read("App/Study/StudyLibrary.swift")
        load = library.split("    func load() async {", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(load.index("if let loading"), load.index('DiagnosticJourney(.revision, "etude_ouverture")'), "une seule lecture du kit")
        self.assertIn('if let unreadable { journey.fail("etude_ouverture", unreadable); return }', load)
        self.assertIn("return read.damaged.first { $0.0.isEmpty }?.1", library, "dossier du kit illisible : aucun livre lu")
        self.assertIn('journey.succeed("etude_ouverture", counts: [DiagnosticCount("livres", self.shelf.books.count), DiagnosticCount("illisibles", self.damaged.count)])', load)
        go = library.split("    func go(to place: StudyPlace", 1)[1].split("\n    }\n", 1)[0]
        # Toute nouvelle demande ferme la précédente, même vers un mot ou un point ; une fiche déjà à l'écran ne s'ouvre pas.
        self.assertLess(go.index("cancelOpening()"), go.index("guard case .item"))
        self.assertIn('opening?.journey.cancel("etude_lecon")', library.split("private func cancelOpening() {", 1)[1].split("}", 1)[0])
        # Écran quitté ou chemin changé sans passer par `go` : la demande abandonnée est annulée tout de suite.
        self.assertIn("var screen = StudyScreen.study { didSet { if screen != .study { cancelOpening() } } }", library)
        self.assertIn("var path: [StudyPlace] = [] { didSet { if path.last != opening?.place { cancelOpening() } } }", library)
        # Fiche partie de l'écran (examen, Étudier fermé) : y revenir est une ouverture. Une fiche déjà remplacée n'efface pas la nouvelle.
        self.assertIn("func hidden(_ place: StudyPlace?) { if visible == place { visible = nil } }", library)
        self.assertIn('if visible != place { opening = (place, DiagnosticJourney(.revision, "etude_lecon")) }', go)
        shown = library.split("    func shown(_ place: StudyPlace?) {", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("visible = place", shown)
        self.assertIn('if opening.place == place { opening.journey.succeed("etude_lecon") } else { opening.journey.cancel("etude_lecon") }', shown)
        self.assertIn(".task(id: place) { library.shown(place) }.onDisappear { library.hidden(place) }", read("App/Study/StudyView.swift"))
        words = read("App/Study/StudyWords.swift").split("    func load(", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(words.index("guard key != loaded"), words.index('DiagnosticJourney(.dictionnaire, "etude_mots")'))
        self.assertEqual(words.count('journey.cancel("etude_mots")'), 2)
        self.assertIn('journey.succeed("etude_mots", counts: [DiagnosticCount("resultats", words.count)])', words)
        self.assertIn('journey.fail("etude_mots", error)', words)

    def test_ignored_failures_are_counted_outside_comments_only(self):
        self.assertEqual(ignored('let url = URL(string: "https://example.org")!; let data = try? Data(contentsOf: url)'), 1)
        self.assertEqual(ignored("let a = 1 // try? ici\n/* try? là */ try? await Task.sleep(nanoseconds: 1)"), 0)

    def test_no_new_failure_is_ignored_silently(self):
        """Un `try?` de plus : relier l'échec au diagnostic (`DiagnosticJourney`, `Diagnostics.failure`), ou, si l'ignorer est voulu,
        dire pourquoi dans le code et relever le nombre dans `tests/echecs_ignores.txt`."""
        lines = [line.split() for line in BASELINE.read_text(encoding="utf-8").splitlines() if line and not line.startswith("#")]
        known, found = {path: int(count) for count, path in lines}, ignored_failures()
        more = {path: (known.get(path, 0), count) for path, count in found.items() if count > known.get(path, 0)}
        self.assertEqual(more, {}, "nouveaux échecs ignorés (avant, maintenant)")
        less = {path: (count, found.get(path, 0)) for path, count in known.items() if found.get(path, 0) < count}
        self.assertEqual(less, {}, "il y en a moins : baisse le nombre dans tests/echecs_ignores.txt")


if __name__ == "__main__":
    unittest.main()
