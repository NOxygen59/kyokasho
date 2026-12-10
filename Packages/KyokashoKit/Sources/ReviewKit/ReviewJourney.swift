// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Parcours des cartes et de la révision (PLAN-DIAG-001 E4, lot L5, `E4-L5-CONTRAT.md` § 2) : une racine par opération
/// qui écrit (carte du dictionnaire, lot d'une page, réponse, réponse annulée), une issue **après** le résultat
/// de l'opération, ou après la garde qui la refuse. Jamais un
/// mot, une lecture, une note, un nom de paquet, de modèle ni de média : des nombres et la référence salée du document.
public enum ReviewJourney {
    /// Fabrique d'une racine ; l'identifiant du document est réduit à sa référence salée par la fabrique.
    public typealias Make = (DiagnosticZone, StaticString, String?) -> DiagnosticJourney
    public static let app: Make = { zone, step, documentId in
        DiagnosticJourney(zone, step, ref: documentId.map { DiagnosticCenter.shared.ref($0) })
    }

    // MARK: Lot d'une page (l'écran garde l'appel, ses messages et ses lignes existantes)

    public static func page(documentId: String, make: Make = app) -> DiagnosticJourney { make(.cartes, "cartes_page", documentId) }

    /// `added` cartes écrites dans la transaction sur `requested` demandées ; le reste était déjà présent.
    public static func pageAdded(_ journey: DiagnosticJourney, requested: Int, added: Int) {
        journey.succeed("cartes_page", counts: [DiagnosticCount("demandees", requested), DiagnosticCount("ajoutees", added)])
    }

    /// Refus seulement pour la signature qu'émet `ReviewModel.addPageCards` sans paquet ou modèle : type exact `NSError`,
    /// domaine `Kyokasho.Cartes`, code 1 (elle n'atteste pas la provenance ; le domaine n'est jamais rendu). Toute autre
    /// erreur suit le socle.
    public static func pageFailed(_ journey: DiagnosticJourney, _ error: Error) {
        if type(of: error) == NSError.self, (error as NSError).domain == "Kyokasho.Cartes", (error as NSError).code == 1 {
            journey.refuse("cartes_page_sans_paquet")
        } else {
            journey.fail("cartes_page", error)
        }
    }

    // MARK: Révision

    /// Réponse à une carte : calcul FSRS puis enregistrement (carte et historique dans la même transaction), **déplacés
    /// tels quels** depuis `ReviewScreen.answer`. `succes` = enregistré.
    public static func answer(_ card: StudyCard, grade: Grade, settings: ReviewSettings, store: ReviewStore, now: Date,
                              duration: Double, make: Make = app) throws -> ReviewEntry {
        try run("revision_reponse", make) {
            let (updated, log) = try ReviewScheduler(settings: settings).review(card, grade: grade, now: now, duration: duration)
            return try store.record(updated, log: log)
        }
    }

    /// Réponse annulée par l'utilisateur : c'est une écriture réussie (`succes`), pas une opération `annule`.
    public static func undo(restoring card: StudyCard, logId: Int64, store: ReviewStore, make: Make = app) throws {
        try run("revision_retour", make) { try store.undo(restoring: card, logId: logId) }
    }

    private static func run<T>(_ step: StaticString, _ make: Make, _ body: () throws -> T) throws -> T {
        let journey = make(.revision, step, nil)
        do {
            let result = try body()
            journey.succeed(step)
            return result
        } catch {
            journey.fail(step, error)
            throw error
        }
    }
}
