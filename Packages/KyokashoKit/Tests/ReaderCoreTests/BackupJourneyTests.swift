// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
@testable import ReaderCore
import XCTest

/// E4 lot L3 (`E4-L3-CONTRAT.md` § 2 et § 5) : le **même** `BackupJourney` que l'app (ouverture, décision, fermeture),
/// vrai `DiagnosticJourney`, vrai centre relié à un vrai journal jetable ; toutes les lignes relues **sur le disque**, en
/// multiplicité, avec oracles littéraux. Les jalons `archive` et `copie` sont posés ici à la main pour fixer leur rendu ;
/// leur place dans l'app est prouvée par la relecture du diff et la recette (contrat § 5).
final class BackupJourneyTests: XCTestCase {
    var folder: URL!
    var diagnostics: DiagnosticStore!
    var center: DiagnosticCenter!
    var writes = ExportPreflightTests.Writes()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("l3-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        diagnostics = DiagnosticStore(folder: folder)
        XCTAssertEqual(diagnostics.migrate(storedRevision: 0) { _ in }, .ready)
        center = DiagnosticCenter()
        writes = ExportPreflightTests.Writes()
        let store = diagnostics!, writes = writes, lock = NSLock()
        _ = center.install(sink: { e in
            lock.withLock {
                writes.add(store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0),
                                                                    timeZone: ExportPreflightTests.utc) + "\n"))
            }
        }, salt: 1)
        center.setDetailed(true)
    }

    override func tearDown() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    // MARK: - Aides

    typealias Line = ExportPreflightTests.Line

    /// Récepteur du test : centre local, horloge monotone fixe (`t=0ms` sur chaque fin), pas de mémoire.
    var sink: BackupJourney.Sink {
        let center = self.center!
        return BackupJourney.Sink(report: { e, l in center.emit(l, e) }, wants: { center.wants($0) }, now: { 0 }, memory: { nil })
    }

    /// Barrière bornée de **chaque** objet (racines et enfants) puis relecture des octets : toutes les lignes comparées en
    /// multiplicité ; aucune fin en trop ; aucune sentinelle ; par objet, `debut` puis jalons puis **une** issue (ordre
    /// par objet seulement, jamais entre objets).
    func assertJournal(_ objects: [DiagnosticJourney], _ expected: [Line], file: StaticString = #filePath, line: UInt = #line) throws {
        for (i, object) in objects.enumerated() {
            guard object.flush() else { return XCTFail("remise de l'objet \(i) non finie à temps", file: file, line: line) }
            XCTAssertEqual(object.extraFinishes, 0, "tentatives de fin en trop (objet \(i))", file: file, line: line)
        }
        XCTAssertEqual(writes.failures, 0, file: file, line: line)
        let bytes = try diagnostics.shareable().map { try Data(contentsOf: $0) }.reduce(Data(), +)
        let text = try XCTUnwrap(String(data: bytes, encoding: .utf8))
        XCTAssertEqual(ExportPreflightTests.leaks(in: text), [], "sentinelles écrites", file: file, line: line)
        var raw = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(raw.last, "", "journal terminé par une fin de ligne", file: file, line: line)
        raw.removeLast()
        XCTAssertFalse(raw.contains(""), "aucune ligne vide intérieure", file: file, line: line)
        XCTAssertEqual(writes.count, raw.count, "une écriture par ligne", file: file, line: line)
        let parsed = raw.map(ExportPreflightTests.parse)
        XCTAssertFalse(parsed.contains { $0 == nil }, "ligne illisible ou à clé répétée", file: file, line: line)
        let got = parsed.compactMap { $0 }
        XCTAssertTrue(ExportPreflightTests.same(got, expected),
                      "journal ≠ attendu :\n\(got.map(ExportPreflightTests.key).sorted().joined(separator: "\n"))", file: file, line: line)
        // Par objet (même `op` **et** même `parent`, jamais l'`op` seul) : suite exacte des étapes nommées et issues, dans
        // l'ordre attendu — début, jalons nommés dans leur ordre, une issue. Aucun ordre entre objets. `op` est tiré au
        // hasard sans contrôle de collision (v5 § 1) : si deux objets du scénario partagent la même clé (`op`, `parent`),
        // leurs suites sont indiscernables et seule la comparaison d'ordre est écartée pour eux ; la comparaison complète
        // en multiplicité, `flush` et `extraFinishes` ci-dessus restent appliqués.
        let keys = objects.map { "\($0.op.text)|\($0.parent?.text ?? "")" }
        for (index, object) in objects.enumerated() where keys.filter({ $0 == keys[index] }).count == 1 {
            func mine(_ lines: [Line]) -> [String] {
                lines.filter { $0.fields["op"] == object.op.text && $0.fields["parent"] == object.parent?.text }
                    .map { "\($0.fields["étape"]!)/\($0.fields["issue"]!)" }
            }
            XCTAssertEqual(mine(got), mine(expected), "suite de l'objet \(object.op.text)", file: file, line: line)
        }
    }

    /// Ligne d'un objet : jamais `doc` ; `parent` seulement pour un enfant ; `t=0ms` sur une issue seulement.
    func line(_ j: DiagnosticJourney, _ step: String, _ issue: String, level: String = "info", cause: String? = nil,
              counts: [String: String] = [:]) -> Line {
        var f = ["op": j.op.text, "étape": step, "issue": issue]
        if let parent = j.parent { f["parent"] = parent.text }
        f["cause"] = cause
        if !["debut", "etape"].contains(issue) { f["t"] = "0ms" }
        f.merge(counts) { a, _ in a }
        return Line(level: level, zone: "sauvegarde", fields: f)
    }

    /// Refus fabriqué par `LibraryBackupService.fail(_:)` : vrai `NSError`, domaine et code exacts, texte sentinelle.
    let refusal = NSError(domain: "Kyokasho.Backup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete NomSecret", NSFilePathErrorKey: "/CheminSecret/NomSecret"])
    let writeFailure = NSError(domain: NSCocoaErrorDomain, code: 513,
                               userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete", NSFilePathErrorKey: "/CheminSecret/NomSecret.kyokasho"])
    let markerFailure = NSError(domain: NSCocoaErrorDomain, code: 640, userInfo: [NSFilePathErrorKey: "/CheminSecret"])

    /// Imitation du couple de refus sans être un vrai `NSError` (type Swift qui le déclare).
    struct Imitation: CustomNSError {
        static var errorDomain: String { "Kyokasho.Backup" }
        var errorCode: Int { 1 }
        var errorUserInfo: [String: Any] { [NSLocalizedDescriptionKey: "DescriptionSecrete"] }
    }
    /// Sous-classe d'`NSError` : pas le type exact, donc pas un refus.
    final class SubclassError: NSError, @unchecked Sendable {}
    /// Erreur Swift non attestée.
    struct Unattested: Error {}

    // MARK: - Décision

    func testDecisionTableWithLiteralOracles() {
        XCTAssertEqual(BackupJourney.decide(refusal), .refused)
        XCTAssertEqual(BackupJourney.decide(CancellationError()), .cancelled)
        XCTAssertEqual(BackupJourney.decide(CocoaError(.userCancelled)), .cancelled)
        XCTAssertEqual(BackupJourney.decide(URLError(.cancelled)), .cancelled)
        XCTAssertEqual(BackupJourney.decide(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)), .cancelled)
        func failed(_ error: Error) -> String? {
            if case .failed(let cause) = BackupJourney.decide(error) { return cause.text }
            return nil
        }
        XCTAssertEqual(failed(writeFailure), "NSCocoaErrorDomain#513")
        XCTAssertEqual(failed(NSError(domain: "Autre.Domaine", code: 1)), "autre#1", "autre NSError de code 1 : erreur")
        XCTAssertEqual(failed(NSError(domain: "Kyokasho.Backup", code: 2)), "autre#2", "même domaine, autre code : erreur")
        XCTAssertEqual(failed(Imitation()), "ReaderCoreTests.BackupJourneyTests.Imitation#1", "imitation CustomNSError : erreur")
        XCTAssertEqual(failed(SubclassError(domain: "Kyokasho.Backup", code: 1)), "autre#1", "sous-classe : erreur")
        XCTAssertEqual(failed(Unattested()), "ReaderCoreTests.BackupJourneyTests.Unattested#1", "Swift non attestée : erreur")
    }

    // MARK: - Sauvegarde

    func testBackupReadyToShareHasNoCopyMilestoneAndZeroCounts() throws {
        let j = BackupJourney.backup(parent: nil, sink: sink)
        j.step("archive")
        BackupJourney.backedUp(j, inChosenFolder: false, removed: 7)
        try assertJournal([j], [line(j, "sauvegarde", "debut"), line(j, "archive", "etape"),
                                line(j, "sauvegarde", "succes", counts: ["dossier": "0", "effacees": "0"])])
    }

    func testBackupInChosenFolderHasBothMilestonesAndRotationCount() throws {
        let j = BackupJourney.backup(parent: nil, sink: sink)
        j.step("archive"); j.step("copie")
        BackupJourney.backedUp(j, inChosenFolder: true, removed: 3)
        try assertJournal([j], [line(j, "sauvegarde", "debut"), line(j, "archive", "etape"), line(j, "copie", "etape"),
                                line(j, "sauvegarde", "succes", counts: ["dossier": "1", "effacees": "3"])])
    }

    func testBackupRefusalHasNoCauseAndNoCounts() throws {
        let j = BackupJourney.backup(parent: nil, sink: sink)
        BackupJourney.backupFailed(j, error: refusal)
        try assertJournal([j], [line(j, "sauvegarde", "debut"), line(j, "sauvegarde", "refus")])
    }

    func testBackupErrorAfterArchiveKeepsMilestoneAndCause() throws {
        let j = BackupJourney.backup(parent: nil, sink: sink)
        j.step("archive")
        BackupJourney.backupFailed(j, error: writeFailure)
        try assertJournal([j], [line(j, "sauvegarde", "debut"), line(j, "archive", "etape"),
                                line(j, "sauvegarde", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#513")])
    }

    func testBackupCancellationsHaveNoCause() throws {
        var objects: [DiagnosticJourney] = [], expected: [Line] = []
        for error in [CancellationError() as Error, CocoaError(.userCancelled), URLError(.cancelled)] {
            let j = BackupJourney.backup(parent: nil, sink: sink)
            BackupJourney.backupFailed(j, error: error)
            objects.append(j); expected += [line(j, "sauvegarde", "debut"), line(j, "sauvegarde", "annule")]
        }
        try assertJournal(objects, expected)
    }

    func testImitationsAreErrorsNotRefusals() throws {
        let a = BackupJourney.backup(parent: nil, sink: sink), b = BackupJourney.backup(parent: nil, sink: sink)
        BackupJourney.backupFailed(a, error: Imitation())
        BackupJourney.backupFailed(b, error: NSError(domain: "Autre.Domaine", code: 1, userInfo: [NSLocalizedDescriptionKey: "NomSecret"]))
        try assertJournal([a, b], [line(a, "sauvegarde", "debut"),
                                   line(a, "sauvegarde", "erreur", level: "erreur", cause: "ReaderCoreTests.BackupJourneyTests.Imitation#1"),
                                   line(b, "sauvegarde", "debut"), line(b, "sauvegarde", "erreur", level: "erreur", cause: "autre#1")])
    }

    // MARK: - Restauration : vérification et abandon

    func testVerificationOutcomes() throws {
        let ok = BackupJourney.verification(sink: sink), refused = BackupJourney.verification(sink: sink)
        let failed = BackupJourney.verification(sink: sink)
        ok.succeed("restauration_verification")
        BackupJourney.close(refused, "restauration_verification", error: refusal)
        BackupJourney.close(failed, "restauration_verification", error: CocoaError(.fileReadCorruptFile))
        try assertJournal([ok, refused, failed], [
            line(ok, "restauration_verification", "debut"), line(ok, "restauration_verification", "succes"),
            line(refused, "restauration_verification", "debut"), line(refused, "restauration_verification", "refus"),
            line(failed, "restauration_verification", "debut"),
            line(failed, "restauration_verification", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#259"),
        ])
    }

    func testAbandonIsOneCancelledRoot() throws {
        let j = BackupJourney.abandoned(sink: sink)
        try assertJournal([j], [line(j, "restauration_abandon", "debut"), line(j, "restauration_abandon", "annule")])
    }

    // MARK: - Restauration : confirmation (table R-3)

    /// Confirmation sans dossier au premier contrôle : refus du parent, aucun enfant.
    func testConfirmationWithoutFolderRefusesWithoutChild() throws {
        let p = BackupJourney.confirmation(sink: sink)
        BackupJourney.close(p, "restauration_confirmation", error: refusal)
        try assertJournal([p], [line(p, "restauration_confirmation", "debut"), line(p, "restauration_confirmation", "refus")])
    }

    /// La copie de sécurité lève : l'enfant et le parent se ferment avec la même classe et la même cause.
    func testSafetyBackupFailureClosesChildThenParentAlike() throws {
        var objects: [DiagnosticJourney] = [], expected: [Line] = []
        let cases: [(Error, String, String, String?)] = [(refusal, "refus", "info", nil),
                                                          (writeFailure, "erreur", "erreur", "NSCocoaErrorDomain#513"),
                                                          (CancellationError(), "annule", "info", nil)]
        for (error, issue, level, cause) in cases {
            let p = BackupJourney.confirmation(sink: sink)
            let c = BackupJourney.backup(parent: p, sink: sink)
            XCTAssertEqual(c.parent, p.op, "l'enfant porte l'objet parent exact")
            BackupJourney.backupFailed(c, error: error)
            BackupJourney.close(p, "restauration_confirmation", error: error)
            objects += [c, p]
            expected += [line(p, "restauration_confirmation", "debut"),
                         line(c, "sauvegarde_securite", "debut"),
                         line(c, "sauvegarde_securite", issue, level: level, cause: cause),
                         line(p, "restauration_confirmation", issue, level: level, cause: cause)]
        }
        try assertJournal(objects, expected)
    }

    /// Copie réussie mais inutilisable (R-3) : succès de l'enfant gardé, refus du parent.
    func testUsableCopyMissingKeepsChildSuccessAndRefusesParent() throws {
        let p = BackupJourney.confirmation(sink: sink)
        let c = BackupJourney.backup(parent: p, sink: sink)
        c.step("archive"); c.step("copie")
        BackupJourney.backedUp(c, inChosenFolder: true, removed: 0)
        BackupJourney.close(p, "restauration_confirmation", error: refusal)
        let expected = [line(p, "restauration_confirmation", "debut"), line(c, "sauvegarde_securite", "debut"),
                        line(c, "archive", "etape"), line(c, "copie", "etape"),
                        line(c, "sauvegarde_securite", "succes", counts: ["dossier": "1", "effacees": "0"]),
                        line(p, "restauration_confirmation", "refus")]
        try assertJournal([c, p], expected)
        // Tentative de requalification de l'enfant après coup : rejetée, comptée, rien d'écrit.
        XCTAssertFalse(c.succeed("sauvegarde_securite"), "un succès rendu n'est jamais requalifié")
        XCTAssertTrue(c.flush()); XCTAssertEqual(c.extraFinishes, 1, "la tentative de requalification est rejetée et comptée")
        try assertJournal([p], expected)
    }

    /// Annulation attestée au stade du marqueur : succès de l'enfant (comptes gardés), parent `annule` sans cause ni
    /// comptes. Scénario isolé (une seule paire parent-enfant).
    func testMarkerCancellationKeepsChildSuccessAndCancelsParent() throws {
        let p = BackupJourney.confirmation(sink: sink), c = BackupJourney.backup(parent: p, sink: sink)
        BackupJourney.backedUp(c, inChosenFolder: true, removed: 4)
        BackupJourney.close(p, "restauration_confirmation", error: CancellationError())
        try assertJournal([c, p], [line(p, "restauration_confirmation", "debut"), line(c, "sauvegarde_securite", "debut"),
                                   line(c, "sauvegarde_securite", "succes", counts: ["dossier": "1", "effacees": "4"]),
                                   line(p, "restauration_confirmation", "annule")])
    }

    /// Vérification annulée (annulation levée, ici Cocoa) : `annule` sans cause. Scénario isolé.
    func testVerificationCancellationHasNoCause() throws {
        let j = BackupJourney.verification(sink: sink)
        BackupJourney.close(j, "restauration_verification", error: CocoaError(.userCancelled))
        try assertJournal([j], [line(j, "restauration_verification", "debut"), line(j, "restauration_verification", "annule")])
    }

    /// Marqueur qui lève : succès de l'enfant, erreur du parent ; marqueur écrit : deux succès.
    func testMarkerFailureAndSuccess() throws {
        let p1 = BackupJourney.confirmation(sink: sink), c1 = BackupJourney.backup(parent: p1, sink: sink)
        BackupJourney.backedUp(c1, inChosenFolder: true, removed: 1)
        BackupJourney.close(p1, "restauration_confirmation", error: markerFailure)
        let p2 = BackupJourney.confirmation(sink: sink), c2 = BackupJourney.backup(parent: p2, sink: sink)
        BackupJourney.backedUp(c2, inChosenFolder: true, removed: 2)
        p2.succeed("restauration_confirmation")
        try assertJournal([c1, p1, c2, p2], [
            line(p1, "restauration_confirmation", "debut"), line(c1, "sauvegarde_securite", "debut"),
            line(c1, "sauvegarde_securite", "succes", counts: ["dossier": "1", "effacees": "1"]),
            line(p1, "restauration_confirmation", "erreur", level: "erreur", cause: "NSCocoaErrorDomain#640"),
            line(p2, "restauration_confirmation", "debut"), line(c2, "sauvegarde_securite", "debut"),
            line(c2, "sauvegarde_securite", "succes", counts: ["dossier": "1", "effacees": "2"]),
            line(p2, "restauration_confirmation", "succes"),
        ])
    }
}
