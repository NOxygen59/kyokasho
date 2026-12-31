# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
from pathlib import Path
import re
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]


class IPadUXTests(unittest.TestCase):
    def test_pencil_is_restorable_after_explicit_choice(self):
        source = (ROOT / "App/Reader/ReaderScreen.swift").read_text()
        action = source.split("case .lookupPencil:", 1)[1].split("#endif", 1)[0]
        self.assertLess(action.index("pencilOption = true"), action.index("reader.pencilLookup = true"))
        self.assertIn('@AppStorage("pencil.lookupOption")', source)

    def test_language_recovery_in_settings(self):
        source = (ROOT / "App/Design/Themes.swift").read_text()
        self.assertIn("AppLanguagePicker()", source)
        self.assertNotRegex(source, r"#if targetEnvironment\(macCatalyst\)\s+AppLanguagePicker\(")

    def test_diagnostics_for_translation_outcomes(self):
        source = (ROOT / "App/Dictionary/LookupPopup.swift").read_text().split('DiagnosticJourney(.traduction, "mot_fr")')[1]
        for outcome in ['refuse("mot_fr_modele"', 'refuse("mot_fr_non_unique"', 'cancel("mot_fr"', 'fail("mot_fr"']:
            self.assertIn("journey." + outcome, source)
        self.assertLess(source.index("self.french[sense] = .choices(choices"), source.index("journey.succeed"))

    def test_home_choices_survive_a_restart(self):
        library = (ROOT / "App/Library/LibraryView.swift").read_text()
        controls = (ROOT / "App/Library/HomeControls.swift").read_text()
        self.assertIn('@AppStorage("home.session.compact") private var compactSession = true', library)
        self.assertIn('@AppStorage("home.session.cards") private var showCards = true', controls)
        self.assertIn('@AppStorage("home.session.notes") private var showNotes = true', controls)

    def test_customize_button_has_its_own_strip(self):
        library = (ROOT / "App/Library/LibraryView.swift").read_text()
        self.assertIn(".padding(.bottom, offersSession && !compactSession ? 56 : 0)", library)
        self.assertIn("alignment: .bottomTrailing)", library)

    def test_word_translation_uses_qwen_and_shows_why_it_cannot_start(self):
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text()
        translator = (ROOT / "Packages/GLMOCRKit/Sources/GLMOCRKit/PageTranslator.swift").read_text()
        self.assertIn("PageTranslator.forWord", popup)
        self.assertNotIn("PageTranslator.current", popup)
        self.assertIn("(error as? LocalAINotReady)?.errorDescription ??", popup)
        self.assertIn("forKey: wordKey) ?? ModelSpec.qwen35chat4b.id)", translator)
        self.assertIn("acquireIfFree(directory: directory)", translator)
        # Deuxième demande pendant le chargement du modèle : elle attend, sans fausse alerte de mémoire.
        self.assertIn("if status.loaded != directory, status.loading != directory {", translator)
        self.assertEqual(popup.count("askTask = Task"), 0)
        self.assertEqual(popup.count("run { [weak self] in"), 2)
        run = popup.split("private func run(", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(run.index("await previous?.value"), run.index("await work()"))
        self.assertIn("guard round == kanjiRound else { return }", popup)

    def test_installing_a_dictionary_keeps_reading_and_translation(self):
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text()
        refresh = popup.split("func refreshAfterInstall()", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("preferredReading: startReading", refresh)
        self.assertIn("refreshing: true", refresh)
        self.assertIn("if !refreshing { stack.append(.loading(query)) }", popup)
        self.assertNotIn("suggestions", refresh)
        # Vide puis lecture renseignée : la clé de la traduction ne change pas.
        self.assertIn("return JapaneseHeadword(q)", popup)
        self.assertIn("return JapaneseHeadword(term.expression)", popup)

    def test_pencil_touch_outdates_the_previous_search(self):
        navigation = (ROOT / "App/Reader/ReaderController+Navigation.swift").read_text()
        tap = navigation.split("func handlePencilTap", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(tap.index("tapLookupGeneration += 1"), tap.index("tapGeneration: generation"))

    def test_kits_page_shows_real_sizes_and_shared_model_once(self):
        kits = (ROOT / "App/Settings/AIKitsSections.swift").read_text()
        page = (ROOT / "App/Settings/SettingsNavigation.swift").read_text()
        # Seuls les fichiers absents comptent, et un modèle déjà en route n'est ni recompté ni relancé.
        self.assertIn("missing.filter { downloads.progress[$0.id] == nil }", kits)
        self.assertIn("downloads.store.remainingSize(pending)", kits)
        # Rapide et Complet partagent OvisOCR3 : chaque ligne n'annule que son propre modèle.
        self.assertIn("models: ModelSpec.duoModels, own: [.paddleocrvl]", kits)
        self.assertIn("own.forEach(downloads.cancel)", kits)
        # Le chat reste derrière son verrou ; la traduction, non.
        self.assertLess(kits.index("if ownerUnlocked {"), kits.index('Label("Discuter"'))
        self.assertGreater(kits.index("if ownerUnlocked {"), kits.index('Label("Traduire"'))
        # Aucun écran perdu.
        for wanted in ("ReadingKitSection()", "OCRModelsSection(group: .translate)", "AIChatSettingsView()", "ModelsView()",
                       "OCRModelsSection(group: .voice)", "OCRModelsSection(group: .layout)", "MorphologySection()"):
            self.assertIn(wanted, page[page.index("struct AISettingsPreview"):])

    def test_kits_replace_every_engine_choice(self):
        app = {path: path.read_text() for path in (ROOT / "App").rglob("*.swift")}
        for path, code in app.items():
            for gone in ("OCREngineChoice.allCases", "readerDefaults.ocrEngine", "keepPinnedEngineForDocument", "CompareEnginesView"):
                self.assertNotIn(gone, code, path.name)
        models = (ROOT / "App/Settings/OCRModelsView.swift").read_text()
        # Les deux modèles du kit de base s'installent et se suppriment ensemble.
        self.assertIn("ForEach(ModelSpec.baseKit) { row($0, inKit: true) }", models)
        self.assertIn("ModelSpec.baseKit.forEach(downloads.delete)", models)
        self.assertIn("if downloads.installed.contains(ModelSpec.glmocr.id) { row(.glmocr", models)
        panel = (ROOT / "App/Study/StudyPanel.swift").read_text()
        self.assertEqual(panel.count("runOCR(engine: OCREngineID.ndlocr, force: true)"), 2)
        self.assertIn("reader.ocrPage?.engine == OCREngineID.vision { MissingKitNote() }", panel)
        ocr = (ROOT / "App/Reader/ReaderController+OCR.swift").read_text()
        run = ocr.split("func runOCR(", 1)[1].split("func focus(", 1)[0]
        # Les corrections ne cèdent leur place qu'après une nouvelle lecture réussie.
        self.assertLess(run.index("service.page("), run.index("if force, page.lines.isEmpty {"))
        self.assertLess(run.index("if force, page.lines.isEmpty {"), run.index("service.releaseCorrections("))
        # L'analyse part de la lecture affichée : jamais d'une autre, ajoutée à côté d'une page corrigée.
        analysis = (ROOT / "App/Library/DocumentAnalysisService.swift").read_text()
        self.assertEqual(analysis.count("service.startingPage("), 2)
        self.assertIn("await ocr.retained(", analysis)
        self.assertNotIn("OCRService.resolve(", analysis)
        # Même règle pour la vérification par l'IA : une seule façon de trouver la lecture d'une page.
        verify = (ROOT / "App/Reader/ReaderController+Verification.swift").read_text()
        self.assertIn("ocr = await self.cachedOCR(source: source)", verify)
        self.assertIn("ocr = await service.retained(", verify)
        search = (ROOT / "App/Reader/ReaderController+Search.swift").read_text()
        self.assertIn("service.startingPage(", search)
        for path, code in app.items():
            if path.name != "ReaderController+OCR.swift":
                self.assertNotIn("OCRSelectionPolicy.cacheOrder", code, path.name)

    def test_first_launch_offers_kits_and_confirms_before_skipping(self):
        intro = (ROOT / "App/Settings/IntroViews.swift").read_text()
        first = intro.split("private struct FirstReading", 1)[1].split("struct IntroPresenter", 1)[0]
        self.assertIn("guard !replay, !downloads.has(ModelSpec.baseKit) else { finish(importing); return }", first)
        self.assertIn('Button("Plus tard") { confirmingNoKit = true }', first)
        self.assertIn('Button("Continuer sans kit") { finish(wantsImport) }', first)
        # Aucune autre sortie : tout passe par `leave`, l'installation ou la confirmation.
        self.assertEqual(first.count("finish(wantsImport)"), 2)
        self.assertNotIn("finish(false)", first)
        self.assertNotIn("finish(true)", first)

    def test_full_kit_reads_a_book_in_batches(self):
        scan = (ROOT / "App/Library/DocumentScan.swift").read_text()
        self.assertIn("let lot = kit == .auto ? completeLot : 1", scan)
        self.assertIn("await DeepChain.run(pages: todo, batch: lot", scan)
        # L'analyse du document passe devant, même au milieu d'un lot.
        self.assertEqual(scan.count("try await checkAnalysis()"), 3)
        keep = scan.split("func keep(", 1)[1].split("func failed(", 1)[0]
        self.assertLess(keep.index("Task.checkCancellation()"), keep.index("DocumentAITextStore.write("))
        self.assertLess(keep.index("fileExists"), keep.index("DocumentAITextStore.write("))

    def test_word_without_dictionary_offers_sizes_zip_and_catalogue(self):
        missing = (ROOT / "App/Dictionary/MissingDictionaryView.swift").read_text()
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text()
        for wanted in ['"jmdict-fr", "jitendex"', "entry.approxBytes", "service.install(entry, model: model)",
                       "service.errors[entry.id]", "model.lastError", "model.cancelImport()", "service.cancel()"]:
            self.assertIn(wanted, missing)
        # Présentés par la fiche : la vue sans dictionnaire disparaît dès que l'un d'eux répond.
        self.assertNotIn("Sheet(", missing)
        self.assertNotIn(".fileImporter(", missing)
        self.assertIn(".fileImporter(isPresented: $importer", popup)

    def test_nothing_closes_the_card_under_its_file_picker(self):
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text()
        panel = (ROOT / "App/Study/StudyPanel.swift").read_text()
        screen = (ROOT / "App/Reader/ReaderScreen.swift").read_text()
        self.assertIn(".onChange(of: catalog || importer || manage) { session.presenting = $0 }", popup)
        self.assertIn("guard let open = bubble, pageChanged || !open.session.presenting else { return }", panel)
        # Changer de page ferme quand même : la fiche garderait sinon le mot d'une autre page.
        self.assertIn("closeBubble(pageChanged: true)", panel)
        # Un mot trouvé en retard ne remplace pas la fiche ; le verrou est posé avant l'ouverture.
        self.assertIn("guard lookup?.presenting != true else { return }", panel)
        self.assertIn("reader.lookupHeld = $0", screen)
        self.assertIn("guard !lookupHeld else { return }", (ROOT / "App/Reader/ReaderController.swift").read_text())
        for name in ("catalog", "importer"):
            self.assertIn("session.presenting = true; %s = true" % name, popup)
        self.assertIn("!lookup.held, !lookup.presenting, HoverLookupMode.closesOnShiftRelease", screen)

    def test_new_dictionary_refreshes_any_empty_card(self):
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text()
        refresh = popup[popup.index("func refreshAfterInstall()"):popup.index("func pushFrench(")]
        # Une tuile kanji sans fiche finit aussi en page de mots vide, sans mot de départ.
        self.assertIn("case .terms(let query, let results)? where results.isEmpty:", refresh)
        self.assertIn("case .loading(let query)? where query == startQuery:", refresh)

    def test_ocr_window_has_one_action_per_missing_piece(self):
        cards = (ROOT / "App/Study/OCRStateCards.swift").read_text()
        self.assertIn("if !dictionary.hasLookupDictionaries {", cards)
        self.assertIn("if dictionary.database == nil {", cards)
        self.assertIn("downloads.start(spec)", cards)
        self.assertIn("downloads.errors[spec.id]", cards)
        self.assertIn("OCRDictionaryCard(dictionary: model.dictionary)", (ROOT / "App/Study/StudyPanel.swift").read_text())
        bar = (ROOT / "App/Study/AILayoutView.swift").read_text()
        self.assertIn("OCRTranslatorCard()", bar)
        self.assertIn("@ObservedObject private var downloads = ModelDownloads.shared", bar)

    def test_cancelled_import_is_not_an_error(self):
        missing = (ROOT / "App/Dictionary/MissingDictionaryView.swift").read_text()
        self.assertIn("if finished, cancelled { model.lastError = nil; cancelled = false }", missing)
        # Une vraie erreur déjà affichée survit à « Annuler », et un seul ZIP à la fois évite un échec caché.
        self.assertIn("cancelled = model.lastError == nil", missing)
        popup = (ROOT / "App/Dictionary/LookupPopup.swift").read_text()
        self.assertNotIn("allowsMultipleSelection", popup)
        self.assertIn("DictionaryCatalogService.shared.working != nil", popup)

    def test_an_active_dictionary_is_not_offered_again(self):
        missing = (ROOT / "App/Dictionary/MissingDictionaryView.swift").read_text().split("func action(", 1)[1]
        self.assertLess(missing.index("} else if installed != nil {"), missing.index("service.install(entry"))

    def test_visiting_a_card_page_keeps_the_reading_position(self):
        navigation = (ROOT / "App/Reader/ReaderController+Navigation.swift").read_text()
        save = navigation.split("func scheduleSavePosition() {", 1)[1].split("\n    }\n", 1)[0]
        held = save.index("if CardTrip.shared.holds(id) { return }")
        # Ni annuler l'écriture en attente de la vraie page, ni la remplacer.
        self.assertLess(held, save.index("savePositionWork?.cancel()"))
        self.assertLess(held, save.index("model.latestReadingPage[id] = page"))
        opened = (ROOT / "App/Reader/ReaderController.swift").read_text().split("func markOpened() {", 1)[1]
        self.assertIn("CardTrip.shared.holds(id) ? CardTrip.readingPage(of: id, in: model)", opened)

    def test_looking_at_a_card_never_answers_it(self):
        trip = (ROOT / "App/Review/CardTrip.swift").read_text()
        for write in (".record(", ".update(", "ReviewJourney.answer", "ReviewScheduler"):
            self.assertNotIn(write, trip)
        resume = (ROOT / "App/Review/ReviewScreen.swift").read_text().split("func resumeSession()", 1)[1].split("\n    }\n", 1)[0]
        self.assertNotIn("answer(", resume)
        self.assertIn("card.reps == session.card.reps", resume)
        # Une carte supprimée pendant le détour ne bloque pas « Annuler » pour les autres.
        self.assertIn("undoStack = try undoable(session.undoStack)", resume)

    def test_a_card_deleted_during_review_does_not_block_undo(self):
        screen = (ROOT / "App/Review/ReviewScreen.swift").read_text()
        self.assertIn("onDismiss: { dropGoneAnswers(); advance(excluding: nil) }", screen)
        self.assertIn("undoStack = try undoable(session.undoStack)", screen)

    def test_compact_home_can_close_every_book(self):
        """Accueil compact (défaut) : il cache « Reprendre », donc « Fermer » doit y être, pour le livre montré et les autres."""
        controls = (ROOT / "App/Library/HomeControls.swift").read_text().split("struct SessionPreview: View {", 1)[1]
        self.assertIn("ResumeCloseButton(skin: skin, document: document)", controls)
        self.assertIn("ResumeCloseButton(skin: .current, document: document)", controls)
        self.assertIn("bar(Array(content.resume.dropFirst()))", controls)
        self.assertIn(".onDisappear { showOthers = false }", controls)
        self.assertIn("sidebar.frame(width: 248).padding(.bottom, usesSession ? 135 : 0)", (ROOT / "App/Library/LibraryView.swift").read_text())

    def test_books_pass_behind_the_compact_home_panel(self):
        """La liste s'arrêtait 200 points avant le bas : une bande vide passait pour un fond (recette 1.8.4 (137))."""
        library = (ROOT / "App/Library/LibraryView.swift").read_text()
        self.assertIn("if usesSession { return 214 }", library)
        self.assertNotIn(".padding(.bottom, usesSession ? 200 : 0)", library)
        # Panneaux transparents (Tokyo, Aquarelle) : la couleur de la page dessous, sinon les livres se lisent à travers.
        controls = (ROOT / "App/Library/HomeControls.swift").read_text()
        self.assertIn(".background(Atelier.canvas, in: RoundedRectangle(cornerRadius: radius", controls)
        self.assertNotIn("homePanel(", controls.split("struct SessionPreview: View {", 1)[1])

    def test_settings_links_live_in_a_section(self):
        # Une ligne hors `Section` forme son propre groupe : écarts irréguliers (recette 1.8.5 (138)).
        page = (ROOT / "App/Settings/SettingsNavigation.swift").read_text().split("AIKitsSections {", 1)[1].split(".listRowBackground", 1)[0]
        self.assertIsNone(re.search(r"^ {16}(SettingsRouteLink|NavigationLink)", page, re.M))
        for path in (ROOT / "App").rglob("*.swift"):
            self.assertIsNone(re.search(r'(header: String|localized: |Text\()"[1-7] · (?!Colle)', path.read_text()), path.name)

    def test_settings_pages_use_the_theme(self):
        """Fond et lignes du thème : une liste ou un formulaire passe par `ThemedForm` ou `ThemedList`."""
        # Fichiers figés, en attente de l'accord de NOxygen59.
        frozen = {"DictionaryCatalogService.swift", "DocumentExport.swift", "LibraryBackupService.swift", "ThemedForm.swift",
                  "AddPagesView.swift", "RemovePagesView.swift"}  # empreinte tenue par PLAN-DIAG-001 (E4 L10)
        for page in (ROOT / "App").rglob("*.swift"):
            if page.name not in frozen:
                self.assertNotRegex(page.read_text(), r"(?<![\w.])(Form|List) \{", page.name)

    def test_reading_kit_choice_is_visible_when_both_are_installed(self):
        kits = (ROOT / "App/Settings/AIKitsSections.swift").read_text()
        self.assertIn(".count > 1 { ReadingKitPicker() }", kits)
        self.assertIn("let _ = (kitChoice, translatorChoice)", kits)

    def test_page_text_is_never_cut_at_the_bottom(self):
        """Marges comptées dans la hauteur, nouvelle mesure quand le zoom change, filet qui ne tourne pas en boucle."""
        web = (ROOT / "App/Study/FuriganaText.swift").read_text()
        self.assertIn("body{display:flow-root}", web)
        observer = web.split("func attachScrollPolicy(", 1)[1].split("func detachScrollPolicy(", 1)[0]
        self.assertIn("change.oldValue != change.newValue", observer)
        self.assertIn("self.fitHeight(view)", observer)
        check = web.split("private func checkOverflow(", 1)[1].split("func applyScrollPolicy(", 1)[0]
        self.assertIn("CGFloat(sizes[0]) > self.cssHeight + 1", check)
        self.assertIn("guard taller || abs(", check)
        self.assertIn("!web.scrollView.isZooming, !web.scrollView.isZoomBouncing", check)
        self.assertIn("overflowCheck?.cancel()", web.split("func detachScrollPolicy(", 1)[1][:120])

    def test_page_layout_shows_the_latest_text(self):
        layout = (ROOT / "App/Study/AILayoutView.swift").read_text()
        load = layout.split("private func load() async {", 1)[1].split("static let languageSwitchScript", 1)[0]
        self.assertIn("let token = loads.advance()", load)
        self.assertLess(load.index("loads.isCurrent(token)"), load.index("html = built"))
        panel = (ROOT / "App/Study/StudyPanel.swift").read_text()
        self.assertIn(".onChange(of: reader.focusSource) { _ in matches = [] }", panel)

    def test_update_banner_reports_only_its_own_failures(self):
        banner = (ROOT / "App/Dictionary/DictionaryUpdateBanner.swift").read_text()
        self.assertIn("failed = (failed + launched).filter { service.errors[$0] != nil }", banner)
        self.assertIn("let failed = failed.filter(isInstalled)", banner)
        self.assertIn("if service.working == nil { launched = [] }", banner)
        self.assertLess(banner.index("launched = service.offeredUpdates"), banner.index("service.installOfferedUpdates("))

    def test_a_done_undo_is_never_shown_as_a_failure(self):
        undo = (ROOT / "App/Review/ReviewScreen.swift").read_text().split("private func undo() {", 1)[1]
        self.assertIn("current = try ReviewJourney.undo(", undo)
        self.assertEqual(undo.count("try "), 1, "rien d'autre ne peut échouer après l'annulation")

    def test_card_draft_survives_until_saved_or_dropped(self):
        editor = (ROOT / "App/Review/CardBrowserView.swift").read_text().split("struct CardEditor", 1)[1]
        self.assertLess(editor.index("try ReviewJourney.edit(card, store: review.store)"), editor.index("CardDrafts.set(nil"))
        # Carte changée depuis : le brouillon n'est jamais appliqué tout seul.
        self.assertIn("if draft.base == card.fields {", editor)
        self.assertIn("try ReviewJourney.delete(id, store: review.store)", editor)
        # Brouillons illisibles : mis de côté avant de rendre une liste vide, que la prochaine saisie enregistrera.
        read = (ROOT / "App/Review/CardTrip.swift").read_text().split("static func all(", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("if !kept.contains(data) { defaults.set(kept + [data], forKey: unreadableKey) }\n            return [:]", read)

    def test_grammar_session_never_leaks_into_the_full_one(self):
        review = (ROOT / "App/Review/ReviewScreen.swift").read_text()
        # Une séance de grammaire quittée pour un livre, puis abandonnée, ne limite pas « Révisions » à la grammaire.
        self.assertIn("guard session.grammarOnly == grammarOnly, session.isFromStudy == isFromStudy else { return false }", review.split("func resumeSession()", 1)[1])
        self.assertIn("review.store.next(grammarOnly: grammarOnly,", review)
        self.assertNotIn("dismiss() }", review, "fermer passe par `leave`, qui ramène à « Étudier »")
        library = (ROOT / "App/Library/LibraryView.swift").read_text()
        self.assertIn("CardTrip.shared.session?.grammarOnly == true ? .grammar : CardTrip.shared.session?.isFromStudy == true ? .study : .all", library)
        self.assertIn("ReviewScreen(grammarOnly: kind == .grammar, isFromStudy: kind != .all)", library)

    def test_a_book_sentence_is_checked_before_it_enters_a_card(self):
        view = (ROOT / "App/Grammar/GrammarPointView.swift").read_text()
        self.assertEqual(view.count(".addSentence("), 1)
        self.assertIn(".addSentence(", view.split("struct GrammarSentenceSheet", 1)[1])

    def test_a_book_sentence_needs_its_page_on_screen(self):
        sheet = (ROOT / "App/Grammar/GrammarPointView.swift").read_text().split("struct GrammarSentenceSheet", 1)[1]
        self.assertIn(".disabled(saving || image == nil ||", sheet)
        self.assertIn("imageFailed = $0 == nil", sheet)

    def test_grammar_drops_a_removed_book_before_waiting(self):
        read = (ROOT / "App/Grammar/GrammarModel.swift").read_text().split("func readBooks(", 1)[1]
        cleared = read.index("(sightings, pageCounts, pagesRead) = ([:], [:], 0)")
        self.assertLess(cleared, read.index("await "))
        self.assertLess(read.index("guard await publish(run)"), read.index("MorphologyService.shared.mecab"))

    def test_study_reads_only_new_or_changed_books(self):
        read = (ROOT / "App/Grammar/GrammarModel.swift").read_text().split("func readBooks(", 1)[1].split("private func publish(", 1)[0]
        self.assertLess(read.index("BookMatches.saved("), read.index("let changed = documents.filter { cache[$0.id]?.stamp != stamps[$0.id] }"))
        # Rien de nouveau : ni progression, ni lecture.
        self.assertLess(read.index("guard !changed.isEmpty else { return }"), read.index("progress = 0"))
        self.assertIn("for document in changed {", read)
        self.assertNotIn("for document in documents", read)

    def test_study_hides_a_changed_book_until_it_is_read_again(self):
        model = (ROOT / "App/Grammar/GrammarModel.swift").read_text()
        read, rest = model.split("func readBooks(", 1)[1].split("private func publish(", 1)
        # Phrases gardées pour l'examen depuis : leur livre se cache avant toute attente, même si un autre est retiré.
        dropped = read.index("stamps = stamps.filter { kept[$0.key] == reserved[$0.key] }")
        self.assertLess(dropped, read.index("if shown.keys.contains(where: { stamps[$0] == nil }) {"))
        self.assertLess(dropped, read.index("await "))
        # Livre changé : caché avant d'être relu.
        before = read.split("stamps = found", 1)[1].split("for document in changed {", 1)[0]
        self.assertIn("guard await publish(run) else { return }", before)
        self.assertIn("let snapshot = BookMatches.current(cache, stamps: stamps)", rest)
        self.assertIn("guard now != shown else { return true }", rest)
        # Page illisible : le livre est repris à la prochaine ouverture.
        self.assertIn("if !isWhole { stamps[id] = UUID().uuidString }", read)
        self.assertNotIn("DocumentAITextStore.read(", read)
        # Le dossier : un accès à la fois.
        self.assertIn("await onDisk { BookMatches.saved(", read)
        self.assertIn("await onDisk { do { try book.save(", rest)

    def test_study_titles_show_their_readings(self):
        lesson, point, words, rows = ((ROOT / path).read_text() for path in (
            "App/Study/StudyLessonView.swift", "App/Grammar/GrammarPointView.swift", "App/Study/StudyWordView.swift", "App/Study/StudyView.swift"))
        self.assertIn("headline(item.title, lesson.reading)", lesson)
        self.assertIn("headline(point.title)", point)
        self.assertIn('chip(item.title, item.level, reading: item.lesson?.reading ?? "")', words)
        self.assertIn('row(.item(item.id), item.title, reading: item.lesson?.reading ?? "",', rows)
        pieces = (ROOT / "App/Study/StudyPieces.swift").read_text()
        self.assertIn("StudyRubyText(value).appContextMenu", pieces.split("func text(", 1)[1].split("func headline(", 1)[0])
        self.assertIn("StudyRubyText(value, size: 15)", pieces.split("func tag(", 1)[1].split("func link(", 1)[0])

    def test_translator_can_stop_without_text_and_checks_its_languages(self):
        self.assertIn(".disabled(empty && !translator.busy)", (ROOT / "App/Study/TranslatorView.swift").read_text())
        # Un début de traduction ou une traduction trop longue ne remplace jamais le texte de départ.
        swap = (ROOT / "App/Study/TextTranslator.swift").read_text().split("func swap()", 1)[1].split("func clear()", 1)[0]
        self.assertLess(swap.index("isComplete"), swap.index("text = result"))
        self.assertLess(swap.index("guard result.count <= TextTranslation.maxLength"), swap.index("text = result"))
        translate = (ROOT / "App/Study/TextTranslator.swift").read_text().split("func translate()", 1)[1]
        # Refus avant d'effacer : la traduction gardée reste à l'écran.
        self.assertLess(translate.index("languages.contains(from), languages.contains(to)"), translate.index("clearResult()"))

    def test_new_operations_reach_the_diagnostic(self):
        trip = (ROOT / "App/Review/CardTrip.swift").read_text()
        self.assertIn('DiagnosticJourney(.cartes, "carte_page"', trip)
        back = trip.split("func goBack(", 1)[1]
        # L'issue est posée avant de quitter le livre : `opened` fermerait sinon le trajet en « annule ».
        self.assertLess(back.index('finish("carte_page_retour")'), back.index("model.openDocumentId = nil"))
        self.assertIn('journey?.cancel("carte_page")', trip.split("func opened(", 1)[1])
        resume = (ROOT / "App/Review/ReviewScreen.swift").read_text().split("func resumeSession()", 1)[1].split("\n    }\n", 1)[0]
        for outcome in ("succeed(", "refuse(", "fail("):
            self.assertIn("journey." + outcome, resume)
        models = (ROOT / "App/Settings/OCRModelsView.swift").read_text()
        for outcome in ('succeed("modele_telechargement"', 'cancel("modele_telechargement"', 'fail("modele_telechargement"',
                        'fail("modele_suppression"'):
            self.assertIn("journey." + outcome, models)
        self.assertNotIn("try? store.delete(spec)", models)

    @unittest.skipUnless(shutil.which("node"), "Node requis pour le script WebKit")
    def test_glossary_hit_testing(self):
        subprocess.run(["node", "tests/glossary_hit_testing.cjs"], cwd=ROOT, check=True)
