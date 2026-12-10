# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lot L9 (`E4-L9-CONTRAT.md` r4 § 6) : câblage de l'ouverture du lecteur, sur les instructions
**effectives** (commentaires retirés). La décision (propriété, issue, jalon) est éprouvée en Swift
(`ReaderOpeningJourneyTests`) ; `App/` n'a pas de cible XCTest, donc ce contrôle garde ce que le harnais n'exécute pas :
départ dans `load`, titre capturé avant `cancel`, secours du détaché même sans `self`, réservations dans `install` et
`closeWork`, point d'adoption, traces héritées seulement hors L9, absence de racine chez les appelants et d'émission
dans la construction. Les régions partagées avec l'export sont gardées par `test_diagnostic_e4_a4_guards.py`."""

from pathlib import Path
import unittest

from test_diagnostic_appmodel_frozen import strip_swift_comments

ROOT = Path(__file__).resolve().parents[1]
READER = "App/Reader/ReaderController.swift"


def code(path):
    return strip_swift_comments((ROOT / path).read_text(encoding="utf-8"))


def body(text, start):
    i = text.index(start)
    return text[i:text.index("\n    }\n", i)]


def lines(text):
    return [l.strip() for l in text.splitlines() if l.strip()]


class DiagnosticE4L9WiringTests(unittest.TestCase):
    def test_load_starts_one_root_only_when_not_closed(self):
        load = lines(body(code(READER), "    func load() {"))
        self.assertEqual(load[:2], ["func load() {", "if !closed { opening.begin() }"])
        self.assertEqual(load[-3:], ["acceptNoteJump()", "rebuild(keepingSource: document.lastPageIndex)", "markOpened()"])
        self.assertIn("loadError = error.localizedDescription", load, "catch des annotations inchangé")
        app = [p for p in (ROOT / "App").rglob("*.swift")]
        starts = sum(strip_swift_comments(p.read_text(encoding="utf-8")).count("opening.begin()") for p in app)
        self.assertEqual(starts, 1, "seul load démarre une ouverture")

    def test_rebuild_claims_before_cancel_and_falls_back_without_self(self):
        self.assertEqual(lines(body(code(READER), "    func rebuild(keepingSource")), [
            "func rebuild(keepingSource source: Int) {",
            "pageStringCache = nil",
            "rebuildGeneration += 1",
            "let generation = rebuildGeneration",
            "let ticket = opening.claim(generation: generation), tracker = opening",
            "let url = fileURL, transforms = transforms, settings = settings, documentId = document.id, database = model.database",
            "isBuilding = true",
            "buildTask?.cancel()",
            "buildTask = Task.detached(priority: .userInitiated) { [weak self] in",
            "let (built, equalization) = ActivityCenter.shared.measureDiagnostic(.readerBuild, documentID: documentId, page: source) {",
            "autoreleasepool { Self.build(url: url, documentId: documentId, transforms: transforms, settings: settings,",
            "database: database, tracked: ticket != nil) }",
            "}",
            "guard !Task.isCancelled else {",
            "if let ticket { await tracker.abandoned(ticket) }",
            "return",
            "}",
            "guard let self else {",
            "if let ticket { await tracker.abandoned(ticket) }",
            "return",
            "}",
            "await self.install(built, equalization: equalization, source: source, generation: generation, ticket: ticket)",
            "}",
        ])

    def test_build_routes_facts_only_when_tracked_and_never_emits(self):
        reader = code(READER)
        build = body(reader, "    nonisolated static func build(")
        self.assertIn("tracked: Bool = false) -> (Built?, ReaderEqualizationSummary) {", build)
        self.assertEqual(build.count("equalizedDocument("), 1)
        self.assertIn("reportEqualization: tracked ? { equalization.record($0) } : nil) {", build)
        self.assertEqual(build.count("échec de la préparation des pages égalisées"), 1, "trace héritée gardée hors L9")
        self.assertEqual(build.count("pages créées avant la préparation du lecteur"), 1)
        self.assertIn("else { return (nil, equalization) }", build)
        shared = reader[reader.index("nonisolated private static let equalizationLock"):reader.index("var rebuildGeneration")]
        for region in (build, shared):
            for forbidden in ("opening", "DiagnosticJourney", "DiagnosticCenter", ".step(", "MainActor"):
                self.assertNotIn(forbidden, region, f"aucune émission ni acteur dans la construction : {forbidden}")

    def test_install_reserves_outcome_for_owner_and_keeps_legacy_outside_l9(self):
        install = body(code(READER), "    func install(")
        self.assertIn("guard generation == rebuildGeneration, !closed else { return }", install)
        failure = install[install.index("guard let built else {"):install.index("return\n", install.index("guard let built else {"))]
        order = ['loadError = String(localized: "Impossible d\'ouvrir ce PDF.")',
                 "if let ticket { opening.constructionFailed(ticket) } else {",
                 'Diagnostics.error("PDF : échec de préparation", "lecteur")',
                 "NotificationCenter.default.post(name: .readerContentReady, object: nil)"]
        self.assertEqual([failure.count(o) for o in order], [1, 1, 1, 1])
        self.assertEqual([failure.index(o) for o in order], sorted(failure.index(o) for o in order))
        self.assertEqual(install.count('if ticket == nil { Diagnostics.log("PDF prêt : \\(built.presented.count) pages", "lecteur") }'), 1)
        self.assertEqual(install.count("PDF prêt"), 1)
        adoption = ("pdfView.document = pdf\n"
                    "        if let ticket { opening.adopted(ticket, equalization: equalization, pages: built.presented.count) }\n"
                    "        applyDisplaySettings(refit: true)\n")
        self.assertEqual("\n".join(l.rstrip() for l in install.splitlines() if l.strip()).count(adoption.rstrip("\n")), 1,
                         "succès juste après l'affectation à la vue, avant les réglages d'affichage")
        self.assertEqual(install.count("opening."), 2)

    def test_close_work_consumes_opening_first(self):
        ocr = code("App/Reader/ReaderController+OCR.swift")
        close = lines(body(ocr, "    private func closeWork() {"))
        self.assertEqual(close[:3], ["private func closeWork() {", "opening.close()", "savePositionWork?.perform()"])
        self.assertEqual(ocr.count("opening."), 1)

    def test_tracker_is_owned_by_the_reader_only(self):
        reader = code(READER)
        self.assertEqual(reader.count("let opening = ReaderOpeningJourney()"), 1)
        self.assertEqual(reader.count("opening."), 4, "begin, claim, constructionFailed, adopted, et rien d'autre")
        calls = [f"opening.{m}" for m in ("begin(", "claim(", "close(", "abandoned(", "constructionFailed(", "adopted(")]
        for path in ("App/Reader/ReaderController+Display.swift", "App/Reader/ReaderController+PageLayout.swift",
                     "App/Reader/ReaderScreen.swift", "App/Library/DocumentExport.swift"):
            text = code(path)
            self.assertNotIn("ReaderOpeningJourney", text, f"aucun suivi L9 dans {path}")
            for c in calls:
                self.assertNotIn(c, text, f"aucun raccord L9 dans {path}")


if __name__ == "__main__":
    unittest.main()
