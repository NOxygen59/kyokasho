// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Lectures préalables de l'export d'un document (PLAN-DIAG-001 E4 option A, étape A3, avenant AV-DIAG-013,
/// inventaire `E4-A3-INVENTAIRE-EXPORT-v2.md`).
///
/// Les deux lectures de `DocumentExport.start` (annotations ; cartes avec ses deux refus) et la conclusion de leur
/// arrêt sont **déplacées telles quelles** ici (option D) pour être éprouvées sur Mac avec les vraies lectures E3
/// (`ExportReads.annotations`, `ReviewStoreReads.exportCards`), passées en fermetures `read`.
///
/// Deux sorties **séparées**, jamais déduites l'une de l'autre :
/// - `Screen` dit à l'écran quoi faire ; il reproduit exactement l'ancien comportement (mêmes messages, y compris quand
///   une lecture s'arrête sur une annulation Cocoa ou URL **captée** : décision de NOxygen59 du 01/12/2026, « je
///   propose qu'on garde le message d'erreur ») ;
/// - l'issue du **journal** est réservée sur la racine `export` selon la table de `E4-CONTRAT-v5.md` § 3 (reprise de l'inventaire v2 § 2).
///
/// Invariant de raccordement (condition Codex) : `read` passe le récepteur fourni **directement** au lecteur E3, de
/// façon synchrone ; aucun événement n'est ajouté après le vrai lecteur. Le **repli causal** est alors le dernier
/// capté si son étape est une étape bloquante de ce lecteur : les lecteurs E3 émettent ce repli juste avant de lever
/// (`AnnotationsUnreadable`) ou de rendre `nil`. On ne cherche jamais un repli bloquant plus ancien.
public enum ExportPreflight {
    /// Ce que l'écran fait de la lecture (parité ligne à ligne avec l'ancien `DocumentExport.start`).
    public enum Screen<T> {
        /// Lecture rendue : l'export continue avec cette valeur.
        case ready(T)
        /// Lecture arrêtée : l'écran affiche le message « … n'ont pas pu être lues ».
        case stopped
        /// Sortie silencieuse (annulation levée ; pour les cartes, toute erreur levée).
        case silent
        /// Cartes : pas de modèle par défaut (« Aucun modèle de carte. »), aucune lecture faite.
        case refusedNoTemplate
        /// Cartes : liste vide (« Aucune carte créée depuis ce document. »).
        case refusedNoCard
    }

    /// Récepteur d'un événement E3 capté pendant la lecture.
    public typealias Capture = (DiagnosticEvent) -> Void

    /// Étapes bloquantes de `ExportReads.annotations` (lectures obligatoires de la base). `export_ocr_illisible`
    /// (décodage d'un OCR, plafonné) n'arrête rien et n'en fait pas partie.
    public static let annotationSteps: Set<String> = ["export_surlignages_lecture", "export_notes_lecture",
                                                      "export_encre_lecture", "export_ocr_lecture"]
    /// Étape bloquante de `ReviewStoreReads.exportCards`.
    public static let cardSteps: Set<String> = ["export_cartes_lecture"]

    /// Annotations (PDF annoté, images, Markdown). `forward` retransmet un événement **tel quel**, à son propre niveau
    /// (l'app : `DiagnosticCenter.shared.emit($0.level, $0)`).
    public static func annotations<T>(journey: DiagnosticJourney, forward: Capture,
                                      read: (@escaping Capture) throws -> T) -> Screen<T> {
        var captured: [DiagnosticEvent] = []
        do {
            let value = try read { captured.append($0) }
            captured.forEach(forward)
            return .ready(value)
        } catch {
            conclude(journey, captured: captured, blocking: annotationSteps, step: "export_annotations_lecture",
                     error: error, forward: forward)
            return error is CancellationError ? .silent : .stopped
        }
    }

    /// Cartes. `hasTemplate` : modèle par défaut **et** son identifiant présents (sinon aucune lecture). `read` rend
    /// `nil` pour une lecture qui a échoué, `[]` pour aucune carte.
    public static func cards<T>(journey: DiagnosticJourney, hasTemplate: Bool, forward: Capture,
                                read: (@escaping Capture) throws -> [T]?) -> Screen<[T]> {
        guard hasTemplate else {
            journey.refuse("export_refus_modele")
            return .refusedNoTemplate
        }
        var captured: [DiagnosticEvent] = []
        let list: [T]?
        do {
            list = try read { captured.append($0) }
        } catch {
            // Le lecteur E3 ne relance que `CancellationError` ; l'écran reste silencieux pour toute erreur levée,
            // comme avant, mais le journal dit la vérité (annulation, ou erreur réelle).
            conclude(journey, captured: captured, blocking: cardSteps, step: "export_cartes_lecture",
                     error: error, forward: forward)
            return .silent
        }
        guard let list else {
            conclude(journey, captured: captured, blocking: cardSteps, step: "export_cartes_lecture",
                     error: nil, forward: forward)
            return .stopped
        }
        captured.forEach(forward)
        if list.isEmpty {
            journey.refuse("export_refus_aucune_carte")
            return .refusedNoCard
        }
        return .ready(list)
    }

    /// Issue du journal d'une lecture **arrêtée** (`E4-CONTRAT-v5.md` § 3, lectures préalables) : une seule tentative de fin.
    /// Le repli causal n'est consommé (non écrit) que si cette fin est réservée ; sinon il est retransmis.
    static func conclude(_ journey: DiagnosticJourney, captured: [DiagnosticEvent], blocking: Set<String>,
                         step: StaticString, error: Error?, forward: Capture) {
        var rest = captured
        if let error, DiagnosticJourney.isCancellation(error) {
            journey.cancel("export")                                   // 1. annulation levée : tout est retransmis
        } else if let last = rest.last, blocking.contains("\(last.step)"), last.outcome == .repli,
                  last.cause.isCancellation || (last.level == .erreur && last.cause != .aucune) {
            // 2. annulation captée (Cocoa, URL) → `annule export` (pas `transfer`, qui garderait l'étape E3) ;
            // 3. repli E3 en erreur → même étape, même cause. Un refus ici veut dire que la racine est déjà fermée :
            // aucune autre fin n'est tentée, le repli est retransmis.
            let closed = last.cause.isCancellation ? journey.cancel("export") : journey.transfer(last)
            if closed { rest.removeLast() }
        } else {
            fail(journey, step: step, error: error)                    // 4. aucun repli causal admissible
        }
        rest.forEach(forward)
    }

    private static func fail(_ journey: DiagnosticJourney, step: StaticString, error: Error?) {
        if let error { journey.fail(step, error) } else { journey.fail(step, cause: .lecture) }
    }
}
