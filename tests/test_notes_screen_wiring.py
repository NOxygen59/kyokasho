# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-T4-001 E2 et PLAN-16-001 E3 : l'écran « Notes » est atteignable depuis l'accueil, avec sa pastille,
et ouvrir une note mène à sa page et à l'onglet Notes. Contrôle de la source (SwiftUI hors de `swift test`) ;
le comportement réel se vérifie sur l'iPad."""

import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


class NotesScreenWiringTests(unittest.TestCase):
    def test_home_opens_the_notes_screen_with_its_badge(self):
        library = (APP / "Library/LibraryView.swift").read_text(encoding="utf-8")
        # PLAN-NOTIF-001 E1 : la pastille de Notes devient un « ! » noir ou rouge (le nombre reste dans l'écran Notes).
        self.assertIn("notesMark: AnyView(dueMark(model.noteDueBadge))", library)
        # PLAN-FENETRES-APP-001 E4 : fenêtre de l'app ; ouvrir un livre la ferme.
        layer = (APP / "Library/ChatWindow.swift").read_text(encoding="utf-8")
        self.assertIn("NotesView(onOpen: open)", layer)
        # Chat ouvert à côté : arrêté et enregistré avant l'ouverture du livre.
        opening = layer[layer.index("private func open(_ note: PageComment)"):]
        steps = ["QwenChatView.leave()", "window.close()", "await QwenChatView.stopped()",
                 "guard model.openRequestSerial == serial, noteToOpen == note.id, window.notes", "model.open(note)"]
        self.assertEqual(sorted(steps, key=opening.index), steps)
        self.assertIn("window.notes && model.openDocumentId == nil", layer)
        self.assertIn(".onChange(of: notesOpen) { if !$0 { window.notes = false; noteToOpen = nil } }", layer)

    def test_notes_window_has_its_buttons_in_the_content(self):
        # Une barre de navigation d'iOS perd ses boutons dans la fenêtre de l'app (vu au simulateur en E3).
        for name in ("NotesView", "NoteSettingsView", "NoteNotifications", "NoteGroupsView"):
            source = (APP / f"Notes/{name}.swift").read_text(encoding="utf-8")
            # Le texte d'une note s'ouvre au-dessus de tout, hors de cette fenêtre : sa barre garde ses boutons (vu le 01/01/2027).
            source = source.replace(".appSheet(item: $editing, size: .compact)", "", 1)
            for lost in (".toolbar", ".searchable", "NavigationStack", ".appSheet(", ".systemSheet("):
                self.assertNotIn(lost, source, name)
        notes = (APP / "Notes/NotesView.swift").read_text(encoding="utf-8")
        self.assertIn(".task(id: model.documents.map(\\.id)) { await reload() }", notes)
        self.assertIn("guard serial == reloadSerial else { return }", notes)
        # Livre mis à la corbeille derrière la fenêtre : revérifié avant toute écriture.
        apply = notes[notes.index("private func apply("):]
        self.assertLess(apply.index("isSubset(of: Set(activeNotes.map"), apply.index("database.apply(change, to: ids)"))

    def test_folders_and_tags_can_be_renamed_and_deleted(self):
        notes = (APP / "Notes/NotesView.swift").read_text(encoding="utf-8")
        groups = (APP / "Notes/NoteGroupsView.swift").read_text(encoding="utf-8")
        self.assertIn("Button { pane = .groups }", notes)
        for call in ("renameNoteFolder(", "renameNoteTag(", "deleteNoteFolder(", "deleteNoteTag("):
            self.assertIn(call, groups)
        # Jamais de suppression sans confirmation.
        self.assertIn("{ deleting = item }", groups)
        self.assertEqual(groups.count("delete(item)"), 1)
        # Le filtre d'un classeur ou d'une étiquette supprimé est retiré : il cacherait toutes les notes.
        self.assertIn("{ filter.folderId = nil }\n            if let id = filter.tagId", notes)

    def test_reader_note_uses_the_shared_window_and_keeps_its_saving(self):
        note = (APP / "Reader/NoteWindow.swift").read_text(encoding="utf-8")
        self.assertIn('AppWindow(key: "note"', note)
        self.assertIn("guard var updated = reader.notes.first(where: { $0.id == note.id }) else { return }", note)
        self.assertIn("leavesFull: reader.placingAnchorFor != nil", note)

    def test_notes_entry_is_outside_the_manga_only_block(self):
        # Revue DeepSeek F1 : les PDF de Manga ont aussi des notes.
        tabs = (APP / "Library/HomeControls.swift").read_text(encoding="utf-8").split("private struct HomeTabs", 1)[1]
        study = tabs.index("if study {")
        self.assertGreater(tabs.index('tab("note.text"'), tabs.index("            }\n", study),
                           "l'entrée Notes suit la fermeture du bloc réservé à l'étude")

    def test_badge_excludes_trashed_documents(self):
        model = (APP / "AppModel.swift").read_text(encoding="utf-8")
        self.assertIn("notesToReviewCount(today: now, excludingDocuments: excluded)", model)
        self.assertIn("noteDueBadge(today: now, excludingDocuments: excluded)", model)

    def test_opening_a_note_jumps_to_its_page_once(self):
        reader = (APP / "Reader/ReaderController.swift").read_text(encoding="utf-8")
        load = reader[reader.index("    func load() {"):reader.index("    /// Résultat de la construction")]
        self.assertIn("acceptNoteJump()", load)
        self.assertIn("rebuild(keepingSource: document.lastPageIndex)", load)
        install = reader[reader.index("    func install("):reader.index("    func markOpened()")]
        self.assertIn("let pendingNote = pending.flatMap { noteForJump($0) }", install)
        self.assertIn("let target = pdf == nil ? (pendingNote?.pageIndex ?? source) : currentSourcePage", install)
        self.assertIn("self?.completeNoteJump(pending)", install)
        self.assertLess(install.index("pdfView.document = pdf"), install.index("self?.completeNoteJump(pending)"))
        observe = reader[reader.index("    func observe() {"):reader.index("        let center = NotificationCenter.default", reader.index("    func observe() {"))]
        self.assertIn(".receive(on: DispatchQueue.main)", observe)
        self.assertIn("self.model.noteJump == jump", observe)
        self.assertIn("self.acceptNoteJump()", observe)

    def test_only_the_controller_consumes_the_current_jump(self):
        reader_dir = APP / "Reader"
        reader = (reader_dir / "ReaderController.swift").read_text(encoding="utf-8")
        accept = reader[reader.index("    private func acceptNoteJump()"):reader.index("    private func completeNoteJump(")]
        self.assertIn("!closed, model.openDocumentId == document.id", accept)
        self.assertIn("jump.documentId == document.id", accept)
        self.assertLess(accept.index("model.noteJump = nil"), accept.index("guard notes.contains"),
                        "la demande est consommée même si la note a disparu")
        self.assertIn("pendingAnchorNote = pending", accept)
        self.assertIn("completeNoteJump(pending)", accept)
        files_with_jump = [path.name for path in reader_dir.glob("*.swift")
                           if re.search(r"\bnoteJump\b", path.read_text(encoding="utf-8"))]
        self.assertEqual(files_with_jump, ["ReaderController.swift"])
        self.assertEqual(reader.count("model.$noteJump"), 1)
        self.assertEqual(reader.count("model.noteJump = nil"), 1)

    def test_only_a_completed_note_jump_opens_the_notes_tab(self):
        reader = (APP / "Reader/ReaderController.swift").read_text(encoding="utf-8")
        validate = reader[reader.index("    private func noteForJump("):reader.index("    private func completeNoteJump(")]
        self.assertIn("!closed, model.openDocumentId == document.id", validate)
        self.assertIn("pending.opening == model.openRequestSerial", validate)
        self.assertIn("return notes.first { $0.id == pending.noteId }", validate)
        complete = reader[reader.index("    private func completeNoteJump("):reader.index("    /// Résultat de la construction")]
        self.assertIn("guard let note = noteForJump(pending) else { return }", complete)
        self.assertIn("        goToAnchor(note)\n        completedNoteJump = pending.opening", complete)
        self.assertEqual(reader.count("completedNoteJump ="), 1)

        screen = (APP / "Reader/ReaderScreen.swift").read_text(encoding="utf-8")
        self.assertIn(".onChange(of: reader.completedNoteJump) { opening in\n"
                      "            guard opening == model.openRequestSerial, model.openDocumentId == reader.document.id else { return }\n"
                      "            showStudy(.notes)\n        }", screen)
        show = screen[screen.index("    private func showStudy("):screen.index("    // MARK: Colonne de droite animée")]
        self.assertIn("guard capabilities.study else { return }\n        studyTab = tab\n        side = .study", show)
        self.assertIn("if studyMode == .minimized { studyMode = studyRestore == .minimized ? .docked : studyRestore }", show)
        self.assertNotIn("side = nil", show)


if __name__ == "__main__":
    unittest.main()
