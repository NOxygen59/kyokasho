# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lots L1-L2 (`E4-CONTRAT-v5.md` § 2-3 ; option A, A2 : AV-DIAG-012) : câblage des parcours d'import et d'export. Ce test atteste
seulement la présence d'un départ et de fermetures aux sorties connues ; le comportement (une issue, ordre) est éprouvé
dans `DiagnosticJourneyTests` et `ImportJourneyTallyTests`, et la relecture du diff reste obligatoire."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def body(path, start, end_marker):
    text = (ROOT / path).read_text(encoding="utf-8")
    begin = text.index(start)
    return text[begin:text.index(end_marker, begin)]


class E4WiringTests(unittest.TestCase):
    def test_import_root_and_exit_wiring(self):
        # E4 option A, A2 (AV-DIAG-012) : admission et boucle dans `ReaderCore/ImportBatch` (comportement éprouvé dans
        # `ImportBatchTests`) ; l'app garde l'appel, la fermeture du bilan **avant** la lecture IA, et ses messages.
        b = body("App/AppModel.swift", "func importFiles(", "static func onlyReadingPositionChanged")
        self.assertNotIn("DiagnosticJourney(", b, "le parcours naît dans ImportBatch.admit")
        self.assertEqual(b.count("ImportBatch.admit("), 1)
        self.assertEqual(b.count("ImportBatch.run(urls: urls, journey: journey, hooks: hooks)"), 1)
        self.assertNotIn("tally.record(", b, "décisions par fichier dans le paquet")
        order = ["summary.close(journey)", "self.importProgress = nil", "for document in imported where document.capabilities.study",
                 "DocumentScan.start(", "if !errors.isEmpty { self.lastError = errors.joined(separator: \"\\n\") }",
                 "self.categoryQuestions.append(contentsOf: newDocuments)", "if openWhenSingle, urls.count == 1, let lastImported"]
        positions = [b.index(x) for x in order]
        self.assertEqual(positions, sorted(positions), "retour principal inchangé : bilan, progression, lecture IA, erreurs, questions, ouverture")
        self.assertLess(b.index("importProgress = ImportProgress(done: 0"), b.index("Task.detached(priority: .userInitiated)"),
                        "progression initiale publiée avant le travail détaché")
        self.assertIn('if case .refused(.backup) = admission { lastError = String(localized: "Sauvegarde en cours', b)
        # AV-DIAG-015 : la corbeille est lue sur le fil principal ; son texte passe par l'alerte, sans restaurer ni ouvrir.
        self.assertEqual(b.count("isTrashed: { id in await MainActor.run { self.trash.contains(id) } },"), 1)
        self.assertEqual(b.count('String(localized: "« \\(title) » était dans la corbeille'), 1)
        self.assertNotIn("restoreFromTrash", b)
        self.assertNotIn("trash.remove", b)
        batch = (ROOT / "Packages/KyokashoKit/Sources/ReaderCore/ImportBatch.swift").read_text(encoding="utf-8")
        for exit_ in ('refuse("import_refus_stockage")', 'refuse("import_refus_sauvegarde")', 'child("import_fichier")',
                      "tally.record(ImportJourneyTally.file(for: error), child: file)", "tally.record(.duplicate, child: file)"):
            self.assertIn(exit_, batch)
        self.assertNotIn("String(localized", batch, "aucune chaîne localisée dans le paquet")

    def test_category_question_drawn_on_home(self):
        # AV-DIAG-016 : la question reflète la file, dessinée sur l'accueil ; une alerte iOS se perdait sous une erreur ou une feuille.
        for path in (ROOT / "App").rglob("*.swift"):
            self.assertNotIn('.alert("Livre, manuel ou manga ?"', path.read_text(encoding="utf-8"), f"alerte revenue : {path.name}")
        root = (ROOT / "App/KyokashoApp.swift").read_text(encoding="utf-8")
        self.assertIn("private var showsCategoryQuestion: Bool {\n"
                      "        !showsReader && model.storageRecoveryError == nil && !model.categoryQuestions.isEmpty\n    }", root)
        self.assertEqual(root.count(".overlay { if showsCategoryQuestion { CategoryQuestionCard().atelierFontDesign() } }"), 1)
        self.assertEqual(root.count("CategoryQuestionCard("), 1)
        self.assertEqual(root.count(".overlay(alignment: .top) { if showsReader { CategoryQuestionNotice().atelierFontDesign() } }"), 1)
        self.assertIn(".accessibilityHidden(showsReader || showsCategoryQuestion)", root, "bibliothèque masquée à VoiceOver")
        banner = root[root.index("DiagnosticSizeBanner()"):][:200]
        self.assertIn(".allowsHitTesting(!showsCategoryQuestion)", banner, "bannière inactive sous la question")
        self.assertIn(".accessibilityHidden(showsCategoryQuestion)", banner, "bannière masquée sous la question")

        card = body("App/Library/CategoryQuestionCard.swift", "struct CategoryQuestionCard", "/// Lecture en cours")
        self.assertIn("guard model.categoryQuestions.first?.id == document.id else { return }", card)
        for reply in ("model.answerCategory(category)", "model.answerManga()", "model.answerCategory(nil)"):
            self.assertEqual(card.count(f"Button {{ answer(document) {{ {reply} }} }}"), 1, reply)
        self.assertEqual(card.count("model.answer"), 3, "aucune réponse hors de la comparaison d'identifiant")
        for forbidden in ("keyboardShortcut", "Gesture", "role: .cancel"):
            self.assertNotIn(forbidden, card, "ni touche ni voile ne ferme la question")
        self.assertIn("ScrollView { content(document) }", card, "réponses atteignables en texte agrandi")
        notice = (ROOT / "App/Library/CategoryQuestionCard.swift").read_text(encoding="utf-8").split("struct CategoryQuestionNotice", 1)[1]
        self.assertIn(".allowsHitTesting(false)", notice, "l'avis ne gêne pas la lecture")
        self.assertIn("guard finished, !model.categoryQuestions.isEmpty else { return }", notice)
        self.assertNotIn("model.answer", notice)

    def test_export_root_and_exit_wiring(self):
        # E4 option A, A3 (AV-DIAG-013) : lectures préalables dans `ReaderCore/ExportPreflight` (comportement éprouvé dans
        # `ExportPreflightTests` jusqu'au disque) ; l'app garde l'appel, ses messages et la fabrication. Garde
        # structurelle du raccordement, pas une recette SwiftUI.
        b = body("App/Library/DocumentExport.swift", "private func start()", "\n    }\n}")
        self.assertEqual(b.count("DiagnosticJourney(.export"), 1)
        whole_text = (ROOT / "App/Library/DocumentExport.swift").read_text(encoding="utf-8")
        self.assertNotIn("CapturedEvents", whole_text, "logique de capture déplacée dans le paquet")
        self.assertNotIn("emit(.erreur", whole_text, "aucun niveau forcé : retransmission au niveau de l'événement")
        self.assertIn("let forward: ExportPreflight.Capture = { DiagnosticCenter.shared.emit($0.level, $0) }", b)
        self.assertEqual(b.count("ExportPreflight.annotations(journey: journey, forward: forward, read:"), 1)
        self.assertEqual(b.count("ExportPreflight.cards(journey: journey, hasTemplate: picked != nil, forward: forward, read:"), 1)
        self.assertIn("""try ExportReads.annotations(model.database, documentId: doc.id, pages: pages, includingOCR: format == .markdown,
                                            report: capture)""", b)
        self.assertIn("return try ReviewStoreReads.exportCards(review.store, documentId: doc.id, templateId: picked.1,", b)
        self.assertIn("let picked = review.defaultTemplate.flatMap { template in template.id.map { (template, $0) } }", b)
        self.assertIn("if format == .annotated || format == .images || format == .markdown {\n            switch ExportPreflight.annotations(", b,
                      "annotations lues seulement pour ces trois formats")
        self.assertIn("if format == .cards {", b)
        # Les deux lectures précèdent le premier effet de fabrication ; chaque sortie non prête rend la main.
        first_effect = min(b.index("working = (0, total)"), b.index("Task.detached(priority: .userInitiated)"),
                           b.index("DocumentExport.folder()"))
        self.assertLess(b.index("ExportPreflight.cards("), first_effect)
        self.assertLess(b.index("ExportPreflight.annotations("), b.index("ExportPreflight.cards("), "ordre des lectures inchangé")
        self.assertLess(b.index("ExportReads.pageTransforms("), b.index("ExportPreflight.annotations("), "rotations lues d'abord")
        prelude = b[b.index("ExportPreflight.annotations("):first_effect]
        for arm, message in (("case .stopped:\n                self.error = String(localized: \"Les annotations de ce document n'ont pas pu être lues", "annotations"),
                             ("case .refusedNoTemplate: error = String(localized: \"Aucun modèle de carte.\"); return", "modèle"),
                             ("case .stopped:\n                error = String(localized: \"Les cartes de ce document n'ont pas pu être lues", "cartes"),
                             ("case .refusedNoCard: error = String(localized: \"Aucune carte créée depuis ce document.\"); return", "aucune carte"),
                             ("case .silent: return", "silence cartes"),
                             ("case .silent, .refusedNoTemplate, .refusedNoCard: return", "silence annotations")):
            self.assertIn(arm, prelude, message)
        for stop in ("Les annotations de ce document n'ont pas pu être lues", "Les cartes de ce document n'ont pas pu être lues"):
            segment = prelude[prelude.index(stop):]
            self.assertTrue(segment[:segment.index("\n            case")].rstrip().endswith("return"), f"sortie après « {stop} »")
        self.assertEqual(prelude.count("case .ready("), 2)
        self.assertIn("case .ready(let read): annotations = read", prelude)
        self.assertIn("cards = (list, picked.0, review.store.mediaRoot)", prelude)
        for exit_ in ("ExportJourneyConclusion.decide(replaced: run != runId, closed: closedRun == runId", ".close(journey)"):
            self.assertIn(exit_, b)
        preflight = (ROOT / "Packages/KyokashoKit/Sources/ReaderCore/ExportPreflight.swift").read_text(encoding="utf-8")
        for exit_ in ('refuse("export_refus_modele")', 'refuse("export_refus_aucune_carte")', 'journey.cancel("export")',
                      "journey.transfer(last)"):
            self.assertIn(exit_, preflight)
        self.assertNotIn("String(localized", preflight, "aucune chaîne localisée dans le paquet")
        whole = whole_text
        self.assertIn(".onDisappear { closedRun = run; task?.cancel() }", whole, "disparition interactive marquée")
        self.assertIn('Button("Fermer") { closedRun = run; dismiss() }', whole, "fermeture par le bouton marquée au geste")
        self.assertNotIn("pages égalisées indisponibles", (ROOT / "App/Library/DocumentExport.swift").read_text(encoding="utf-8"),
                         "ligne legacy du même échec retirée")


if __name__ == "__main__":
    unittest.main()
