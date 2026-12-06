// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// État d'autorisation des notifications, réduit à ce que la réconciliation décide.
public enum NoteReminderAuthorization: Sendable, Equatable {
    /// Jamais demandée : la demande est faite seulement s'il y a des rappels à programmer.
    case notDetermined
    /// `authorized`, `provisional` ou `ephemeral` : les rappels peuvent être programmés.
    case allowed
    /// Tout autre statut : rien n'est programmé (un statut, pas forcément un choix de la personne).
    case blocked
}

/// Centre de notifications vu par la réconciliation : en production une enveloppe fine de `UNUserNotificationCenter`
/// (`App/Notes/NoteNotifications.swift`), en test un double qui enregistre l'ordre des appels.
public protocol NoteReminderCenter: Sendable {
    /// Rappels de notes déjà programmés (préfixe `NoteReminderPlan.prefix`), sous forme comparable par le plan.
    func pendingReminders() async -> [NoteReminderPlan.PendingReminder]
    func authorization() async -> NoteReminderAuthorization
    func requestAuthorization() async throws
    /// Retrait des demandes (aucune confirmation d'iOS).
    func remove(_ identifiers: [String])
    /// Ajoute ou remplace (même identifiant) une demande.
    func add(_ reminder: NoteReminderPlan.Reminder) async throws
}

/// Réconciliation des rappels de notes (PLAN-NOTIF-001, #96) **et** son parcours de diagnostic (PLAN-DIAG-001 E4, lot
/// L8, `E4-L8-CONTRAT.md` r4 § 4). Le corps est celui qui vivait dans `NoteNotifications.reschedule`, déplacé ici pour
/// être éprouvé avec un double du centre : mêmes gardes, même ordre d'appels, mêmes effets iOS. Seules différences :
/// l'exception de la demande d'autorisation est captée (au lieu de `try?`) pour le diagnostic, puis le statut est relu
/// comme avant ; et les trois lignes héritées (lecture de la base, « notifications non autorisées », « rappel non
/// programmé ») sont remplacées par l'issue unique de la racine.
///
/// Admission (silence choisi par le journal, aucun `return` ni appel iOS ajouté ou sauté) : rien si la génération est
/// déjà périmée à la première garde, ni si le plan n'a ni ajout/remplacement ni retrait. Sinon `rappels_programmation`
/// (zone `notes`) s'ouvre après le calcul du plan, avant l'attente des réglages iOS. Exception : une lecture de la base
/// qui lève crée et ferme `rappels_lecture_base` (erreur avec cause ; `annule` sans cause si annulation attestée).
///
/// Décision, une seule issue : (1) panne réelle (non annulation) de la demande d'autorisation ou d'un ajout → `erreur
/// rappels_autorisation` ou `rappels_ajouts` avec la **première** cause dans l'ordre d'exécution ; (2) sinon garde de
/// génération qui a arrêté le lot après admission, ou annulation attestée → `annule` sans cause ; (3) sinon statut
/// bloquant avec des ajouts requis → `refus` sans cause ; (4) sinon `succes` (retrait seul : `succes` quel que soit le
/// statut). Compteurs non nuls seulement : `programmes` (retours réussis de `add`), `retires` (identifiants remis au
/// retrait, pas une confirmation d'iOS), `echecs` (`add` levés), `non_tentes` (mises à jour non soumises),
/// `remplace=1` (garde de génération déclenchée, même avec une panne prioritaire). Le journal ne prouve pas la livraison.
public enum NoteReminderReconciler {
    public typealias Make = @Sendable (StaticString) -> DiagnosticJourney
    public static let center: Make = { DiagnosticJourney(.notes, $0) }

    /// - Parameters:
    ///   - isCurrent: garde de génération (une réconciliation plus récente a été demandée → faux).
    ///   - readNotes: lecture des notes organisées (base), sur le fil de la réconciliation.
    ///   - makePlan: calcul pur du plan à partir des notes et des rappels déjà programmés.
    public static func run(isCurrent: @Sendable () -> Bool,
                           readNotes: @Sendable () throws -> [OrganizedNote],
                           center: some NoteReminderCenter,
                           makePlan: @Sendable ([OrganizedNote], [NoteReminderPlan.PendingReminder]) -> NoteReminderPlan,
                           make: Make = Self.center) async {
        guard isCurrent() else { return }
        let notes: [OrganizedNote]
        do { notes = try readNotes() } catch {
            make("rappels_lecture_base").fail("rappels_lecture_base", error)
            return
        }
        let plan = makePlan(notes, await center.pendingReminders())
        let tally = plan.updates.isEmpty && plan.removals.isEmpty ? nil : Tally(make("rappels_programmation"))
        var status = await center.authorization()
        if !plan.updates.isEmpty, status == .notDetermined {
            do { try await center.requestAuthorization() } catch { tally?.failed("rappels_autorisation", error) }
            // Relue : la réponse de l'utilisateur décide, pas l'état d'avant la question.
            status = await center.authorization()
        }
        // Deux reprogrammations de suite : seule la dernière écrit (pas de rappels en double ni retirés à tort).
        guard isCurrent() else { tally?.stoppedByNewer(notTried: plan.updates.count); return }
        center.remove(plan.removals)
        tally?.removed = plan.removals.count
        guard status == .allowed else {
            // Refus : rien n'est programmé ; Réglages › Rappels l'explique (« Notifications refusées »).
            tally?.finish(blocked: !plan.updates.isEmpty, notTried: plan.updates.count)
            return
        }
        for (index, update) in plan.updates.enumerated() {
            guard isCurrent() else { tally?.stoppedByNewer(notTried: plan.updates.count - index); return }
            let reminder: NoteReminderPlan.Reminder
            switch update { case .add(let r), .replace(let r): reminder = r }
            do {
                try await center.add(reminder)
                tally?.added += 1
            } catch {
                tally?.addFailed(error)
            }
        }
        tally?.finish(blocked: false, notTried: 0)
    }

    /// Bilan d'une réconciliation admise ; une seule issue (voir la règle ci-dessus). Utilisé par une seule tâche
    /// séquentielle (les `await` peuvent changer de fil, jamais d'exécutant concurrent ; `Tally` ne s'échappe pas).
    final class Tally: @unchecked Sendable {
        let journey: DiagnosticJourney
        var added = 0, removed = 0, failures = 0, notTried = 0
        var replaced = false, cancelled = false
        var firstFailure: (step: StaticString, error: Error)?

        init(_ journey: DiagnosticJourney) { self.journey = journey }

        func failed(_ step: StaticString, _ error: Error) {
            if DiagnosticJourney.isCancellation(error) { cancelled = true; return }
            if firstFailure == nil { firstFailure = (step, error) }
        }

        func addFailed(_ error: Error) {
            failures += 1
            failed("rappels_ajouts", error)
        }

        func stoppedByNewer(notTried: Int) {
            replaced = true
            finish(blocked: false, notTried: notTried)
        }

        func finish(blocked: Bool, notTried: Int) {
            self.notTried = notTried
            var counts: [DiagnosticCount] = []
            if added > 0 { counts.append(DiagnosticCount("programmes", added)) }
            if removed > 0 { counts.append(DiagnosticCount("retires", removed)) }
            if failures > 0 { counts.append(DiagnosticCount("echecs", failures)) }
            if notTried > 0 { counts.append(DiagnosticCount("non_tentes", notTried)) }
            if replaced { counts.append(DiagnosticCount("remplace", 1)) }
            if let first = firstFailure {
                journey.fail(first.step, cause: DiagnosticCause.from(first.error), counts: counts)
            } else if replaced || cancelled {
                journey.cancel("rappels_programmation", counts: counts)
            } else if blocked {
                journey.refuse("rappels_programmation", counts: counts)
            } else {
                journey.succeed("rappels_programmation", counts: counts)
            }
        }
    }
}
