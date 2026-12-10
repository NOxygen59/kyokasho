// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Parcours de la sauvegarde et de la restauration (PLAN-DIAG-001 E4, lot L3, `E4-L3-CONTRAT.md` § 2) : ouverture,
/// jalons et **décision du journal** à partir de l'erreur levée, sans toucher aux gardes, messages ni effets fichiers de
/// `LibraryBackupService` (qui appelle ces fonctions depuis ses enveloppes).
///
/// Une erreur se classe une seule fois (`decide`) : annulation attestée → `annule` sans cause ; **vrai** `NSError`
/// (type exact, ni `CustomNSError` ni sous-classe) de domaine `Kyokasho.Backup` et code `1` — les refus fabriqués par
/// `fail(_:)` du service (gardes préalables, refus R-3) → `refus` **sans cause** (le domaine sert à décider, jamais
/// rendu) ; toute autre → `erreur` avec sa cause réduite par le socle (`DiagnosticCause.from`).
public enum BackupJourney {
    /// Domaine et code des refus fabriqués par `LibraryBackupService.fail(_:)` (critère de décision seulement).
    static let refusalDomain = "Kyokasho.Backup"
    static let refusalCode = 1

    public enum Conclusion: Equatable, Sendable {
        case refused
        case cancelled
        case failed(DiagnosticCause)
    }

    // MARK: Ouverture

    /// Récepteur et horloges injectables (tests) ; par défaut le centre de l'app, l'horloge monotone et la mémoire
    /// installée.
    public struct Sink: Sendable {
        let report: DiagnosticJourney.Report
        let wants: DiagnosticJourney.Wants
        let now: @Sendable () -> UInt64
        let memory: (@Sendable () -> Int?)?
        public init(report: @escaping DiagnosticJourney.Report, wants: @escaping DiagnosticJourney.Wants,
                    now: @escaping @Sendable () -> UInt64, memory: (@Sendable () -> Int?)?) {
            self.report = report; self.wants = wants; self.now = now; self.memory = memory
        }
        public static let app = Sink(report: DiagnosticJourney.center, wants: DiagnosticJourney.centerWants,
                                     now: { DispatchTime.now().uptimeNanoseconds }, memory: nil)
        func open(_ step: StaticString) -> DiagnosticJourney {
            DiagnosticJourney(.sauvegarde, step, report: report, wants: wants, now: now, memory: memory)
        }
    }

    /// Sauvegarde : racine `sauvegarde`, ou enfant `sauvegarde_securite` de la confirmation de restauration (copie de
    /// sécurité R-3 ; l'enfant hérite du récepteur de son parent).
    public static func backup(parent: DiagnosticJourney?, sink: Sink = .app) -> DiagnosticJourney {
        parent?.child("sauvegarde_securite") ?? sink.open("sauvegarde")
    }

    public static func verification(sink: Sink = .app) -> DiagnosticJourney { sink.open("restauration_verification") }

    public static func confirmation(sink: Sink = .app) -> DiagnosticJourney { sink.open("restauration_confirmation") }

    /// « Annuler » de l'alerte, **après** la tentative d'effacement de la préparation (quel qu'en soit le résultat :
    /// cette ligne ne prouve pas l'effacement ; son échec reste le repli E3 site 10).
    @discardableResult
    public static func abandoned(sink: Sink = .app) -> DiagnosticJourney {
        let journey = sink.open("restauration_abandon")
        journey.cancel("restauration_abandon")
        return journey
    }

    // MARK: Décision et fermeture

    /// Une seule réduction `DiagnosticCause.from` ; l'annulation attestée passe avant le refus.
    public static func decide(_ error: Error) -> Conclusion {
        let cause = DiagnosticCause.from(error)
        if cause.isCancellation { return .cancelled }
        if Swift.type(of: error) == NSError.self {
            let ns = error as NSError
            if ns.domain == refusalDomain, ns.code == refusalCode { return .refused }
        }
        return .failed(cause)
    }

    /// Ferme `journey` sur l'erreur levée, à l'étape `step` (celle de son ouverture).
    public static func close(_ journey: DiagnosticJourney, _ step: StaticString, error: Error) {
        switch decide(error) {
        case .refused: journey.refuse(step)
        case .cancelled: journey.cancel(step)
        case .failed(let cause): journey.fail(step, cause: cause)
        }
    }

    /// Étape d'issue d'une sauvegarde : celle de son ouverture.
    public static func backupStep(_ journey: DiagnosticJourney) -> StaticString {
        journey.parent == nil ? "sauvegarde" : "sauvegarde_securite"
    }

    /// Sauvegarde réussie : `dossier=0 effacees=0` (prête à partager) ou `dossier=1 effacees=<removed>`.
    public static func backedUp(_ journey: DiagnosticJourney, inChosenFolder: Bool, removed: Int) {
        journey.succeed(backupStep(journey), counts: [DiagnosticCount("dossier", inChosenFolder ? 1 : 0),
                                                      DiagnosticCount("effacees", inChosenFolder ? removed : 0)])
    }

    /// Sauvegarde en erreur, refusée ou annulée (aucun compte).
    public static func backupFailed(_ journey: DiagnosticJourney, error: Error) {
        close(journey, backupStep(journey), error: error)
    }
}
