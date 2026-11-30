// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Bilan d'un import de plusieurs fichiers pour son parcours E4 (PLAN-DIAG-001 E4, `E4-CONTRAT-v2.md` § 3, lot L1).
/// Décide l'issue du parcours **à partir des issues des fichiers**, jamais des tableaux affichés à l'utilisateur.
///
/// Règle : `succes` s'il y a au moins un document importé ou réutilisé ; sinon `refus` (cause `doublon`) si tous les
/// fichiers ont été refusés ; sinon `annule` si une annulation et aucune erreur ; sinon `erreur` avec la cause du premier
/// fichier en erreur (pour lire le parcours seul). Compteurs : `fichiers`, `erreurs`, `refus`.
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
        [DiagnosticCount("fichiers", files), DiagnosticCount("erreurs", errors), DiagnosticCount("refus", refused)]
    }

    /// Ferme le parcours parent selon `outcome`.
    public func close(_ journey: DiagnosticJourney) {
        switch outcome {
        case .success: journey.succeed("import", counts: counts)
        case .refusal: journey.refuse("import", cause: .doublon, counts: counts)
        case .cancelled: journey.cancel("import", counts: counts)
        case .failure(let cause): journey.fail("import", cause: cause, counts: counts)
        }
    }
}
