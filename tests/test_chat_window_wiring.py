# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-FENETRES-APP-001 E2 : chat de l'accueil dans une fenêtre de l'app. Remplace le contrôle de la recette 1.5.5
(10.3) : la feuille iOS fermée d'un toucher à côté empêchait ensuite d'ouvrir le livre ; il n'y a plus de feuille."""
import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"
LIBRARY = (APP / "Library/LibraryView.swift").read_text(encoding="utf-8")
LAYER = (APP / "Library/ChatWindow.swift").read_text(encoding="utf-8")
VIEW = (APP / "Settings/AIModelViews.swift").read_text(encoding="utf-8")
CHAT = VIEW[VIEW.index("struct QwenChatView: View {"):VIEW.index("/// Feuille de partage d'iOS")]


class ChatWindowWiringTests(unittest.TestCase):
    def test_home_chat_is_never_an_ios_sheet(self):
        for path in APP.rglob("*.swift"):
            self.assertNotRegex(path.read_text(encoding="utf-8"),
                                r"\.(appSheet|systemSheet|appScreen)\([^{]*\{[^{}]*\{? *QwenChatView", path.name)
        self.assertIn(".modifier(ChatWindowLayer())", LIBRARY)
        self.assertNotIn("\\.dismiss", CHAT)

    def test_window_closes_when_a_book_opens_or_the_chat_is_not_allowed(self):
        self.assertIn("guard ownerUnlocked, model.openDocumentId == nil else { return nil }", LAYER)
        self.assertIn("$0.id == window.documentId && $0.capabilities.chat", LAYER)
        self.assertIn(".onChange(of: document?.id) { if $0 == nil { window.documentId = nil } }", LAYER)

    def test_cited_page_waits_for_the_ai_to_stop(self):
        opening = LAYER[LAYER.index("private func open("):]
        steps = ["window.close()", "await QwenChatView.stopped()", "guard model.openRequestSerial == serial",
                 "model.latestReadingPage[document.id] = page", "model.openDocumentId = document.id"]
        self.assertEqual(sorted(steps, key=opening.index), steps)
        # L'arrêt est annoncé avant l'ouverture, sans compter sur la disparition de la vue (animée).
        self.assertIn("{ if leavesOnPage { stop() }; openPage(page) }", CHAT)
        self.assertIn("leavesOnPage: true", LAYER)
        stop = CHAT[CHAT.index("    private func stop() {"):CHAT.index("    private func startSelectedModel()")]
        steps = ["answering?.cancel()", "await previous?.value", "await answer?.value", "await start?.value", "await chat.stop()"]
        self.assertEqual(sorted(steps, key=stop.index), steps)
        # Un chargement déjà annulé n'attend pas l'arrêt qui l'attend lui-même.
        self.assertIn("guard !Task.isCancelled else { return }\n        await Self.stopped()", CHAT)

    def test_the_model_is_released_only_once_the_computation_is_over(self):
        engine = (APP.parent / "Packages/GLMOCRKit/Sources/GLMOCRKit/QwenChat.swift").read_text(encoding="utf-8")
        self.assertIn("producing = (task, stopped)", engine)
        # Annuler la tâche laisserait MLX démarrer après `synchronize()` (revue Codex, passage 3).
        self.assertNotIn("task.cancel() }", engine)
        self.assertEqual(engine.count("if stopped.withLock({ $0 }) { throw CancellationError() }"), 2)
        # Une réponse attend la précédente avant tout appel à MLX (revue Codex, passage 4).
        steps = ["let previous = producing?.task", "await previous?.value", "session.streamDetails(to:", "producing = (task, stopped)"]
        self.assertEqual(sorted(steps, key=engine.index), steps)
        stop = engine[engine.index("    public func stop() async {"):]
        steps = ["producing?.stopped.withLock { $0 = true }", "await producing?.task.value", "await session?.synchronize()", "session = nil",
                 "GLMModel.shared.release()", "GLMModel.shared.unload("]
        self.assertEqual(sorted(steps, key=stop.index), steps)

    def test_waiting_question_is_sent_as_typed_or_not_at_all(self):
        self.assertIn("if $0 != waitingQuestion { waitingQuestion = nil }", CHAT)
        self.assertIn("if let question, ready, question == draft { send() }", CHAT)
        show = CHAT[CHAT.index("    private func show(_ conversation: ChatConversation) {"):]
        self.assertLess(show.index("waitingQuestion = nil"), show.index("selectedConversation = conversation.id"))

    def test_conversations_of_every_book_are_listed_without_writing(self):
        source = (APP / "Library/ConversationList.swift").read_text(encoding="utf-8")
        self.assertIn("!trashed.contains(id)", source)
        self.assertIn("book.capabilities.chat", source)
        self.assertIn("if !deleted.isEmpty, model.libraryLoaded {", source)
        self.assertIn("window.listing && ownerUnlocked && model.openDocumentId == nil", LAYER)
        self.assertIn("conversations: ownerUnlocked ? { ChatWindow.shared.listing = true } : nil", LIBRARY)  # barre commune
        # Pendant une réponse : ni changement de conversation, ni suppression de celle qui s'écrit.
        self.assertIn("guard answering == nil, !loading else {\n                library.shown[key] = selectedConversation", CHAT)
        self.assertIn("guard !pending.contains(where: { library.isAnswering($0.conversation) }) else", source)
        self.assertIn("return current != id && library.isAnswering(current)", source)
        # Un chargement à la fois, même si la conversation affichée disparaît pendant le sien.
        self.assertIn("await oldSwitch?.value\n            await oldChat.stop()", CHAT)
        self.assertNotIn(".toolbar", source)
        # Confirmation restée ouverte : tout est revérifié avant la première écriture.
        delete = source[source.index("private func delete()"):]
        self.assertLess(delete.index("guard pending.isSubset(of: listed) else {"), delete.index("library.erase("))
        # Un chargement annulé ne touche plus ni l'erreur ni la question du suivant.
        self.assertIn("ready = true\n        } catch {\n            if Task.isCancelled { return }", CHAT)

    def test_general_chats_follow_the_owner_lock_and_never_open_from_the_reader(self):
        source = (APP / "Library/ConversationList.swift").read_text(encoding="utf-8")
        self.assertIn("window.general && ownerUnlocked && model.openDocumentId == nil", LAYER)
        self.assertEqual(LAYER.count("window.documentId == nil, !window.general, !window.listing else"), 2)
        self.assertIn("private var showsGeneral: Bool { !startsWithThisBook }", source)
        self.assertIn("books.filter { !isCollapsed($0.id) }.flatMap(\\.items) + generalItems.filter(isVisible)", source)

    def test_waiting_retry_targets_the_answer_that_was_touched(self):
        # Revue Codex B4 : un échange arrivé d'un autre écran pendant le chargement n'est pas remplacé à sa place.
        self.assertIn("guard ready else { waitingRegenerate = messages; prepareModel(); return }", CHAT)
        self.assertIn("else if let again, ready, again == messages { regenerate() }", CHAT)
        self.assertIn("guard ready else { waitingRegenerate = nil; waitingQuestion = draft; prepareModel(); return }", CHAT)

    def test_conversation_picker_stays_in_chat_and_stops_before_switching(self):
        self.assertNotIn("Sheet(isPresented: $showConversations", CHAT)
        self.assertIn("fieldFocused = false; showConversations = true", CHAT)
        self.assertIn(".overlay { if showConversations { conversationPicker } }", CHAT)
        picker = CHAT[CHAT.index("private var conversationPicker:"):CHAT.index("private var conversationBar:")]
        self.assertIn('Button("Fermer") { showConversations = false }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)', picker)
        choice = picker[picker.index("ConversationList("):]
        steps = ["library.shown[.book(book.id)] = id", "if book.id != document?.id { nextBook = book }",
                 "showConversations = false", "if let nextBook { stop(); openBook?(nextBook) }", "nextBook = nil"]
        self.assertEqual(sorted(steps, key=choice.index), steps)

    def test_conversation_headers_share_the_home_cover(self):
        source = (APP / "Library/ConversationList.swift").read_text(encoding="utf-8")
        header = source[source.index("private func header("):source.index("private func row(")]
        self.assertIn("if let document = book.document", header)
        self.assertIn("ResumeCover(document: document, width: 27, height: 36, radius: 4)", header)
        self.assertIn('Image(systemName: "books.vertical")', header)

    def test_reader_shows_one_page_while_chatting_without_saving_it(self):
        display = (APP / "Reader/ReaderController+Display.swift").read_text(encoding="utf-8")
        screen = (APP / "Reader/ReaderScreen.swift").read_text(encoding="utf-8")
        self.assertIn("if singlePageForChat { s.layout = .single }", display)
        self.assertEqual(screen.count("side == .study && studyTab == .chat"), 2)
        body = display[display.index("func setSinglePageForChat("):display.index("func update(settings")]
        self.assertIn("if pdf != nil, before.layout == .double { currentSourcePage = page }", body)
        # Le retour en double page recadre avant d'aller à la page : `go` annule le recadrage différé.
        self.assertLess(body.index("pdfView.fitToPage()"), body.index("go(toSource: page, animated: false)"))
        for writer in ("persist", "setDocumentOverride", "updateSettings", "UserDefaults"):
            self.assertNotIn(writer, body)

    def test_draft_survives_a_rebuilt_view(self):
        self.assertIn("library.drafts[selectedConversation] = $0.isEmpty ? nil : $0", CHAT)
        self.assertIn('draft = ""\n        library.drafts[conversation] = nil', CHAT)
        self.assertIn('draft = library.drafts[conversation.id] ?? ""', CHAT)

    def test_ai_loads_only_when_needed(self):
        opening = re.search(r"        \.task \{\n.*?\n        \}\n", CHAT, re.S).group(0)
        self.assertNotIn("startSelectedModel", opening)
        self.assertNotIn("prepareModel", opening)
        self.assertIn(".onChange(of: fieldFocused) { if $0 { prepareModel() } }", CHAT)
        self.assertIn("guard ready else { waitingRegenerate = nil; waitingQuestion = draft; prepareModel(); return }", CHAT)
        self.assertIn("guard ready || loading || fieldFocused else { return }", CHAT)

    def test_settings_stay_inside_the_window(self):
        self.assertNotIn("Sheet(isPresented: $showSettings", CHAT)
        self.assertIn("showSettings = false; applySettingsIfChanged()", CHAT)


if __name__ == "__main__":
    unittest.main()
