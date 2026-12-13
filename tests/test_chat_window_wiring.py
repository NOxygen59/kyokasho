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
                                r"\.(sheet|fullScreenCover)\([^{]*\{[^{}]*\{? *QwenChatView", path.name)
        self.assertIn(".modifier(ChatWindowLayer())", LIBRARY)
        self.assertNotIn("\\.dismiss", CHAT)

    def test_window_closes_when_a_book_opens_or_the_chat_is_not_allowed(self):
        self.assertIn("guard ownerUnlocked, model.openDocumentId == nil else { return nil }", LAYER)
        self.assertIn("$0.id == window.documentId && $0.capabilities.chat", LAYER)
        self.assertIn(".onChange(of: document?.id) { if $0 == nil { window.documentId = nil } }", LAYER)

    def test_cited_page_waits_for_the_ai_to_stop(self):
        opening = LAYER[LAYER.index("private func open("):]
        steps = ["window.documentId = nil", "await QwenChatView.stopped()", "guard model.openRequestSerial == serial",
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
        steps = ["let previous = producing?.task", "await previous?.value", "session.streamResponse(to:", "producing = (task, stopped)"]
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

    def test_draft_survives_a_rebuilt_view(self):
        self.assertIn("library.drafts[key] = $0.isEmpty ? nil : $0", CHAT)
        self.assertIn('draft = ""\n        library.drafts[key] = nil', CHAT)
        self.assertIn('if draft.isEmpty { draft = library.drafts[key] ?? "" }', CHAT)

    def test_ai_loads_only_when_needed(self):
        opening = re.search(r"        \.task \{\n.*?\n        \}\n", CHAT, re.S).group(0)
        self.assertNotIn("startSelectedModel", opening)
        self.assertNotIn("prepareModel", opening)
        self.assertIn(".onChange(of: fieldFocused) { if $0 { prepareModel() } }", CHAT)
        self.assertIn("guard ready else { waitingQuestion = draft; prepareModel(); return }", CHAT)
        self.assertIn("guard ready || loading || fieldFocused else { return }", CHAT)

    def test_settings_stay_inside_the_window(self):
        self.assertNotIn(".sheet(isPresented: $showSettings", CHAT)
        self.assertIn("showSettings = false; applySettingsIfChanged()", CHAT)


if __name__ == "__main__":
    unittest.main()
