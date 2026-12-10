# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-NOTIF-001 E3/E4 : câblage des notifications de notes (le calcul pur est testé en Swift, NoteReminder)."""

import pathlib
import unittest

APP = pathlib.Path(__file__).resolve().parents[1] / "App"


class NoteNotificationsWiringTests(unittest.TestCase):
    def read(self, path):
        return (APP / path).read_text(encoding="utf-8")

    def test_reminders_are_rescheduled_with_the_badge_and_on_return(self):
        model = self.read("AppModel.swift")
        self.assertIn("NoteNotifications.reschedule(database: database,", model)
        app = self.read("KyokashoApp.swift")
        self.assertIn("if phase == .active { model.refreshNotesToReview() }", app)

    def test_only_note_requests_are_replaced_and_iOS_limit_is_kept(self):
        service = self.read("Notes/NoteNotifications.swift")
        # E4 L8 : le corps de la réconciliation vit dans `NoteReminderReconciler` (ReaderCore), mêmes gardes et même ordre.
        reconciler = (APP.parent / "Packages/KyokashoKit/Sources/ReaderCore/NoteReminderReconciler.swift").read_text(encoding="utf-8")
        plan = (APP.parent / "Packages/KyokashoKit/Sources/ReaderCore/NoteReminderPlan.swift").read_text(encoding="utf-8")
        self.assertIn('public static let prefix = "note-"', plan)
        self.assertIn("public static let limit = 60", plan)
        self.assertIn("for item in notes where !item.organization.archived {", plan)
        self.assertIn("static let prefix = NoteReminderPlan.prefix", service)
        self.assertIn(".filter { $0.identifier.hasPrefix(prefix) }", service)
        # #96 (PLAN-16-001 E4) : diff ciblé, page imprimée, autorisation relue après la demande.
        self.assertIn("center.remove(plan.removals)", reconciler)
        self.assertIn("func remove(_ identifiers: [String]) { center.removePendingNotificationRequests(withIdentifiers: identifiers) }", service)
        self.assertNotIn("removePendingNotificationRequests(withIdentifiers: old)", service)
        self.assertIn("pageLabel: { id, index in documents[id]?.pageLabel(index) }", service)
        self.assertIn("if !plan.updates.isEmpty, status == .notDetermined {", reconciler)
        self.assertIn("status = await center.authorization()", reconciler)
        self.assertIn("let status = await center.notificationSettings().authorizationStatus", service)
        self.assertIn("return [UNAuthorizationStatus.authorized, .provisional, .ephemeral].contains(status) ? .allowed : .blocked", service)
        self.assertIn("guard status == .allowed else {", reconciler)
        # Revue R2 #96 : une réconciliation à la fois ; bibliothèque lue mais vide = tout retirer.
        self.assertIn("ReconcileQueue.enqueue {", service)
        self.assertIn("await previous?.value", service)
        self.assertIn("guard libraryLoaded else { return }", service)
        self.assertNotIn("guard !documents.isEmpty else { return }", service)

    def test_tapping_a_notification_opens_the_note_even_from_a_cold_start(self):
        app = self.read("KyokashoApp.swift")
        self.assertIn("UNUserNotificationCenter.current().delegate = NoteNotificationDelegate.shared", app)
        self.assertIn(".onAppear { NoteNotificationDelegate.shared.model = model }", app)
        service = self.read("Notes/NoteNotifications.swift")
        self.assertIn("pending = (documentId, noteId)", service)
        self.assertIn("func open(_ note: PageComment) { openNote(documentId: note.documentId, noteId: note.id) }",
                      self.read("AppModel.swift"))


if __name__ == "__main__":
    unittest.main()
