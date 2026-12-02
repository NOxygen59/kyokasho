// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Parcours d'une lecture OCR de page (PLAN-DIAG-001 E4, lot L4, `E4-L4-CONTRAT.md` § 2), tenu par `OCRService.page`.
///
/// Ouvert **seulement** après la réutilisation du cache (un cache réutilisé n'écrit rien) ; jalons `attente_abandon`
/// (au plus une fois), `attente`, `lecture` ; une issue : `succes ocr` avec `lignes=` et `force=`, ou l'échec par le socle
/// (`annule` sans cause pour une annulation attestée, sinon `erreur` avec sa cause). Ni texte reconnu, ni identifiant
/// de moteur, ni nom : seulement des nombres et la référence courte salée du document. Utilisé dans l'acteur
/// `OCRService` uniquement (jamais partagé entre fils).
final class OCRPageJourney {
    /// Fabrique du parcours pour un identifiant de document (référence salée faite par la fabrique).
    typealias Factory = @Sendable (String) -> DiagnosticJourney

    /// Défaut de l'app : zone `ocr`, étape `ocr`, référence courte du centre, récepteur du centre.
    static let app: Factory = { DiagnosticJourney(.ocr, "ocr", ref: DiagnosticCenter.shared.ref($0)) }

    private let make: Factory
    private let documentId: String
    private(set) var journey: DiagnosticJourney?
    private var waitedOnAbandoned = false

    init(_ make: @escaping Factory, documentId: String) {
        self.make = make
        self.documentId = documentId
    }

    /// Après la réutilisation du cache : le travail commence (`debut`).
    func begin() { if journey == nil { journey = make(documentId) } }

    /// Attente d'une lecture abandonnée encore en cours : un seul jalon par appel, au premier tour.
    func waitingOnAbandoned() {
        guard journey != nil, !waitedOnAbandoned else { return }   // noté seulement une fois le parcours ouvert
        waitedOnAbandoned = true
        journey?.step("attente_abandon")
    }

    /// Lecture en cours rejointe.
    func joined() { journey?.step("attente") }

    /// Nouvelle lecture lancée.
    func launched() { journey?.step("lecture") }

    /// Retour réussi : nombre de lignes du résultat, lecture forcée ou non.
    func succeeded(_ page: OCRPage, force: Bool) {
        journey?.succeed("ocr", counts: [DiagnosticCount("lignes", page.lines.count), DiagnosticCount("force", force ? 1 : 0)])
    }

    /// Erreur levée : le socle classe (annulation attestée → `annule` sans cause, sinon `erreur` avec la cause). Rien
    /// si le parcours n'a pas été ouvert (annulation avant le travail, cache réutilisé).
    func failed(_ error: Error) { journey?.fail("ocr", error) }
}
