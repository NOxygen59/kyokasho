// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Issue du parcours d'export à la fin de sa tâche (PLAN-DIAG-001 E4, `E4-CONTRAT-v5.md` § 3, lot L2), décidée sans
/// toucher aux effets fichiers ni aux messages de l'écran.
///
/// Priorité : export **remplacé** par un nouveau (« Préparer » touché à nouveau) → `annule` `export_remplace` ; sinon
/// panne réelle (hors annulation) → `erreur` (étape `export_egalisation` si l'égalisation a échoué) — une panne est un
/// fait, même si la fenêtre a été fermée ; sinon annulation levée → `annule` ; sinon fenêtre **fermée** avant
/// l'adoption → `annule` `export_ferme` ; sinon `succes` (préparation adoptée). C'est la décision **du journal**, réservée
/// au retour sur le fil principal : elle n'affirme rien sur `result` ni sur l'affichage de « Fichier prêt » (un fichier
/// écrit après la fermeture n'est ni effacé ni retiré de l'écran par le diagnostic). Le partage qui suit n'en fait pas partie.
public enum ExportJourneyConclusion: Equatable, Sendable {
    case succeeded
    case replaced
    case closed
    case cancelled
    case preparationFailed(DiagnosticCause)
    case failed(DiagnosticCause)

    public static func decide(replaced: Bool, closed: Bool, error: Error?, preparationFailed: Bool) -> ExportJourneyConclusion {
        if replaced { return .replaced }
        if let error {
            let cause = DiagnosticCause.from(error)   // une seule réduction pour décider et conclure
            if cause.isCancellation { return closed ? .closed : .cancelled }
            return preparationFailed ? .preparationFailed(cause) : .failed(cause)
        }
        return closed ? .closed : .succeeded
    }

    /// Ferme le parcours (une seule issue).
    public func close(_ journey: DiagnosticJourney) {
        switch self {
        case .succeeded: journey.succeed("export")
        case .replaced: journey.cancel("export_remplace")
        case .closed: journey.cancel("export_ferme")
        case .cancelled: journey.cancel("export")
        case .preparationFailed(let cause): journey.fail("export_egalisation", cause: cause)
        case .failed(let cause): journey.fail("export", cause: cause)
        }
    }
}
