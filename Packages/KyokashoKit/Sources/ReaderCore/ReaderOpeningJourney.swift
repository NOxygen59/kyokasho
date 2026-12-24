// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Fait observé par l'égalisation des pages du lecteur (`ReaderController.equalizedDocument`), remis par le rappel
/// facultatif de l'assistant (E4 lot L9, `E4-L9-CONTRAT.md` r4 § 4). Fermé : ni PDFKit, ni URL, ni texte, ni identifiant.
public enum ReaderEqualizationFact: Sendable, Equatable {
    /// Marqueur vide relu (« rien à changer » d'une préparation antérieure, sans rien dire de son passé).
    case emptyMarker
    /// Paire non vide relue et acceptée.
    case cacheAccepted
    /// Paire non vide valide rejetée explicitement (PDF compagnon absent, illisible ou au mauvais nombre de pages).
    case cacheRejected
    /// Hauteur de référence connue mais aucun fichier préparé : cache vidé depuis la dernière ouverture.
    case cacheCleared
    /// Une page à facteur demandé dont la mise à l'échelle a échoué.
    case scalingFailed
    /// Aucune page effectivement redessinée (marqueur vide tenté), original repris.
    case noPageScaled
    /// Nouveau PDF préparé, rouvert et accepté.
    case preparedAccepted
    /// Préparation signalée en échec (`failed()`).
    case preparationFailed
}

/// Résumé `Sendable` des branches **réellement exécutées** de l'égalisation (E4 L9 § 4), accumulé par `build` sans
/// recalcul ni émission ; classé seulement à l'adoption, sur le `MainActor`.
public struct ReaderEqualizationSummary: Sendable, Equatable {
    public private(set) var rejected = false
    public private(set) var cleared = false
    public private(set) var scalingFailures = 0
    public private(set) var final: ReaderEqualizationFact?

    public init() {}

    public mutating func record(_ fact: ReaderEqualizationFact) {
        switch fact {
        case .cacheRejected: rejected = true
        case .cacheCleared: cleared = true
        case .scalingFailed: scalingFailures += 1
        default: final = fact
        }
    }

    /// Jalon de la table du contrat (§ 4) ; `nil` si aucune sortie de l'assistant n'a été relevée (câblage manquant).
    public var milestone: (step: StaticString, counts: [DiagnosticCount])? {
        let rejectedCount = rejected ? [DiagnosticCount("cache_rejete", 1)] : []
        let reloaded = cleared ? [DiagnosticCount("recharge", 1)] : []
        let partial = scalingFailures > 0 ? [DiagnosticCount("pages_non_egalisees", scalingFailures)] : []
        switch final {
        case .cacheAccepted?: return ("egalisation_cache", [])
        case .emptyMarker?: return ("egalisation_aucune", rejectedCount)
        case .noPageScaled?:
            // Facteur demandé mais toutes les mises à l'échelle ont échoué : repli, pas « aucune ».
            return (scalingFailures > 0 ? "egalisation_repli" : "egalisation_aucune", rejectedCount + reloaded)
        case .preparedAccepted?: return (rejected ? "egalisation_regeneree" : "egalisation_preparee", partial + reloaded)
        case .preparationFailed?: return ("egalisation_repli", rejectedCount + reloaded)
        case .cacheRejected?, .cacheCleared?, .scalingFailed?, nil: return nil
        }
    }
}

/// Parcours de l'**ouverture** d'un document dans le lecteur (PLAN-DIAG-001 E4, lot L9, `E4-L9-CONTRAT.md` r4 § 3 à § 5).
///
/// Une racine `lecteur_ouverture` (zone `lecteur`, sans `doc`) par `load` admissible. Le suivi tient l'ouverture pendante
/// et son propriétaire (identité d'ouverture + génération de construction) ; chaque construction capture un `Ticket`
/// **immuable** avant l'annulation de la précédente. Seul le ticket encore propriétaire d'une ouverture pendante conclut :
/// tout autre appel est muet **avant** l'API du parcours (aucune fin en trop). Le suivi ne retient ni lecteur, ni PDF, ni vue.
@MainActor
public final class ReaderOpeningJourney {
    /// Titre de propriété capturé par une construction rattachée à L9.
    public struct Ticket: Sendable, Equatable {
        let opening: UInt64
        let generation: Int
    }

    public typealias Make = @MainActor @Sendable () -> DiagnosticJourney
    public nonisolated static let center: Make = { DiagnosticJourney(.lecteur, "lecteur_ouverture") }

    private struct Pending {
        let journey: DiagnosticJourney
        let opening: UInt64
        var generation: Int?
    }

    private nonisolated let make: Make
    private var pending: Pending?
    private var openings: UInt64 = 0

    public nonisolated init(make: @escaping Make = ReaderOpeningJourney.center) {
        self.make = make
    }

    /// Vrai tant qu'une ouverture attend son issue (tests et câblage).
    public var isPending: Bool { pending != nil }

    /// `load` admissible (lecteur non fermé) : l'ouverture pendante éventuelle finit `annule remplace=1`, puis la
    /// nouvelle racine est créée.
    public func begin() {
        if let old = pending.take() { old.journey.cancel("lecteur_ouverture", counts: [DiagnosticCount("remplace", 1)]) }
        openings += 1
        pending = Pending(journey: make(), opening: openings, generation: nil)
    }

    /// Construction `generation` demandée : avec une ouverture pendante, elle en devient propriétaire (reprise du suivi,
    /// sans nouvelle racine) et reçoit son ticket ; sinon `nil` (hors L9).
    public func claim(generation: Int) -> Ticket? {
        guard pending != nil else { return nil }
        pending?.generation = generation
        return Ticket(opening: pending!.opening, generation: generation)
    }

    /// Fermeture du lecteur : l'ouverture pendante est consommée et finit `annule`, sans cause ni `remplace`.
    public func close() {
        pending.take()?.journey.cancel("lecteur_ouverture")
    }

    /// Retour du détaché annulé ou sans receveur : `annule` seulement si ce ticket possède encore l'ouverture pendante.
    public func abandoned(_ ticket: Ticket) {
        take(ticket)?.cancel("lecteur_ouverture")
    }

    /// Construction propriétaire sans PDF utilisable : `erreur lecteur_construction cause=lecture`.
    public func constructionFailed(_ ticket: Ticket) {
        take(ticket)?.fail("lecteur_construction", cause: .lecture)
    }

    /// PDF de la construction propriétaire affecté à la vue : au plus un jalon d'égalisation, puis `succes pages=<n>`.
    public func adopted(_ ticket: Ticket, equalization: ReaderEqualizationSummary, pages: Int) {
        guard let journey = take(ticket) else { return }
        if let milestone = equalization.milestone { journey.step(milestone.step, counts: milestone.counts) }
        journey.succeed("lecteur_ouverture", counts: [DiagnosticCount("pages", pages)])
    }

    private func take(_ ticket: Ticket) -> DiagnosticJourney? {
        guard let current = pending, current.opening == ticket.opening, current.generation == ticket.generation else {
            return nil
        }
        pending = nil
        return current.journey
    }
}

private extension Optional {
    mutating func take() -> Wrapped? {
        defer { self = nil }
        return self
    }
}
