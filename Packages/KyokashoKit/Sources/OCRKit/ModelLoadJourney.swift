// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Parcours d'une **tâche de chargement** d'un modèle MLX (PLAN-DIAG-001 E4, lot L11, `E4-L11-CONTRAT.md` § 3), zone
/// `mlx`, sans `doc` ni `parent`. Façade de `DiagnosticJourney` pour `GLMOCRKit`, qui n'importe pas `DiagnosticKit`.
///
/// Créé avec la tâche et rangé avec elle ; seul son créateur conclut. Les rejoints comptent `attentes` (le premier pose
/// le jalon `attente`) ; le premier abandon effectif fixe le motif (`remplace` ou `libere`), jamais réécrit. Issue :
/// motif noté → `annule` avec `remplace=1` ou `libere=1` ; sinon `succes`, ou l'échec classé par le socle (annulation
/// attestée → `annule`, sinon `erreur` avec cause fermée). Toutes les issues portent `attentes=<n>`. Ni nom de modèle,
/// ni dossier, ni texte d'erreur. Appelé sur l'acteur du slot ; le verrou garde l'objet `Sendable`.
public final class ModelLoadJourney: @unchecked Sendable {
    /// Motif d'un abandon de tâche.
    public enum Abandon: Sendable { case remplace, libere }
    /// Motif de libération d'un modèle gardé (`mlx_liberation`).
    public enum Release: Sendable { case changement, inactivite, demande }

    /// Récepteur des parcours : le centre de l'app, ou un enregistreur de test.
    public struct Sink: Sendable {
        let report: DiagnosticJourney.Report
        let wants: DiagnosticJourney.Wants
        /// **Tests seulement** : reçoit chaque parcours de chargement créé (`nil` pour l'app).
        let created: (@Sendable (ModelLoadJourney) -> Void)?
        /// **Tests seulement** : reçoit chaque parcours de libération, après sa conclusion (`nil` pour l'app).
        let released: (@Sendable (DiagnosticJourney) -> Void)?
        public init(report: @escaping DiagnosticJourney.Report, wants: @escaping DiagnosticJourney.Wants,
                    created: (@Sendable (ModelLoadJourney) -> Void)? = nil,
                    released: (@Sendable (DiagnosticJourney) -> Void)? = nil) {
            self.report = report
            self.wants = wants
            self.created = created
            self.released = released
        }
        /// Défaut de l'app : le centre de diagnostic.
        public static let app = Sink(report: DiagnosticJourney.center, wants: DiagnosticJourney.centerWants)
    }

    private let journey: DiagnosticJourney
    private let lock = NSLock()
    private var waits = 0
    private var motive: Abandon?

    /// Tâche créée : `debut mlx_chargement`.
    public init(_ sink: Sink) {
        journey = DiagnosticJourney(.mlx, "mlx_chargement", report: sink.report, wants: sink.wants)
        sink.created?(self)
    }

    /// Un appel rejoint la tâche avant d'attendre : compté seulement si l'issue n'est pas réservée ; le premier pose
    /// `attente`.
    public func joined() {
        lock.withLock {
            guard !journey.isClosed else { return }
            waits += 1
            if waits == 1 { journey.step("attente") }
        }
    }

    /// Premier abandon effectif (entrée retirée ou remplacée) : motif fixé, jamais réécrit ni posé après l'issue.
    public func abandon(_ reason: Abandon) {
        lock.withLock {
            guard motive == nil, !journey.isClosed else { return }
            motive = reason
        }
    }

    /// Le créateur a gardé le modèle.
    public func succeeded() { conclude(.kept) }

    /// Le créateur ne garde pas le conteneur rendu (garde non passée).
    public func discarded() { conclude(.discarded) }

    /// Le chargeur a levé `error` (rendue telle quelle à l'appelant).
    public func failed(_ error: Error) { conclude(.thrown(error)) }

    /// **Tests seulement** : rejoints comptés jusqu'ici.
    var waitsForTests: Int { lock.withLock { waits } }
    /// Identifiant des lignes de ce parcours.
    public var op: DiagnosticOperation { journey.op }
    /// Vrai si l'issue est réservée.
    public var isClosed: Bool { journey.isClosed }
    /// Issues ou étapes reçues après la première issue (ignorées).
    public var extraFinishes: Int { journey.extraFinishes }

    /// Un modèle gardé par l'acteur cesse de l'être : `mlx_liberation`, jalon du motif puis `succes`.
    public static func released(_ reason: Release, sink: Sink) {
        let journey = DiagnosticJourney(.mlx, "mlx_liberation", report: sink.report, wants: sink.wants)
        switch reason {
        case .changement: journey.step("changement")
        case .inactivite: journey.step("inactivite")
        case .demande: journey.step("demande")
        }
        journey.succeed("mlx_liberation")
        sink.released?(journey)
    }

    private enum End { case kept, discarded, thrown(Error) }

    /// Le motif noté passe avant tout ; `attentes` est figé sous le même verrou que la réservation de l'issue.
    private func conclude(_ end: End) {
        lock.withLock {
            let attentes = DiagnosticCount("attentes", waits)
            switch (motive, end) {
            case (.remplace?, _): journey.cancel("mlx_chargement", counts: [DiagnosticCount("remplace", 1), attentes])
            case (.libere?, _): journey.cancel("mlx_chargement", counts: [DiagnosticCount("libere", 1), attentes])
            case (nil, .kept): journey.succeed("mlx_chargement", counts: [attentes])
            case (nil, .discarded): journey.cancel("mlx_chargement", counts: [attentes])
            case (nil, .thrown(let error)): journey.fail("mlx_chargement", error, counts: [attentes])
            }
        }
    }
}
