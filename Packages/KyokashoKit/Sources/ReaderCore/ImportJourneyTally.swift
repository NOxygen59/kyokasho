// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Bilan d'un import de plusieurs fichiers pour son parcours E4 (PLAN-DIAG-001 E4, `E4-CONTRAT-v5.md` § 2, lot L1).
/// Décide l'issue du parcours **à partir des issues des fichiers**, jamais des tableaux affichés à l'utilisateur.
///
/// Priorité : un document importé ou réutilisé → `succes` ; sinon une panne → `erreur` (cause du **premier** fichier en
/// panne : un résumé sur l'`op` du parent, le détail reste sur l'enfant) ; sinon une annulation → `annule` ; sinon tous
/// refusés → `refus` (cause `doublon`). Compteurs du bilan, complets même si des enfants sont tus : `fichiers`, `utiles`,
/// `erreurs`, `annules`, `refus`. La cause promise est celle de l'erreur **levée par l'importeur** (type englobant, ex.
/// `ImportError.unreadable`), pas une cause d'E/S plus profonde.
public struct ImportJourneyTally: Sendable, Equatable {
    public enum File: Sendable, Equatable {
        case imported, reused, duplicate, cancelled
        case failed(DiagnosticCause)
    }

    public enum Outcome: Sendable, Equatable {
        case success, refusal, cancelled
        case failure(DiagnosticCause)
    }

    public private(set) var files = 0
    public private(set) var useful = 0
    public private(set) var refused = 0
    public private(set) var cancelledCount = 0
    public private(set) var errors = 0
    public private(set) var firstCause: DiagnosticCause?

    public init() {}

    public mutating func add(_ file: File) {
        files += 1
        switch file {
        case .imported, .reused: useful += 1
        case .duplicate: refused += 1
        case .cancelled: cancelledCount += 1
        case .failed(let cause):
            errors += 1
            if firstCause == nil { firstCause = cause }
        }
    }

    public var outcome: Outcome {
        if useful > 0 { return .success }
        if errors == 0, cancelledCount == 0, refused > 0 { return .refusal }
        if errors == 0, cancelledCount > 0 { return .cancelled }
        return .failure(firstCause ?? .inconnue)
    }

    public var counts: [DiagnosticCount] {
        [DiagnosticCount("fichiers", files), DiagnosticCount("utiles", useful), DiagnosticCount("erreurs", errors),
         DiagnosticCount("annules", cancelledCount), DiagnosticCount("refus", refused)]
    }

    /// Classe une erreur levée pour un fichier : **la même décision** sert à l'enfant et au bilan du parent.
    public static func file(for error: Error) -> File {
        let cause = DiagnosticCause.from(error)   // une seule réduction pour l'enfant et le bilan
        return cause.isCancellation ? .cancelled : .failed(cause)
    }

    /// Ferme l'enfant d'un fichier selon sa classe et l'ajoute au bilan (une seule décision pour les deux).
    public mutating func record(_ file: File, child: DiagnosticJourney, counts: [DiagnosticCount] = []) {
        add(file)
        switch file {
        case .imported, .reused: child.succeed("import_fichier", counts: counts)
        case .duplicate: child.refuse("import_fichier", cause: .doublon, counts: counts)
        case .cancelled: child.cancel("import_fichier", counts: counts)
        case .failed(let cause): child.fail("import_fichier", cause: cause, counts: counts)
        }
    }

    /// Ferme le parcours parent selon `outcome`. Précondition : au moins un fichier enregistré (un lot admis par
    /// `ImportBatch.admit` n'est jamais vide et `run` enregistre chaque fichier ; relecture finale GLM de `05c7c86`, n° 3).
    public func close(_ journey: DiagnosticJourney) {
        precondition(files > 0, "bilan d'import vide : aucun fichier enregistré")
        switch outcome {
        case .success: journey.succeed("import", counts: counts)
        case .refusal: journey.refuse("import", cause: .doublon, counts: counts)
        case .cancelled: journey.cancel("import", counts: counts)
        case .failure(let cause): journey.fail("import", cause: cause, counts: counts)
        }
    }
}
