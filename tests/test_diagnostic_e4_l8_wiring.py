# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lot L8 (`E4-L8-CONTRAT.md` r4 § 6) : câblage des parcours de notes et de rappels, sur les
instructions **effectives** (commentaires retirés). Le comportement est éprouvé en Swift (`NoteJourneyTests`) ; ce
contrôle garde ce que le harnais n'exécute pas : le branchement d'`AppModel.persist` et du relais sur `SerialWrite`, les
appelants et le branchement iOS."""

from pathlib import Path
import unittest

from test_diagnostic_appmodel_frozen import strip_swift_comments

ROOT = Path(__file__).resolve().parents[1]


def code(path):
    return strip_swift_comments((ROOT / path).read_text(encoding="utf-8"))


class DiagnosticE4L8WiringTests(unittest.TestCase):
    def test_persist_concludes_after_the_single_write_and_keeps_its_error(self):
        model = code("App/AppModel.swift")
        start = model.index("    func persist(")
        body = model[start:model.index("\n    }\n", start)]
        lines = [l.strip() for l in body.splitlines() if l.strip()]
        # Le corps exécuté (file, ordre `work` → `onError` → conclusion) est `SerialWrite.run`, éprouvé tel quel par
        # `NoteJourneyTests` sur une vraie base jetable ; ici, seul son branchement : la file `ioQueue`, la base, la
        # conclusion transmise sans transformation et `lastError` posé sur le `MainActor`.
        self.assertEqual(lines, [
            "func persist(conclusion: NoteJourney.Conclusion? = nil, _ work: @escaping @Sendable (AppDatabase) throws -> Void) {",
            "SerialWrite.run(on: ioQueue, database: database, conclusion: conclusion, work: work) { error in",
            "Task { @MainActor in self.lastError = error.localizedDescription }",
            "}",
        ])
        self.assertEqual(model.count("SerialWrite.run("), 1)
        refresh = model[model.index("    func refreshNotesAfterPendingWrites() {"):]
        refresh = refresh[:refresh.index("\n    }\n")]
        self.assertEqual([l.strip() for l in refresh.splitlines() if l.strip()], [
            "func refreshNotesAfterPendingWrites() {",
            "SerialWrite.relay(on: ioQueue) { Task { @MainActor in self.refreshNotesToReview() } }",
        ])
        self.assertEqual(model.count("SerialWrite.relay("), 1)
        self.assertEqual(model.count("NoteJourney"), 1, "AppModel ne fait que transmettre la conclusion")

    def test_note_writes_open_their_root_right_before_queueing(self):
        reader = code("App/Reader/ReaderController+Annotations.swift")
        self.assertEqual(reader.count("NoteJourney.begin("), 3)
        self.assertIn("model.persist(conclusion: NoteJourney.begin(.creation)) { try $0.save(note) }", reader)
        self.assertIn("model.persist(conclusion: NoteJourney.begin(creation ? .creation : .enregistrement)) "
                      "{ [note] in try $0.save(note) }", reader)
        self.assertIn("model.persist(conclusion: NoteJourney.begin(.suppression)) { try $0.deleteComment(id: note.id) }",
                      reader)
        self.assertIn("func saveNote(_ note: PageComment, creation: Bool = false) {", reader)
        # Suppression : les deux déclenchements des rappels restent dans leur ordre (`openNote = nil` puis l'appel explicite).
        delete = reader[reader.index("func deleteNote("):]
        delete = delete[:delete.index("\n    }\n")]
        self.assertLess(delete.index("openNote = nil"), delete.index("model.persist("))
        self.assertLess(delete.index("model.persist("), delete.index("model.refreshNotesAfterPendingWrites()"))

    def test_only_the_two_new_note_calls_are_marked_as_creations(self):
        study = code("App/Study/StudyPanel.swift")
        self.assertEqual(study.count("creation: true"), 2)
        self.assertIn('body: String(localized: "Chat IA :\\n") + text),\n'
                      "                                                             creation: true)", study)
        self.assertIn("reader.saveNote(PageComment(documentId: reader.document.id, pageIndex: page, body: body), "
                      "creation: true)", study)
        for path in ROOT.joinpath("App").rglob("*.swift"):
            rel = str(path.relative_to(ROOT))
            if rel not in ("App/Study/StudyPanel.swift",):
                self.assertNotIn("creation: true", code(rel), rel)
            if rel not in ("App/Reader/ReaderController+Annotations.swift",):
                self.assertNotIn("NoteJourney.begin(", code(rel), rel)

    def test_reminders_run_through_the_reconciler_without_legacy_lines(self):
        service = code("App/Notes/NoteNotifications.swift")
        self.assertEqual(service.count("NoteReminderReconciler.run("), 1)
        self.assertIn("center: SystemReminderCenter(),", service)
        for legacy in ("rappels des notes :", "notifications non autorisées", "rappel non programmé", "try?"):
            self.assertNotIn(legacy, service)
        self.assertNotIn("Diagnostics.", service[service.index("static func reschedule("):
                                                  service.index("fileprivate static func pending(")])


if __name__ == "__main__":
    unittest.main()
