// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Famille d'une racine L10 (PLAN-DIAG-001 E4, lot L10, `E4-L10-CONTRAT.md` r7 § 2) : fixe la zone et les étapes
/// littérales. Fermée : aucune étape n'est fabriquée par concaténation.
public enum PageMutationFamily: Sendable, Equatable {
    case ajout, retrait, restauration, drive, reprise
}

/// Garde **opérationnelle** rencontrée (§ 3) : l'issue est un `refus` (`info`, sans cause).
public enum PageGuard: Sendable, Equatable {
    case documentOuvert, sauvegardeEnCours, operationEnCours, lectureIA, repriseEnAttente, occupeApresPreparation
}

/// Site de données ou étape de reprise fixé **au site** (§ 3), jamais déduit du texte ou du domaine de l'erreur.
public enum PageDataSite: Sendable, Equatable {
    case basesIndisponibles, copieAbsente, copieInvalide, documentChange, brouillonsIllisibles
    case journalAmbigu, journalIllisible, pdfAbsent, synchronisation
}

/// Phase E atteinte (§ 3 a) : des écritures sur les données actives sont possibles.
public enum PageWritePhase: Sendable, Equatable {
    /// Journal de cette tentative écrit (retour normal de `save`) : pages ou remplacement Drive.
    case journal
    /// Import Drive non journalisé entré (juste avant `operation` ou `perform`).
    case importStarted
    /// Reprise avec journal présent (`reconcile`).
    case reconcile
}

/// Preuve `W` (§ 3 a) : numéro de fichier système du marqueur lu après son écriture. Opaque, comparé par valeur,
/// jamais émis. Sa conversion depuis les attributs reste dans l'app.
public struct PageJournalProof: Sendable, Equatable {
    let raw: UInt64
    public init(_ raw: UInt64) { self.raw = raw }
}

/// Observation unique du marqueur au point de collecte de J (§ 3 a).
public enum PageJournalObservation: Sendable, Equatable {
    /// Notre retrait a réussi (J faux attesté).
    case retire
    /// Fichier introuvable (`isMissingFile`) au retrait ou à la lecture (J faux attesté).
    case dejaAbsent
    /// Marqueur présent, numéro lu (J vrai seulement s'il égale `W`).
    case lu(numero: PageJournalProof)
    /// Attribut manquant ou lecture en échec (J non attesté).
    case illisible
}

/// Forme d'un import Drive revenu normalement (§ 3, succès `drive_import`).
public enum DriveImportForm: Sendable, Equatable {
    case nouveau, dejaPresent, identique, remplace
    /// Plan produit mais `complete` non revenu sur **notre** journal : issue d'erreur dédiée.
    case finalisationNonConfirmee

    /// Seule règle de forme, commune à `importFromDrive` et aux essais.
    public static func classify(hadExisting: Bool, isNew: Bool, planned: Bool, completeReturned: Bool) -> DriveImportForm {
        guard hadExisting else { return isNew ? .nouveau : .dejaPresent }
        guard planned else { return .identique }
        return completeReturned ? .remplace : .finalisationNonConfirmee
    }
}

/// Forme d'une reprise réussie (§ 3, `pages_reprise`).
public enum RepriseForm: Sendable, Equatable {
    case remplacement, v2, v3, ancienAnnule, ancienRien
}

/// Issue remise par le propriétaire de la racine à l'unique entrée terminale.
public enum PageMutationOutcome {
    case thrown(Error)
    case returnedPages
    case returnedDrive(DriveImportForm)
    case returnedReprise(RepriseForm)
}

/// Faits d'**une** racine L10 (§ 6) : il mémorise seulement. Ni parcours, ni émission, ni clôture ; ni modèle, URL,
/// fichier, base, horloge ou identifiant. Chaque fait est posé au plus une fois (le premier gagne).
@MainActor
public final class PageMutationContext {
    public private(set) var pageGuard: PageGuard?
    public private(set) var dataSite: PageDataSite?
    /// Vrai si la garde de données a été **évaluée** et est fausse (§ 3 a, 1 bis).
    public private(set) var dataGuardFalse = false
    private var siteError: Error?
    public private(set) var writes: PageWritePhase?
    public private(set) var cancellationSite = false
    public private(set) var proof: PageJournalProof?
    public private(set) var observation: PageJournalObservation?
    public private(set) var validatedCount: Int?
    public private(set) var warningCount = 0
    public private(set) var completeReturned = false

    public nonisolated init() {}

    public func noteGuard(_ g: PageGuard) {
        if pageGuard == nil { pageGuard = g }
    }

    /// Garde de données désignée évaluée à faux, juste avant le `throw` existant.
    public func noteDataGuardFalse(_ site: PageDataSite) {
        guard dataSite == nil else { return }
        dataSite = site
        dataGuardFalse = true
    }

    /// Site de données ou de reprise, avec l'erreur réelle captée au site s'il y en a une.
    public func noteDataSite(_ site: PageDataSite, error: Error?) {
        guard dataSite == nil else { return }
        dataSite = site
        siteError = error
    }

    /// Lecture au site : son erreur éventuelle est mémorisée pour ce site, puis relancée telle quelle.
    public func reading<T>(_ site: PageDataSite, _ body: () throws -> T) rethrows -> T {
        do { return try body() } catch {
            noteDataSite(site, error: error)
            throw error
        }
    }

    public func markWrites(_ phase: PageWritePhase) {
        if writes == nil { writes = phase }
    }

    /// Erreur d'un site d'annulation admissible (contrôle existant, retour du plan Drive ou de `buildPDF`).
    public func markCancellationSite() { cancellationSite = true }

    public func noteJournalProof(_ w: PageJournalProof?) {
        if proof == nil { proof = w }
    }

    /// J figé une seule fois : le premier constat gagne.
    public func noteJournalObservation(_ o: PageJournalObservation) {
        if observation == nil { observation = o }
    }

    public var journalObserved: Bool { observation != nil }

    /// Résultat connu d'un retrait du marqueur **dans `complete`** (§ 3 a) : il ne devient un constat J que si la
    /// reprise, propriétaire de ce journal, l'adopte. Drive l'ignore (le journal consommé peut être celui d'un autre)
    /// et observe après ses propres branches de retrait.
    public private(set) var removal: PageJournalObservation?

    public func noteRemoval(_ o: PageJournalObservation) {
        if removal == nil { removal = o }
    }

    /// Reprise seulement : transmet le résultat connu du retrait au constat J (le premier constat gagne toujours).
    public func adoptRemoval() {
        if let removal { noteJournalObservation(removal) }
    }

    public func noteValidatedCount(_ n: Int) { validatedCount = n }

    /// Nombre d'avertissements du retour `[String]` réel (aucune chaîne transmise).
    public func noteWarningCount(_ n: Int) { warningCount = n }

    /// `complete` revenu sans exception sur le journal de **cette** tentative (transaction comparée par l'appelant).
    public func noteCompleteReturned() { completeReturned = true }

    /// J vrai : preuve `W` présente et marqueur lu avec le même numéro.
    var journalAttested: Bool {
        guard let proof, case .lu(let numero)? = observation else { return false }
        return numero == proof
    }

    var capturedError: Error? { siteError }
}

/// Copie en lecture seule de ce que `finish` consomme (contrat r8 § 6 bis, P2.1), pour les essais seulement.
public struct PageMutationCapture: Sendable, Equatable {
    public let family: PageMutationFamily
    /// Identité de l'objet `DiagnosticJourney` créé par la fabrique pour cette racine.
    public let journey: ObjectIdentifier
    public let proof: PageJournalProof?
    public let observation: PageJournalObservation?
    /// J attesté (`W` présent et marqueur lu avec le même numéro).
    public let journalAttested: Bool
}

/// Racine L10 : seul propriétaire du `DiagnosticJourney` (§ 6). Possédée par `run`, `reconcile` ou `importFromDrive`,
/// close une fois par `finish`, seule entrée terminale.
@MainActor
public final class PageMutationJourney {
    public typealias Make = @MainActor (DiagnosticZone, StaticString) -> DiagnosticJourney
    public nonisolated static let center: Make = { zone, step in DiagnosticJourney(zone, step) }
    /// Observateur d'essai (P2.1) : `nil` en production, posé et retiré par chaque fixture ; appelé **dans** `finish`
    /// avec ce que `finish` consomme. Aucune relecture, attente ni checkpoint.
    public static var testObserver: (@MainActor (PageMutationCapture) -> Void)?

    public let family: PageMutationFamily
    let journey: DiagnosticJourney
    private let steps: Steps

    public init(_ family: PageMutationFamily, make: Make = PageMutationJourney.center) {
        self.family = family
        self.steps = Steps.of(family)
        self.journey = make(steps.zone, steps.root)
    }

    /// Décide et clôt (règle unique, § 3 a). Une seule réduction de cause ; jamais `fail(step, error)`.
    public func finish(_ outcome: PageMutationOutcome, context c: PageMutationContext) {
        Self.testObserver?(PageMutationCapture(family: family, journey: ObjectIdentifier(journey), proof: c.proof,
                                               observation: c.observation, journalAttested: c.journalAttested))
        let resume = c.journalAttested ? [DiagnosticCount("reprise_requise", 1)] : []
        switch outcome {
        case .returnedPages:
            var counts: [DiagnosticCount] = []
            if let n = c.validatedCount { counts.append(DiagnosticCount("pages", n)) }
            if c.warningCount > 0 { counts.append(DiagnosticCount("avertissements", c.warningCount)) }
            journey.succeed(steps.root, counts: counts)
        case .returnedReprise(let form):
            journey.succeed(steps.root, counts: [Self.count(form)])
        case .returnedDrive(.finalisationNonConfirmee):
            journey.fail("drive_import_finalisation_non_confirmee", cause: .inconnue, counts: resume)
        case .returnedDrive(let form):
            journey.succeed(steps.root, counts: [Self.count(form)])
        case .thrown(let error):
            if let g = c.pageGuard {
                journey.refuse(steps.step(for: g))
                return
            }
            if c.dataGuardFalse, let site = c.dataSite, let step = steps.step(for: site) {
                journey.fail(step, cause: .donneesInvalides, counts: resume)
                return
            }
            let cause = DiagnosticCause.from(c.capturedError ?? error)
            if cause.isCancellation, c.cancellationSite, c.writes == nil {
                journey.cancel(steps.generic)
                return
            }
            let step: StaticString
            if let phase = c.writes {
                step = family == .reprise ? (c.dataSite.flatMap(steps.step(for:)) ?? steps.generic) : steps.phase(phase)
            } else {
                step = c.dataSite.flatMap(steps.step(for:)) ?? steps.generic
            }
            journey.fail(step, cause: cause.isCancellation ? .inconnue : cause, counts: resume)
        }
    }

    private static func count(_ form: DriveImportForm) -> DiagnosticCount {
        switch form {
        case .nouveau: return DiagnosticCount("nouveau", 1)
        case .dejaPresent: return DiagnosticCount("deja_present", 1)
        case .identique: return DiagnosticCount("identique", 1)
        case .remplace, .finalisationNonConfirmee: return DiagnosticCount("remplace", 1)
        }
    }

    private static func count(_ form: RepriseForm) -> DiagnosticCount {
        switch form {
        case .remplacement: return DiagnosticCount("remplacement", 1)
        case .v2: return DiagnosticCount("v2", 1)
        case .v3: return DiagnosticCount("v3", 1)
        case .ancienAnnule: return DiagnosticCount("ancien_annule", 1)
        case .ancienRien: return DiagnosticCount("ancien_rien", 1)
        }
    }
}

/// Étapes littérales d'une famille (`nil` : site sans étape dédiée dans cette famille).
private struct Steps {
    let zone: DiagnosticZone
    let root: StaticString
    let documentOuvert, sauvegarde, operation: StaticString
    var lectureIA, repriseAttente, occupe: StaticString?
    var bases, copieAbsente, copieInvalide, documentChange, brouillons: StaticString?
    var journalAmbigu, journalIllisible, pdfAbsent, synchronisation: StaticString?
    /// Erreur sans étape dédiée : `F_preparation`, ou `pages_reprise_echec`.
    let generic: StaticString
    var apresJournal: StaticString
    var apresImport: StaticString?

    func step(for g: PageGuard) -> StaticString {
        switch g {
        case .documentOuvert: return documentOuvert
        case .sauvegardeEnCours: return sauvegarde
        case .operationEnCours: return operation
        case .lectureIA: return lectureIA ?? generic
        case .repriseEnAttente: return repriseAttente ?? operation
        case .occupeApresPreparation: return occupe ?? generic
        }
    }

    func step(for site: PageDataSite) -> StaticString? {
        switch site {
        case .basesIndisponibles: return bases
        case .copieAbsente: return copieAbsente
        case .copieInvalide: return copieInvalide
        case .documentChange: return documentChange
        case .brouillonsIllisibles: return brouillons
        case .journalAmbigu: return journalAmbigu
        case .journalIllisible: return journalIllisible
        case .pdfAbsent: return pdfAbsent
        case .synchronisation: return synchronisation
        }
    }

    func phase(_ p: PageWritePhase) -> StaticString {
        switch p {
        case .journal: return apresJournal
        case .importStarted: return apresImport ?? apresJournal
        case .reconcile: return generic
        }
    }

    static func of(_ family: PageMutationFamily) -> Steps {
        switch family {
        case .ajout:
            return Steps(zone: .pages, root: "pages_ajout", documentOuvert: "pages_ajout_document_ouvert",
                         sauvegarde: "pages_ajout_sauvegarde_en_cours", operation: "pages_ajout_operation_en_cours",
                         lectureIA: "pages_ajout_lecture_ia", repriseAttente: "pages_ajout_reprise_en_attente",
                         occupe: "pages_ajout_occupe_apres_preparation", bases: "pages_ajout_bases_indisponibles",
                         copieAbsente: "pages_ajout_copie_absente", copieInvalide: "pages_ajout_copie_invalide",
                         documentChange: "pages_ajout_document_change", brouillons: "pages_ajout_brouillons_illisibles",
                         generic: "pages_ajout_preparation", apresJournal: "pages_ajout_apres_journal")
        case .retrait:
            return Steps(zone: .pages, root: "pages_retrait", documentOuvert: "pages_retrait_document_ouvert",
                         sauvegarde: "pages_retrait_sauvegarde_en_cours", operation: "pages_retrait_operation_en_cours",
                         lectureIA: "pages_retrait_lecture_ia", repriseAttente: "pages_retrait_reprise_en_attente",
                         occupe: "pages_retrait_occupe_apres_preparation", bases: "pages_retrait_bases_indisponibles",
                         copieAbsente: "pages_retrait_copie_absente", copieInvalide: "pages_retrait_copie_invalide",
                         documentChange: "pages_retrait_document_change", brouillons: "pages_retrait_brouillons_illisibles",
                         generic: "pages_retrait_preparation", apresJournal: "pages_retrait_apres_journal")
        case .restauration:
            return Steps(zone: .pages, root: "pages_restauration", documentOuvert: "pages_restauration_document_ouvert",
                         sauvegarde: "pages_restauration_sauvegarde_en_cours",
                         operation: "pages_restauration_operation_en_cours", lectureIA: "pages_restauration_lecture_ia",
                         repriseAttente: "pages_restauration_reprise_en_attente",
                         occupe: "pages_restauration_occupe_apres_preparation",
                         bases: "pages_restauration_bases_indisponibles", copieAbsente: "pages_restauration_copie_absente",
                         copieInvalide: "pages_restauration_copie_invalide",
                         documentChange: "pages_restauration_document_change",
                         brouillons: "pages_restauration_brouillons_illisibles",
                         generic: "pages_restauration_preparation", apresJournal: "pages_restauration_apres_journal")
        case .drive:
            return Steps(zone: .drive, root: "drive_import", documentOuvert: "drive_import_document_ouvert",
                         sauvegarde: "drive_import_sauvegarde_en_cours", operation: "drive_import_operation_en_cours",
                         lectureIA: "drive_import_lecture_ia", generic: "drive_import_preparation",
                         apresJournal: "drive_import_apres_journal", apresImport: "drive_import_apres_import")
        case .reprise:
            return Steps(zone: .pages, root: "pages_reprise", documentOuvert: "pages_reprise_echec",
                         sauvegarde: "pages_reprise_echec", operation: "pages_reprise_echec",
                         bases: "pages_reprise_bases_indisponibles", journalAmbigu: "pages_reprise_journal_ambigu",
                         journalIllisible: "pages_reprise_journal_illisible", pdfAbsent: "pages_reprise_pdf_absent",
                         synchronisation: "pages_reprise_synchronisation", generic: "pages_reprise_echec",
                         apresJournal: "pages_reprise_echec")
        }
    }
}
