// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Parcours des écritures de notes (PLAN-DIAG-001 E4, lot L8, `E4-L8-CONTRAT.md` r4 § 3).
///
/// Une racine par écriture mise en file (zone `notes`, sans `doc`) : `note_creation`, `note_enregistrement` ou
/// `note_suppression`, ouverte sur le fil principal **juste avant** la mise en file et conclue sur la file d'écriture
/// d'`AppModel.persist`, après l'unique `try work(database)` : retour → `succes` ; exception → `erreur` avec la cause
/// réduite par le socle (une annulation attestée donne `annule` sans cause). `succes` atteste seulement le retour sans
/// exception de la base : ni un nombre de lignes, ni l'état ultérieur, ni un rappel.
///
/// Budget (choix A de Codex) : seuls les `saveBudget` premiers **enregistrements** d'une note existante du processus
/// ouvrent une racine, comptés avant la mise en file, quels que soient le mode, la remise ou le résultat. Au-delà : aucun
/// objet, aucun `debut` ; sur **panne réelle** seulement, un repli E3 `note_enregistrement_echec` (filtré par le filtre E3
/// partagé, donc pas toujours écrit) est remis **de façon asynchrone hors de la file d'écriture** : un récepteur lent ne
/// retarde jamais l'écriture suivante. Créations et suppressions ne sont pas comptées. Ni le mode ni le budget ne
/// décident de l'exécution de l'écriture.
public enum NoteJourney {
    /// Type d'écriture, fixé par l'appelant (jamais déduit de la présence de la note en mémoire).
    public enum Kind: Sendable {
        case creation, enregistrement, suppression
    }

    /// Enregistrements suivis par processus (contrat § 3).
    public static let saveBudget = 40

    /// Conclusion à passer à `AppModel.persist(conclusion:)` : reçoit `nil` après un retour sans exception, l'erreur sinon.
    /// Elle ne capture que le parcours (ou la décision de repli) et l'étape littérale, jamais une vue ni un état mutable.
    public typealias Conclusion = @Sendable (Error?) -> Void

    public typealias Make = @Sendable (StaticString) -> DiagnosticJourney
    public typealias Report = @Sendable (DiagnosticEvent) -> Void
    /// Remise asynchrone du repli, hors de la file d'écriture (le récepteur ne s'exécute jamais sur elle).
    public typealias Deliver = @Sendable (@escaping @Sendable () -> Void) -> Void

    public static let center: Make = { DiagnosticJourney(.notes, $0) }
    public static let centerReport: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }
    public static let background: Deliver = { DispatchQueue.global(qos: .utility).async(execute: $0) }

    /// Compteur du processus des enregistrements suivis (jamais remis à zéro par l'app).
    public final class Budget: @unchecked Sendable {
        public static let shared = Budget()
        private let lock = NSLock()
        private var used = 0
        public init() {}
        /// Vrai si cet appel est parmi les `limit` premiers ; compte tous les appels.
        func take(limit: Int) -> Bool { lock.withLock { used += 1; return used <= limit } }
    }

    /// Ouvre la racine (ou décide le repli hors budget) et rend la conclusion. À appeler sur le fil principal, juste avant
    /// `persist`.
    public static func begin(_ kind: Kind, make: @escaping Make = center, budget: Budget = .shared,
                             filter: DiagnosticOnceFilter = .shared, report: @escaping Report = centerReport,
                             deliver: @escaping Deliver = background) -> Conclusion {
        switch kind {
        case .creation: return conclude(make("note_creation"), "note_creation")
        case .suppression: return conclude(make("note_suppression"), "note_suppression")
        case .enregistrement:
            if budget.take(limit: saveBudget) { return conclude(make("note_enregistrement"), "note_enregistrement") }
            return { error in
                guard let error, !DiagnosticJourney.isCancellation(error) else { return }   // annulation : jamais un repli
                let event = DiagnosticEvent.fallback("note_enregistrement_echec", zone: .notes, error: error, ref: nil)
                guard filter.admit("note_enregistrement_echec", event.cause) else { return }
                deliver { report(event) }
            }
        }
    }

    private static func conclude(_ journey: DiagnosticJourney, _ step: StaticString) -> Conclusion {
        { error in
            if let error { journey.fail(step, error) } else { journey.succeed(step) }
        }
    }
}

/// Écriture en file série d'`AppModel.persist`, partagée avec le harnais (E4 L8, revue R2 Codex du code, constat 3) :
/// l'app l'appelle avec sa file `ioQueue`, sa base et un `onError` qui pose `lastError` sur le `MainActor` ; les tests
/// l'appellent avec une vraie base jetable. Une seule exécution de `work` ; `conclusion` (facultative) vient **après**,
/// avec `nil` ou l'erreur ; `onError` est appelé avant elle, comme avant L8. La primitive appelle `conclusion`
/// de façon synchrone sur la file série : l'absence d'attente du récepteur tient aux conclusions L8 (`NoteJourney`), qui
/// réservent sous verrou et remettent de façon asynchrone.
public enum SerialWrite {
    public static func run(on queue: DispatchQueue, database: AppDatabase, conclusion: NoteJourney.Conclusion?,
                           work: @escaping @Sendable (AppDatabase) throws -> Void,
                           onError: @escaping @Sendable (Error) -> Void) {
        queue.async {
            do { try work(database); conclusion?(nil) } catch {
                onError(error)
                conclusion?(error)
            }
        }
    }

    /// Relais **après** les écritures déjà en file (`AppModel.refreshNotesAfterPendingWrites` : pastille et rappels).
    public static func relay(on queue: DispatchQueue, _ body: @escaping @Sendable () -> Void) {
        queue.async(execute: body)
    }
}
