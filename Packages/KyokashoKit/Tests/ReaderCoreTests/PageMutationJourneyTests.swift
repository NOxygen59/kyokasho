// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
@testable import ReaderCore
import XCTest

/// E4 lot L10 (`E4-L10-CONTRAT.md` r7 § 3 a et § 6) : la **même** frontière que `PageShift` et `importFromDrive`, sur un
/// vrai `DiagnosticJourney`. Chaque fait est basculé seul (table D/E/J) ; l'orchestrateur réel est éprouvé à part
/// (`PageShiftTests/PageMutationL10Tests.swift`), le câblage par `tests/test_diagnostic_e4_l10_wiring.py`.
@MainActor
final class PageMutationJourneyTests: XCTestCase {
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(DiagnosticEvent, DiagnosticLevel)] = []
        func add(_ e: DiagnosticEvent, _ l: DiagnosticLevel) { lock.withLock { stored.append((e, l)) } }
        var all: [(DiagnosticEvent, DiagnosticLevel)] { lock.withLock { stored } }
    }

    let sink = Sink()

    func root(_ family: PageMutationFamily) -> PageMutationJourney {
        let sink = self.sink
        return PageMutationJourney(family, make: { zone, step in
            DiagnosticJourney(zone, step, report: { e, l in sink.add(e, l) }, wants: { _ in true },
                              now: { 0 }, memory: { nil })
        })
    }

    /// Lignes de la racine : `étape issue [compteurs] [cause]` ; forme, niveau et unicité de l'issue contrôlés.
    func lines(_ r: PageMutationJourney, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        let j = r.journey
        j.flush()
        XCTAssertTrue(j.isClosed, file: file, line: line)
        XCTAssertEqual(j.extraFinishes, 0, file: file, line: line)
        return sink.all.filter { $0.0.op == j.op }.map { e, level in
            XCTAssertEqual(e.zone, r.family == .drive ? .drive : .pages, file: file, line: line)
            XCTAssertNil(e.ref, file: file, line: line)
            XCTAssertNil(e.parent, file: file, line: line)
            XCTAssertEqual(level, e.outcome == .erreur ? .erreur : .info, file: file, line: line)
            var parts = ["\(e.step)", e.outcome.rawValue]
            parts += e.counts.map { "\($0.name)=\($0.value)" }
            if e.cause != .aucune { parts.append("cause=\(e.cause.text)") }
            return parts.joined(separator: " ")
        }
    }

    /// Issue seule (après le début).
    func outcome(_ family: PageMutationFamily, _ o: PageMutationOutcome, _ set: (PageMutationContext) -> Void,
                 file: StaticString = #filePath, line: UInt = #line) -> String {
        let r = root(family)
        let c = PageMutationContext()
        set(c)
        r.finish(o, context: c)
        let all = lines(r, file: file, line: line)
        XCTAssertEqual(all.count, 2, file: file, line: line)
        XCTAssertEqual(all.first?.hasSuffix(" debut"), true, file: file, line: line)
        return all.last ?? ""
    }

    let produced = NSError(domain: "Kyokasho.PageShift", code: 1, userInfo: [NSLocalizedDescriptionKey: "Titre secret"])
    let permission = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
    var permissionCause: String { "cause=\(DiagnosticCause.from(permission).text)" }
    let w = PageJournalProof(42)

    // MARK: Succès

    func testSuccessForms() {
        XCTAssertEqual(outcome(.ajout, .returnedPages) { $0.noteValidatedCount(7) }, "pages_ajout succes pages=7")
        XCTAssertEqual(outcome(.retrait, .returnedPages) { $0.noteValidatedCount(3); $0.noteWarningCount(0) },
                       "pages_retrait succes pages=3")
        XCTAssertEqual(outcome(.restauration, .returnedPages) { $0.noteValidatedCount(5); $0.noteWarningCount(2) },
                       "pages_restauration succes pages=5 avertissements=2")
        let drive: [(DriveImportForm, String)] = [(.nouveau, "nouveau=1"), (.dejaPresent, "deja_present=1"),
                                                  (.identique, "identique=1"), (.remplace, "remplace=1")]
        for (form, count) in drive {
            XCTAssertEqual(outcome(.drive, .returnedDrive(form)) { _ in }, "drive_import succes \(count)")
        }
        let reprise: [(RepriseForm, String)] = [(.remplacement, "remplacement=1"), (.v2, "v2=1"), (.v3, "v3=1"),
                                                (.ancienAnnule, "ancien_annule=1"), (.ancienRien, "ancien_rien=1")]
        for (form, count) in reprise {
            XCTAssertEqual(outcome(.reprise, .returnedReprise(form)) { _ in }, "pages_reprise succes \(count)")
        }
    }

    func testDriveClassification() {
        XCTAssertEqual(DriveImportForm.classify(hadExisting: false, isNew: true, planned: false, completeReturned: false), .nouveau)
        XCTAssertEqual(DriveImportForm.classify(hadExisting: false, isNew: false, planned: false, completeReturned: false), .dejaPresent)
        XCTAssertEqual(DriveImportForm.classify(hadExisting: true, isNew: false, planned: false, completeReturned: false), .identique)
        XCTAssertEqual(DriveImportForm.classify(hadExisting: true, isNew: false, planned: true, completeReturned: true), .remplace)
        XCTAssertEqual(DriveImportForm.classify(hadExisting: true, isNew: true, planned: true, completeReturned: false),
                       .finalisationNonConfirmee)
    }

    func testUnconfirmedFinalisationCountsJournalOnlyWhenAttested() {
        let step = "drive_import_finalisation_non_confirmee erreur"
        XCTAssertEqual(outcome(.drive, .returnedDrive(.finalisationNonConfirmee)) { _ in }, "\(step) cause=inconnue")
        XCTAssertEqual(outcome(.drive, .returnedDrive(.finalisationNonConfirmee)) {
            $0.markWrites(.journal); $0.noteJournalProof(self.w); $0.noteJournalObservation(.lu(numero: self.w))
        }, "\(step) reprise_requise=1 cause=inconnue")
        for other: PageJournalObservation in [.lu(numero: PageJournalProof(43)), .illisible, .dejaAbsent, .retire] {
            XCTAssertEqual(outcome(.drive, .returnedDrive(.finalisationNonConfirmee)) {
                $0.noteJournalProof(self.w); $0.noteJournalObservation(other)
            }, "\(step) cause=inconnue")
        }
    }

    // MARK: Gardes

    func testOperationalGuardsRefuseWithoutCauseWhateverTheOtherFacts() {
        let table: [(PageMutationFamily, PageGuard, String)] = [
            (.ajout, .documentOuvert, "pages_ajout_document_ouvert"),
            (.retrait, .sauvegardeEnCours, "pages_retrait_sauvegarde_en_cours"),
            (.restauration, .operationEnCours, "pages_restauration_operation_en_cours"),
            (.ajout, .lectureIA, "pages_ajout_lecture_ia"),
            (.retrait, .repriseEnAttente, "pages_retrait_reprise_en_attente"),
            (.restauration, .occupeApresPreparation, "pages_restauration_occupe_apres_preparation"),
            (.drive, .documentOuvert, "drive_import_document_ouvert"),
            (.drive, .sauvegardeEnCours, "drive_import_sauvegarde_en_cours"),
            (.drive, .operationEnCours, "drive_import_operation_en_cours"),
            (.drive, .lectureIA, "drive_import_lecture_ia"),
        ]
        for (family, g, step) in table {
            XCTAssertEqual(outcome(family, .thrown(produced)) {
                $0.noteGuard(g); $0.noteJournalProof(self.w); $0.noteJournalObservation(.lu(numero: self.w))
            }, "\(step) refus")
        }
    }

    /// r8.1 point 10 : le refus vient du **fait de garde**, jamais du texte de l'erreur. Côte à côte : le vrai refus
    /// (fait posé, texte réel de la garde) et la même erreur, au même texte, sans fait de garde (erreur générique).
    func testRefusalIsByGuardFactNeverByText() {
        let texts = ["Ferme le document avant de modifier ses pages.", "Sauvegarde en cours : réessaie après sa fin.",
                     "Ferme le document avant de le remplacer."]
        for text in texts {
            let same = NSError(domain: "Kyokasho.PageShift", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
            XCTAssertEqual(outcome(.retrait, .thrown(same)) { $0.noteGuard(.documentOuvert) },
                           "pages_retrait_document_ouvert refus", text)
            XCTAssertEqual(outcome(.retrait, .thrown(same)) { _ in }, "pages_retrait_preparation erreur cause=autre#1", text)
            XCTAssertEqual(outcome(.drive, .thrown(same)) { _ in }, "drive_import_preparation erreur cause=autre#1", text)
        }
    }

    func testDataGuardFalseIsInvalidDataAtItsSiteWhateverE() {
        XCTAssertEqual(outcome(.ajout, .thrown(produced)) { $0.noteDataGuardFalse(.basesIndisponibles) },
                       "pages_ajout_bases_indisponibles erreur cause=donnees-invalides")
        XCTAssertEqual(outcome(.restauration, .thrown(produced)) { $0.noteDataGuardFalse(.copieAbsente) },
                       "pages_restauration_copie_absente erreur cause=donnees-invalides")
        XCTAssertEqual(outcome(.retrait, .thrown(CancellationError())) { $0.noteDataGuardFalse(.documentChange) },
                       "pages_retrait_document_change erreur cause=donnees-invalides")
        // E vrai et J vrai : étape de la garde, pas de phase ; compteur selon J.
        XCTAssertEqual(outcome(.reprise, .thrown(produced)) {
            $0.markWrites(.reconcile); $0.noteJournalProof(self.w); $0.noteJournalObservation(.lu(numero: self.w))
            $0.noteDataGuardFalse(.journalAmbigu)
        }, "pages_reprise_journal_ambigu erreur reprise_requise=1 cause=donnees-invalides")
        XCTAssertEqual(outcome(.reprise, .thrown(produced)) {
            $0.markWrites(.reconcile); $0.noteDataGuardFalse(.basesIndisponibles)
        }, "pages_reprise_bases_indisponibles erreur cause=donnees-invalides")
    }

    func testReadingThatThrowsKeepsItsRealCauseNotInvalidData() {
        // La lecture lève : l'erreur captée au site prime sur l'erreur re-levée.
        XCTAssertEqual(outcome(.restauration, .thrown(produced)) { c in
            _ = try? c.reading(.documentChange) { () throws -> Int in throw self.permission }
        }, "pages_restauration_document_change erreur \(permissionCause)")
        XCTAssertEqual(outcome(.restauration, .thrown(permission)) { $0.noteDataSite(.copieInvalide, error: self.permission) },
                       "pages_restauration_copie_invalide erreur \(permissionCause)")
        XCTAssertEqual(outcome(.retrait, .thrown(produced)) { $0.noteDataSite(.brouillonsIllisibles, error: self.permission) },
                       "pages_retrait_brouillons_illisibles erreur \(permissionCause)")
        // Une lecture réussie ne marque rien.
        XCTAssertEqual(outcome(.ajout, .thrown(permission)) { c in _ = c.reading(.documentChange) { 1 } },
                       "pages_ajout_preparation erreur \(permissionCause)")
        // Sans erreur au site, le `throw` produit est réduit (domaine non attesté : autre#1), jamais son texte.
        XCTAssertEqual(outcome(.ajout, .thrown(produced)) { _ in }, "pages_ajout_preparation erreur cause=autre#1")
    }

    // MARK: Annulation

    func testCancellationOnlyAtAdmissibleSiteBeforeWrites() {
        XCTAssertEqual(outcome(.retrait, .thrown(CancellationError())) { $0.markCancellationSite() },
                       "pages_retrait_preparation annule")
        XCTAssertEqual(outcome(.drive, .thrown(URLError(.cancelled))) { $0.markCancellationSite() },
                       "drive_import_preparation annule")
        XCTAssertEqual(outcome(.drive, .thrown(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))) {
            $0.markCancellationSite()
        }, "drive_import_preparation annule")
        // Site non admissible : jamais `annule`, cause `.inconnue` explicite.
        XCTAssertEqual(outcome(.ajout, .thrown(CancellationError())) { _ in }, "pages_ajout_preparation erreur cause=inconnue")
        // Site admissible mais panne ordinaire : erreur réelle.
        XCTAssertEqual(outcome(.ajout, .thrown(permission)) { $0.markCancellationSite() },
                       "pages_ajout_preparation erreur \(permissionCause)")
        // Après écriture : jamais `annule`.
        XCTAssertEqual(outcome(.ajout, .thrown(CancellationError())) { $0.markCancellationSite(); $0.markWrites(.journal) },
                       "pages_ajout_apres_journal erreur cause=inconnue")
        XCTAssertEqual(outcome(.reprise, .thrown(CancellationError())) { $0.markWrites(.reconcile) },
                       "pages_reprise_echec erreur cause=inconnue")
        // Lecture de garde qui lève une annulation : erreur `.inconnue` à l'étape du site.
        XCTAssertEqual(outcome(.restauration, .thrown(produced)) { $0.noteDataSite(.documentChange, error: CancellationError()) },
                       "pages_restauration_document_change erreur cause=inconnue")
    }

    func testCustomErrorImitatingCocoaCancellationStaysAnError() {
        struct Fake: CustomNSError {
            static var errorDomain: String { NSCocoaErrorDomain }
            var errorCode: Int { NSUserCancelledError }
        }
        let text = outcome(.drive, .thrown(Fake())) { $0.markCancellationSite() }
        XCTAssertTrue(text.hasPrefix("drive_import_preparation erreur cause="), text)
        XCTAssertFalse(text.contains("annule"), text)
    }

    // MARK: E et J basculés seuls

    func testEAloneMovesPreparationToPhase() {
        let set: (PageMutationContext) -> Void = { $0.noteJournalProof(self.w); $0.noteJournalObservation(.lu(numero: self.w)) }
        XCTAssertEqual(outcome(.ajout, .thrown(permission), set), "pages_ajout_preparation erreur reprise_requise=1 \(permissionCause)")
        XCTAssertEqual(outcome(.ajout, .thrown(permission)) { set($0); $0.markWrites(.journal) },
                       "pages_ajout_apres_journal erreur reprise_requise=1 \(permissionCause)")
        XCTAssertEqual(outcome(.drive, .thrown(permission)) { $0.markWrites(.importStarted) },
                       "drive_import_apres_import erreur \(permissionCause)")
        XCTAssertEqual(outcome(.drive, .thrown(permission)) { $0.markWrites(.journal) },
                       "drive_import_apres_journal erreur \(permissionCause)")
        // Drive : le site PDF absent (journal d'une autre tentative) n'attribue rien à cette racine.
        XCTAssertEqual(outcome(.drive, .thrown(produced)) { $0.markWrites(.journal); $0.noteDataSite(.pdfAbsent, error: nil) },
                       "drive_import_apres_journal erreur cause=autre#1")
        XCTAssertEqual(outcome(.reprise, .thrown(produced)) { $0.markWrites(.reconcile); $0.noteDataSite(.pdfAbsent, error: nil) },
                       "pages_reprise_pdf_absent erreur cause=autre#1")
        XCTAssertEqual(outcome(.reprise, .thrown(produced)) {
            $0.markWrites(.reconcile); $0.noteDataSite(.journalIllisible, error: self.permission)
        }, "pages_reprise_journal_illisible erreur \(permissionCause)")
        XCTAssertEqual(outcome(.reprise, .thrown(permission)) {
            $0.markWrites(.reconcile); $0.noteJournalObservation(.retire); $0.noteDataSite(.synchronisation, error: self.permission)
        }, "pages_reprise_synchronisation erreur \(permissionCause)")
    }

    /// L1 (contrat r8 P4) : `validateArchive(work, …)` qui lève avant `save` n'a pas de site de données ; une erreur
    /// générique avant le journal donne `F_preparation` avec la cause réduite, jamais `F_copie_invalide`.
    func testPreparationSiteIsNotCopyInvalid() {
        for (family, name) in [(PageMutationFamily.ajout, "ajout"), (.retrait, "retrait"), (.restauration, "restauration")] {
            XCTAssertEqual(outcome(family, .thrown(produced)) { _ in }, "pages_\(name)_preparation erreur cause=autre#1")
        }
        XCTAssertEqual(outcome(.retrait, .thrown(permission)) { _ in }, "pages_retrait_preparation erreur \(permissionCause)")
    }

    func testJAloneTogglesOnlyTheCounter() {
        let base = "pages_retrait_apres_journal erreur"
        let cases: [(PageJournalProof?, PageJournalObservation?, Bool)] = [
            (w, .lu(numero: w), true),
            (w, .lu(numero: PageJournalProof(7)), false),
            (nil, .lu(numero: w), false),
            (w, .illisible, false),
            (w, .dejaAbsent, false),
            (w, .retire, false),
            (w, nil, false),
        ]
        for (proof, observation, attested) in cases {
            let text = outcome(.retrait, .thrown(permission)) { c in
                c.markWrites(.journal)
                c.noteJournalProof(proof)
                if let observation { c.noteJournalObservation(observation) }
            }
            XCTAssertEqual(text, attested ? "\(base) reprise_requise=1 \(permissionCause)" : "\(base) \(permissionCause)")
        }
    }

    func testFactsAreSetOnceFirstWins() {
        let c = PageMutationContext()
        c.noteJournalObservation(.retire)
        c.noteJournalObservation(.lu(numero: w))
        XCTAssertEqual(c.observation, .retire)
        c.noteJournalProof(w)
        c.noteJournalProof(PageJournalProof(9))
        XCTAssertEqual(c.proof, w)
        c.markWrites(.journal)
        c.markWrites(.importStarted)
        XCTAssertEqual(c.writes, .journal)
        c.noteDataSite(.copieInvalide, error: permission)
        c.noteDataGuardFalse(.documentChange)
        XCTAssertEqual(c.dataSite, .copieInvalide)
        XCTAssertFalse(c.dataGuardFalse)
    }

    /// Constat R2 n° 1 : le retrait consommé par `complete` n'est un constat J que pour le propriétaire qui l'adopte
    /// (reprise) ; non adopté (Drive), il ne fige rien et la lecture du propriétaire reste possible.
    func testRemovalInsideCompleteBecomesJOnlyWhenAdopted() {
        let drive = PageMutationContext()
        drive.noteJournalProof(w)
        drive.noteRemoval(.retire)
        XCTAssertNil(drive.observation, "retrait d'un journal peut-être tiers : rien de figé")
        XCTAssertFalse(drive.journalObserved)
        drive.noteJournalObservation(.lu(numero: w))
        XCTAssertTrue(drive.journalAttested, "le constat propre de Drive décide")

        let reprise = PageMutationContext()
        reprise.noteJournalProof(w)
        reprise.noteRemoval(.dejaAbsent)
        reprise.noteRemoval(.retire)
        XCTAssertEqual(reprise.removal, .dejaAbsent, "premier résultat gardé")
        reprise.adoptRemoval()
        reprise.noteJournalObservation(.lu(numero: w))
        XCTAssertEqual(reprise.observation, .dejaAbsent, "résultat connu du retrait avant toute lecture")
        XCTAssertFalse(reprise.journalAttested)

        let rien = PageMutationContext()
        rien.adoptRemoval()
        XCTAssertNil(rien.observation, "sans retrait connu : la lecture reste à faire")
    }

    func testSecondFinishIsCountedNotEmitted() {
        let r = root(.ajout)
        let c = PageMutationContext()
        r.finish(.returnedPages, context: c)
        r.finish(.thrown(permission), context: c)
        r.journey.flush()
        XCTAssertEqual(r.journey.extraFinishes, 1)
        XCTAssertEqual(sink.all.filter { $0.0.op == r.journey.op }.count, 2)
    }

    // MARK: Vrai centre et magasin

    func testRealCenterAndStoreKeepOnlyErrorsOutsideDetailAndNoPrivateText() throws {
        for detailed in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("l10-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = DiagnosticStore(folder: folder)
            XCTAssertEqual(store.migrate(storedRevision: 0) { _ in }, .ready)
            let center = DiagnosticCenter()
            let lock = NSLock()
            _ = center.install(sink: { e in
                lock.withLock { XCTAssertTrue(store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0)) + "\n")) }
            }, salt: 7)
            center.setDetailed(detailed)
            let box = ReaderOpeningJourneyTests.Made()
            let make: PageMutationJourney.Make = { zone, step in
                let j = DiagnosticJourney(zone, step, report: { e, l in center.emit(l, e) }, wants: { center.wants($0) },
                                          memory: { nil })
                box.all.append(j)
                return j
            }
            let ok = PageMutationJourney(.ajout, make: make)
            let okContext = PageMutationContext()
            okContext.noteValidatedCount(4)
            ok.finish(.returnedPages, context: okContext)
            // Erreur portant toutes les sentinelles privées (contrat § 6) : titre, chemin, identifiant, UUID, empreinte,
            // révision ; ainsi qu'une erreur captée au site (reprise) et une garde de données.
            let secret = NSError(domain: "Kyokasho.PageShift", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Titre secret", NSFilePathErrorKey: "/var/mobile/secret/Kyokasho/page-shift.json",
                "documentId": "document-secret", "transaction": "6F1C2A4E-0B7D-4C1E-9A55-3D2B1E7F8C90",
                "hash": "c0ffeec0ffeec0ffeec0ffeec0ffeec0ffeec0ffeec0ffeec0ffeec0ffeec0ff", "revision": "rév. secrète"])
            for _ in 0..<3 {
                PageMutationJourney(.drive, make: make).finish(.thrown(secret), context: PageMutationContext())
            }
            let reprise = PageMutationContext()
            reprise.noteDataSite(.journalIllisible, error: secret)
            PageMutationJourney(.reprise, make: make).finish(.thrown(secret), context: reprise)
            for j in box.all { XCTAssertTrue(j.flush()); XCTAssertTrue(j.isClosed); XCTAssertEqual(j.extraFinishes, 0) }
            let bytes = try store.shareable().map { try Data(contentsOf: $0) }.reduce(Data(), +)
            let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
            let rows = text.split(separator: "\n").map(String.init)
            let errors = rows.filter { $0.contains("drive_import_preparation") && $0.contains("[erreur]") }
            XCTAssertEqual(errors.count, 3, "une erreur par objet, sans étouffement :\n\(text)")
            XCTAssertEqual(Set(errors.compactMap { ImportBatchTests.fields($0)?["op"] }).count, 3)
            XCTAssertEqual(rows.contains { $0.contains("pages_ajout") }, detailed, "succès et débuts seulement en détail")
            XCTAssertEqual(rows.contains { $0.contains("[info]") }, detailed)
            for sentinel in ["Titre secret", "doc=", "parent=", "/var/mobile/secret", "page-shift.json", "document-secret",
                             "6F1C2A4E", "c0ffee", "rév. secrète", "secret"] {
                XCTAssertFalse(text.contains(sentinel), sentinel)
            }
            XCTAssertEqual(rows.filter { $0.contains("pages_reprise_journal_illisible") && $0.contains("[erreur]") }.count, 1)
        }
    }
}
