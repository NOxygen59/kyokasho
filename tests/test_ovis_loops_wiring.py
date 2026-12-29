# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-OVIS-BOUCLES-001 : pages en boucle, listées puis relancées dans une fenêtre de l'app (P-27, AV-BOUCLES-02). Le
détecteur et la règle d'écriture sont éprouvés en Swift (RepetitionDetectorTests, LoopRetryTests) ; ici, le câblage."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


VIEW = read("App/Library/OvisLoopsView.swift")
SERVICE = read("App/Library/DocumentAnalysisService.swift")
CHECKS = read("App/Library/LoopChecks.swift")
RETRY = SERVICE[SERVICE.index("    func retryLoops("):SERVICE.index("    /// Traduit (traducteur choisi, hors ligne) dans `language`")]


class OvisLoopsWiringTests(unittest.TestCase):
    def test_tool_opens_from_home_and_reader_and_left_the_analysis_sheet(self):
        self.assertNotIn("OvisLoops", read("App/Library/DocumentAnalysisSheet.swift"))
        self.assertIn("ChatWindow.shared.loops = document.id", read("App/Library/LibraryView.swift"))
        self.assertIn("OvisLoopsWindow(document: book", read("App/Library/ChatWindow.swift"))
        reader = read("App/Reader/ReaderScreen.swift")
        self.assertIn("menuActions.perform?(.bookLoops)", reader)
        self.assertIn("case .bookLoops: loopsShown = true", reader)
        for lost in (".toolbar", ".appSheet(", ".systemSheet(", "NavigationStack"):
            self.assertNotIn(lost, VIEW)

    def test_only_a_new_retry_locks_until_the_service_finishes(self):
        layer = read("App/Library/ChatWindow.swift")
        self.assertIn("service.$loopOutcomes.dropFirst().filter { $0 != nil }", layer)
        self.assertIn("service.$progress.filter { $0 == nil }.map { _ in String?.none }", layer)
        self.assertIn(".assign(to: &$retryID)", layer)
        # Un bilan ancien ne doit jamais verrouiller la prochaine analyse ou traduction.
        self.assertNotIn("loopOutcomes = (", SERVICE.replace(RETRY, ""))
        self.assertLess(RETRY.index("loopOutcomes = (id, [:])"), RETRY.index("progress = Progress("))
        self.assertIn("self?.progress = nil", RETRY[RETRY.index("defer {"):])
        self.assertIn("RetryPresentation(book: retryBook, model: model)", layer)
        self.assertNotIn(".appScreen(", layer)
        self.assertIn("modalPresentationStyle = .overFullScreen", layer)
        self.assertIn("isModalInPresentation = true", layer)
        self.assertIn("panel?.dismiss(animated: false)", layer)
        self.assertIn("OvisLoopsView(document: book)", layer)
        self.assertIn(".allowsHitTesting(retryBook == nil)", layer)
        self.assertIn("if window.retryID == nil { onClose() }", VIEW)
        self.assertIn(".ignoresSafeArea().contentShape(Rectangle())", VIEW)
        self.assertIn('Button("Arrêter", role: .destructive) { service.cancel() }', VIEW)

    def test_pending_note_and_citation_recheck_after_chat_shutdown(self):
        layer = read("App/Library/ChatWindow.swift")
        for target in ("model.open(note)", "model.latestReadingPage[document.id] = page"):
            before = layer[:layer.index(target)]
            self.assertLess(before.rindex("await QwenChatView.stopped()"), before.rindex("window.retryID == nil"))

    def test_search_only_reads(self):
        # R-9 : le résultat est gardé dans le rapport d'analyse ; aucun texte de page n'est touché.
        search = VIEW[VIEW.index("    private func search() {"):] + CHECKS
        for forbidden in (".write(", "removeItem", "writeCorrection", "removeTranslation", "retryLoops", "replaceLoop"):
            self.assertNotIn(forbidden, search)
        # Revue Codex B2 : texte brut du lecteur, jamais la correction à la main.
        self.assertIn("try DocumentAITextStore.rawRead(documentId: documentId, reader: $1, page: $0, language: language)", CHECKS)
        self.assertIn("corrected: { DocumentAITextStore.hasCorrection(documentId: documentId, page: $0) }", CHECKS)
        self.assertIn("found.dropping(reader: ModelSpec.ovisocr2.id)", CHECKS)

    def test_opening_again_does_not_search_again(self):
        # R-9 : seuls la première ouverture et « Chercher à nouveau » cherchent dans tout le livre.
        self.assertIn("if report?.loopCheck == nil { search() } else { Task { await service.refreshLoops(document.id) } }", VIEW)
        # Ouverte pendant la première analyse : la recherche part à la fin, seulement sans résultat gardé.
        ended = VIEW[VIEW.index(".onChange(of: running == nil) { idle in"):VIEW.index(".onDisappear")]
        self.assertIn("if !idle {\n                searching?.cancel(); searching = nil; shown = nil\n            } else if report?.loopCheck == nil {", ended)
        self.assertEqual(ended.count("search()"), 1)
        self.assertEqual(VIEW.count("search()"), 4, "ouverture, fin d'une première analyse, bouton, définition")
        self.assertNotIn("pageCount", CHECKS)
        # Un livre dont les pages bougent ou qu'on relit n'est pas réécrit sur un résultat périmé.
        self.assertIn("var check = report(for: documentId)?.loopCheck, check == before else { return }", CHECKS)
        self.assertEqual(CHECKS.count("!PageShift.isBusy(documentId)"), 3)
        # Passage 4 : ce qui n'a pas pu être examiné est repris à chaque fois, et garde son ancien résultat.
        self.assertIn("written.union(before.pending ?? []).union(before.pages.map(\\.page))", CHECKS)
        self.assertIn("LoopCheck(date: started, scan: scan, language: language, previous: $0.loopCheck)", CHECKS)
        # Relecture finale : la langue, relevée avant de lire, décide de ce qui est à réexaminer.
        self.assertLess(CHECKS.index("language = OCRTargetLanguage.forDocument(documentId)"), CHECKS.index("await Self.scanLoops("))
        self.assertIn("pagesWritten(since: since, ", CHECKS)
        self.assertIn("check.language = language", CHECKS)
        # Une actualisation dépassée (fenêtre fermée, langue remise) ne publie rien : elle reprend dans la langue actuelle.
        refresh = CHECKS[CHECKS.index("func refreshLoops("):]
        outdated = "guard language == .forDocument(documentId) else { return await refreshLoops(documentId) }"
        self.assertLess(refresh.index("await Self.scanLoops("), refresh.index(outdated))
        self.assertNotIn("await", refresh[refresh.index(outdated) + len(outdated):])
        self.assertIn("if language != .forDocument(documentId) { Task { await refreshLoops(documentId) } }", CHECKS)
        # Tout le livre est lu dans cette langue, même si le réglage change pendant la recherche.
        self.assertIn("scanLoops(pages.sorted(), documentId: documentId, language: language)", CHECKS)
        self.assertIn("scanLoops(Array(0..<document.pageCount), documentId: document.id, language: language)", VIEW)
        self.assertIn("(language ?? .forDocument(documentId)) == .japanese", read("App/Library/DocumentAITextStore.swift"))
        self.assertLess(VIEW.index("language = OCRTargetLanguage.forDocument(document.id)"), VIEW.index("scanLoops("))
        self.assertIn("before.late != nil || before.unreadable > 0 || before.examined != texts else { return }", CHECKS)
        # Passage 5, B3 : hors frappe, le champ montre toujours la page réellement retenue.
        self.assertIn(".onChange(of: value) { if !focused || ", read("App/Design/PageRangeFields.swift"))

    def test_report_follows_texts_and_is_never_overwritten_when_unreadable(self):
        self.assertIn("if progress == nil, let id = oldValue?.documentId { Task { await refreshLoops(id) } }", SERVICE)
        # Revue Codex B1 : seule l'absence certaine du fichier commence un rapport ; analyse et recherche passent par là.
        self.assertEqual(SERVICE.count("save(DocumentAnalysis(documentId: id))"), 1)
        ensure = SERVICE[SERVICE.index("    private func ensureReport("):SERVICE.index("    func update(_ id: String")]
        self.assertIn("catch where DiagnosticFileError.isMissing(error) {\n            return save(DocumentAnalysis(documentId: id))", ensure)
        # Passages 2 et 3 : une écriture refusée est dite et rendue ; la mémoire, elle, suit toujours les textes.
        save = SERVICE[SERVICE.index("    private func save("):SERVICE.index("    private func setError(")]
        self.assertLess(save.index("cache[r.documentId] = r"), save.index("return false"))
        self.assertIn("setError(", save)
        self.assertIn("change(&r)\n        return save(r)", SERVICE)
        self.assertIn('journey.fail("boucles_enregistrement", cause: .ecriture)', VIEW)
        # Passage 2, B1 : un rapport sans vote ne devient pas une « analyse » d'une seule page.
        self.assertIn("for p in reread.keys.sorted() where self?.report(for: id)?.pages.isEmpty == false {", RETRY)
        start = SERVICE[SERVICE.index("    func start(_ document:"):]
        self.assertLess(start.index("guard ensureReport(id) else { return }"), start.index("progress = Progress("))
        self.assertIn("mapping.target(of:))", read("App/Library/PageShift.swift"))

    def test_outdated_search_publishes_nothing(self):
        # Revue Codex B3 : livre oublié, pages déplacées ou recherche plus récente périment la recherche en cours.
        for name in ("func reloadAfterPageShift(", "func forget("):
            self.assertIn("_ = beginLoopSearch(id)", SERVICE.split(name, 1)[1].split("\n    }\n", 1)[0], name)
        self.assertIn("guard loopSearches[documentId] == search, !PageShift.isBusy(documentId) else { return false }", CHECKS)
        self.assertIn("!Task.isCancelled, loopSearches[documentId] == search", CHECKS)
        search = VIEW[VIEW.index("    private func search() {"):]
        self.assertLess(search.index("service.recordLoopSearch("), search.index('journey.succeed("boucles_recherche"'))

    def test_preview_thumbnail_and_full_text(self):
        # AV-BOUCLES-01 : miniature du cache existant, texte entier relu à la demande, erreur journalisée.
        self.assertIn("FilmstripCell(thumbnails: model.thumbnails", VIEW)
        self.assertIn(".buttonStyle(.borderless)", VIEW)
        self.assertIn('Diagnostics.failure("boucles_texte_lecture", zone: .analyse', VIEW)

    def test_search_journey_has_one_end_per_path(self):
        self.assertIn('DiagnosticJourney(.analyse, "boucles_recherche"', VIEW)
        self.assertIn('journey.cancel("boucles_recherche")', VIEW)
        self.assertIn('journey.succeed("boucles_recherche"', VIEW)
        # Revue Codex B1 : un texte illisible ferme le parcours en erreur, jamais en succès.
        self.assertIn('journey.fail("boucles_lecture", cause: .lecture', VIEW)
        self.assertIn("if found.unreadable > 0", VIEW)
        self.assertIn("onCancel: { scan.cancel() }", CHECKS)

    def test_retry_never_writes_outside_the_rule(self):
        # Seul `replaceLoop` écrit ; arrêt et correction à la main sont revérifiés juste avant.
        self.assertNotIn("DocumentAITextStore.write(", RETRY)
        self.assertNotIn("try?", RETRY)
        self.assertEqual(RETRY.count("DocumentAITextStore.replaceLoop("), 2)
        reading = RETRY[RETRY.index("let text = try await Self.read("):RETRY.index("// 2. Vote")]
        steps = ["guard !Task.isCancelled else { break }", "let languages = DocumentAITextStore.translations(", "hasCorrection(",
                 "rawRead(documentId: id, reader: ovis, page: p) != old", "replaceLoop("]
        self.assertEqual(sorted(steps, key=reading.index), steps)
        translating = RETRY[RETRY.index("translator.translate("):]
        steps = ["guard !Task.isCancelled else { break }", "sourceForTranslation(documentId: id, page: p) == source",
                 "rawRead(documentId: id, reader: item.language, page: p) == old", "replaceLoop("]
        self.assertEqual(sorted(steps, key=translating.index), steps)
        # Revue Codex P-27 B1 : la liste peut dater, seul un texte qui boucle encore est refait.
        self.assertIn("guard Self.loops(old), !DocumentAITextStore.hasCorrection(documentId: id, page: p) else {", RETRY)
        self.assertIn("if wasReread ? old != nil : !Self.loops(old) {", RETRY)
        # Lecture refusée : ses traductions ne sont pas touchées.
        self.assertIn("kept: Set(pages).subtracting(reread.keys)", RETRY)
        self.assertIn("guard progress == nil, !PageShift.isBusy(document.id), !LibraryBackupService.inProgress else { return }", RETRY)

    def test_notice_goes_once_translations_are_back(self):
        # Revue finale P-27 B1 : l'avis « à retraduire » suit les fichiers, pas seulement le dernier bilan.
        self.assertIn("!languages.isSubset(of: DocumentAITextStore.translations(documentId: document.id, page: page))", VIEW)

    def test_error_stays_with_its_book(self):
        # Revue finale P-27 B2 : le refus d'un livre ne se montre pas sur un autre ; toute autre erreur efface l'attache.
        self.assertIn("if let error = service.lastError, service.errorDocumentId == document.id {", VIEW)
        self.assertIn("if let error = service.lastError, service.errorDocumentId ?? document.id == document.id {",
                      read("App/Library/DocumentAnalysisSheet.swift"))
        self.assertIn("var lastError: String? { didSet { errorDocumentId = nil } }", SERVICE)
        self.assertNotIn("lastError = String(localized:", RETRY)

    def test_outcomes_are_forgotten_when_pages_move(self):
        # Revue finale P-27 B3 : le bilan est rangé par numéro de page.
        for name in ("func reloadAfterPageShift(", "func forget("):
            body = SERVICE.split(name, 1)[1].split("\n    }\n", 1)[0]
            self.assertIn("forgetLoopOutcomes(id)", body, name)
        self.assertIn("if loopOutcomes?.documentId == id { loopOutcomes = nil }", SERVICE)

    def test_only_the_retry_uses_the_anti_loop_setting(self):
        self.assertEqual(SERVICE.count("antiLoop: true"), 2)
        self.assertEqual(RETRY.count("antiLoop: true"), 2)
        for path in (ROOT / "App").rglob("*.swift"):
            if path.name != "DocumentAnalysisService.swift":
                self.assertNotIn("antiLoop", path.read_text(encoding="utf-8"), path.name)

    def test_retry_journey_closes_once(self):
        self.assertEqual(RETRY.count("journey.cancel("), 1)
        self.assertEqual(RETRY.count("journey.fail("), 1)
        self.assertEqual(RETRY.count("journey.succeed("), 1)


if __name__ == "__main__":
    unittest.main()
