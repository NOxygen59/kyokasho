// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
@testable import ReaderCore
import XCTest

/// Enregistreur et compteurs sûrs entre fils (les fermetures d'instance sont `@Sendable`).
final class DiagnosticsProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [DiagnosticEvent] = []
    private var passes: [String] = []
    var events: [DiagnosticEvent] { lock.withLock { recorded } }
    func record(_ event: DiagnosticEvent) { lock.withLock { recorded.append(event) } }
    func pass(_ point: String) { lock.withLock { passes.append(point) } }
    func count(_ point: String) -> Int { lock.withLock { passes.filter { $0 == point }.count } }
    func reset() { lock.withLock { recorded.removeAll() } }
}

/// PLAN-DIAG-001 E3 tranche 3 (inventaire `E3-T3-INVENTAIRE-IMPORT-v2.md`) : chaque repli de `DocumentImporter` et de
/// `DocumentStorage` garde son effet, émet un événement complet sur une vraie erreur et se tait sur une absence normale.
final class DocumentImporterDiagnosticsTests: XCTestCase {
    var root: URL!
    var probe: DiagnosticsProbe!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kyokasho-import-diag-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        probe = DiagnosticsProbe()
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func cocoa(_ code: Int) -> NSError { NSError(domain: NSCocoaErrorDomain, code: code) }

    /// Point d'injection : compte chaque passage ; `action` s'applique au point visé (panne ou situation réelle).
    func fault(_ point: String, _ action: @escaping @Sendable () throws -> Void = {}) -> ImportDiagnostics.Fault {
        { [probe] name in
            probe!.pass(name)
            if name == point { try action() }
        }
    }

    func storage(_ dir: URL, fault: ImportDiagnostics.Fault? = nil, filter: DiagnosticOnceFilter = DiagnosticOnceFilter()) -> DocumentStorage {
        DocumentStorage(root: dir, fault: fault, report: { [probe] in probe!.record($0) }, filter: filter)
    }

    func importer(_ store: DocumentStorage, fault: ImportDiagnostics.Fault? = nil) throws -> DocumentImporter {
        DocumentImporter(storage: store, database: try AppDatabase.inMemory(), fault: fault, report: { [probe] in probe!.record($0) })
    }

    func restrict(_ url: URL, _ mode: mode_t, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, mode), 0, "droits retirés", file: file, line: line)
        addTeardownBlock {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            XCTAssertEqual(chmod(url.path, 0o755), 0, "droits rétablis", file: file, line: line)
        }
    }
    func restore(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(chmod(url.path, 0o755), 0, "droits rétablis", file: file, line: line)
    }

    func thrown(_ body: () throws -> Any?) -> Error? {
        do { _ = try body(); return nil } catch { return error }
    }

    func assertFallback(_ event: DiagnosticEvent?, _ step: String, zone: DiagnosticZone, cause: DiagnosticCause,
                        ref documentId: String?, file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, zone, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertEqual(event.ref, documentId.map { DiagnosticCenter.shared.ref($0) }, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
    }

    /// Relevé Foundation isolé sur les appels exacts de la tranche.
    func testFoundationCodesForTheImportAPIs() throws {
        let locked = root.appendingPathComponent("verrou")
        let inside = locked.appendingPathComponent("f")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: inside)
        let missing = root.appendingPathComponent("absent")
        func observe(_ body: () throws -> Any?) -> String? {
            thrown(body).map { let ns = $0 as NSError; return "\(ns.domain) \(ns.code) \(DiagnosticFileError.isMissing($0) ? "absent" : "panne")" }
        }
        let fm = FileManager.default
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: missing, includingPropertiesForKeys: nil) }, "\(NSCocoaErrorDomain) 260 absent")
        XCTAssertEqual(observe { try fm.removeItem(at: missing) }, "\(NSCocoaErrorDomain) 4 absent")
        XCTAssertEqual(observe { try fm.attributesOfItem(atPath: missing.path) }, "\(NSCocoaErrorDomain) 260 absent")
        restrict(locked, 0)
        XCTAssertEqual(observe { try fm.contentsOfDirectory(at: locked, includingPropertiesForKeys: nil) }, "\(NSCocoaErrorDomain) 257 panne")
        XCTAssertEqual(observe { try fm.removeItem(at: inside) }, "\(NSCocoaErrorDomain) 513 panne")
        XCTAssertEqual(observe { try fm.attributesOfItem(atPath: inside.path) }, "\(NSCocoaErrorDomain) 257 panne")
        restore(locked)
    }

    // MARK: - Site 1 : retrait du PDF

    func testSite1RemovalFailureKeepsThePDF() throws {
        let store = storage(root.appendingPathComponent("docs"), fault: fault("aucun"))
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let pdf = store.url(for: "doc-a")
        try Data("pdf a".utf8).write(to: pdf)
        restrict(store.root, 0o500)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.removeItem(at: pdf) }))
        store.remove(documentId: "doc-a")
        XCTAssertEqual(probe.count("stockage.retrait"), 1)
        restore(store.root)
        XCTAssertEqual(try Data(contentsOf: pdf), Data("pdf a".utf8), "PDF gardé octet pour octet")
        XCTAssertEqual(probe.events.count, 1)
        assertFallback(probe.events.first, "stockage_pdf_non_efface", zone: .bibliotheque, cause: expected, ref: "doc-a")
        // Succès puis absence : retiré, puis silence (passage compté).
        probe.reset()
        store.remove(documentId: "doc-a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: pdf.path))
        store.remove(documentId: "doc-a")
        XCTAssertEqual(probe.count("stockage.retrait"), 3)
        XCTAssertTrue(probe.events.isEmpty)
    }

    func testSite1DeleteKeepsTheDatabaseChangeWhenTheRemovalFails() throws {
        let store = storage(root.appendingPathComponent("docs"), fault: fault("stockage.retrait") { throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError) })
        let imp = try importer(store)
        let doc = try imp.importFile(at: try makePDF(pages: 1, marker: "suppr")).document
        try imp.delete(documentId: doc.id)
        XCTAssertNil(try imp.database.document(id: doc.id), "la base est modifiée, le succès n'est pas annulé")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: doc.id).path), "PDF gardé")
        assertFallback(probe.events.first, "stockage_pdf_non_efface", zone: .bibliotheque,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError), ref: doc.id)
    }

    // MARK: - Sites 2 à 4 : temporaires abandonnés

    func makeTemporaries(_ dir: URL, old: Int, ext: String = "partial") throws -> [URL] {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return try (0..<old).map { _ in
            let url = dir.appendingPathComponent(UUID().uuidString + "." + ext)
            try Data("t".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: url.path)
            return url
        }
    }

    func testSite2ListingMissingIsSilentUnreadableEmits() throws {
        let missing = storage(root.appendingPathComponent("absent"), fault: fault("aucun"))
        XCTAssertEqual(missing.removeAbandonedTemporaries(), 0)
        XCTAssertEqual(probe.count("import.temporaires_liste"), 1)
        XCTAssertTrue(probe.events.isEmpty, "racine absente : silence")
        let dir = root.appendingPathComponent("docs")
        let temps = try makeTemporaries(dir, old: 1)
        let store = storage(dir, fault: fault("aucun"))
        restrict(dir, 0)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) }))
        XCTAssertEqual(store.removeAbandonedTemporaries(), 0)
        restore(dir)
        XCTAssertEqual(probe.count("import.temporaire_attributs"), 0, "panne de liste : pas de passage dans la boucle")
        XCTAssertTrue(temps.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertEqual(probe.events.count, 1)
        assertFallback(probe.events.first, "import_temporaires_liste", zone: .importation, cause: expected, ref: nil)
    }

    func testSite2EmptyRootIsNotAbsent() throws {
        let dir = root.appendingPathComponent("vide")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertEqual(storage(dir, fault: fault("aucun")).removeAbandonedTemporaries(), 0)
        XCTAssertEqual(probe.count("import.temporaires_liste"), 1)
        XCTAssertTrue(probe.events.isEmpty)
    }

    func testSite3AttributeFailureSkipsTheFileAndIsCapped() throws {
        let dir = root.appendingPathComponent("docs")
        let temps = try makeTemporaries(dir, old: 2)
        let filter = DiagnosticOnceFilter()
        let failing = storage(dir, fault: fault("import.temporaire_attributs") { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError) }, filter: filter)
        XCTAssertEqual(failing.removeAbandonedTemporaries(), 0)
        XCTAssertEqual(failing.removeAbandonedTemporaries(), 0)
        XCTAssertEqual(probe.count("import.temporaire_attributs"), 4)
        XCTAssertTrue(temps.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "fichiers sautés")
        XCTAssertEqual(probe.events.count, 1, "deux fichiers, deux appels, même cause : une émission")
        assertFallback(probe.events.first, "import_temporaire_attributs", zone: .importation,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError), ref: nil)
        let other = storage(dir, fault: fault("import.temporaire_attributs") { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError) }, filter: filter)
        _ = other.removeAbandonedTemporaries()
        XCTAssertEqual(probe.events.count, 2, "cause distincte : émission")
        filter.reset()
        _ = failing.removeAbandonedTemporaries()
        XCTAssertEqual(probe.events.count, 3, "lancement neuf : réémission")
        // Réparation sans remise à zéro : nettoyage normal, silence.
        let repaired = storage(dir, fault: fault("aucun"), filter: filter)
        XCTAssertEqual(repaired.removeAbandonedTemporaries(), 2)
        XCTAssertEqual(probe.events.count, 3)
    }

    func testSite4RemovalFailureKeepsFilesAndIsCapped() throws {
        let dir = root.appendingPathComponent("docs")
        let temps = try makeTemporaries(dir, old: 2)
        let recent = dir.appendingPathComponent(UUID().uuidString + ".partial")
        try Data("récent".utf8).write(to: recent)
        let pdf = dir.appendingPathComponent("abc.pdf")
        try Data("pdf".utf8).write(to: pdf)
        let foreign = dir.appendingPathComponent("notes.partial")
        try Data("étranger".utf8).write(to: foreign)
        let filter = DiagnosticOnceFilter()
        let store = storage(dir, fault: fault("aucun"), filter: filter)
        restrict(dir, 0o500)
        let twin = root.appendingPathComponent("jumeau")
        try FileManager.default.createDirectory(at: twin, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: twin.appendingPathComponent("f"))
        restrict(twin, 0o500)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.removeItem(at: twin.appendingPathComponent("f")) }))
        restore(twin)
        XCTAssertEqual(store.removeAbandonedTemporaries(), 0, "seuls les vrais retraits comptent")
        XCTAssertEqual(store.removeAbandonedTemporaries(), 0)
        restore(dir)
        XCTAssertEqual(probe.count("import.temporaire_retrait"), 4)
        XCTAssertTrue((temps + [recent, pdf, foreign]).allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertEqual(probe.events.count, 1, "deux fichiers, deux appels : une émission")
        assertFallback(probe.events.first, "import_temporaire_non_efface", zone: .importation, cause: expected, ref: nil)
        // Réparation sans remise à zéro : les deux anciens partent, le récent, le PDF et le nom étranger restent.
        XCTAssertEqual(store.removeAbandonedTemporaries(), 2)
        XCTAssertTrue([recent, pdf, foreign].allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertEqual(probe.events.count, 1)
    }

    func testSite4FileVanishingBeforeRemovalIsSilent() throws {
        let dir = root.appendingPathComponent("docs")
        let temps = try makeTemporaries(dir, old: 1)
        let target = temps[0]
        let store = storage(dir, fault: fault("import.temporaire_retrait") { try FileManager.default.removeItem(at: target) })
        XCTAssertEqual(store.removeAbandonedTemporaries(), 0)
        XCTAssertEqual(probe.count("import.temporaire_retrait"), 1)
        XCTAssertTrue(probe.events.isEmpty, "disparu entre la liste et le retrait : silence")
    }

    func testSite3And4SameCauseDoNotSuppressEachOther() throws {
        let dir = root.appendingPathComponent("docs")
        _ = try makeTemporaries(dir, old: 1)
        let filter = DiagnosticOnceFilter()
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
        _ = storage(dir, fault: fault("import.temporaire_attributs") { throw error }, filter: filter).removeAbandonedTemporaries()
        _ = storage(dir, fault: fault("import.temporaire_retrait") { throw error }, filter: filter).removeAbandonedTemporaries()
        XCTAssertEqual(probe.events.map { $0.step.description }, ["import_temporaire_attributs", "import_temporaire_non_efface"])
    }

    // MARK: - Sites 6 et 7 : taille d'un fichier

    func testSite7FileSizePaths() throws {
        let url = root.appendingPathComponent("f.pdf")
        var secondCalls = 0
        let report: ImportDiagnostics.Report = { [probe] in probe!.record($0) }
        // Première voie positive : la seconde n'est jamais appelée.
        XCTAssertEqual(DocumentImporter.fileSize(of: url, firstValue: { _ in 42 }, attributes: { _ in secondCalls += 1; return [:] }, report: report), 42)
        XCTAssertEqual(secondCalls, 0)
        // Première voie indisponible, attributs valides : taille exacte, silence.
        XCTAssertEqual(DocumentImporter.fileSize(of: url, firstValue: { _ in throw self.cocoa(NSFileReadUnknownError) },
                                                 attributes: { _ in secondCalls += 1; return [.size: NSNumber(value: 7)] }, report: report), 7)
        // Taille non numérique sans exception : 0, silence.
        XCTAssertEqual(DocumentImporter.fileSize(of: url, firstValue: { _ in nil }, attributes: { _ in secondCalls += 1; return [.size: "7"] }, report: report), 0)
        // Seconde voie absente (vrai appel sur un fichier absent) : 0, silence.
        XCTAssertEqual(DocumentImporter.fileSize(of: url, firstValue: { _ in nil },
                                                 attributes: { secondCalls += 1; return try FileManager.default.attributesOfItem(atPath: $0) }, report: report), 0)
        XCTAssertEqual(secondCalls, 3)
        XCTAssertTrue(probe.events.isEmpty)
        // Seconde voie en vraie panne : 0 et un événement.
        let locked = root.appendingPathComponent("verrou")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let inside = locked.appendingPathComponent("f.pdf")
        try Data("x".utf8).write(to: inside)
        restrict(locked, 0)
        let expected = DiagnosticCause.from(try XCTUnwrap(thrown { try FileManager.default.attributesOfItem(atPath: inside.path) }))
        XCTAssertEqual(DocumentImporter.fileSize(of: inside, firstValue: { _ in nil },
                                                 attributes: { try FileManager.default.attributesOfItem(atPath: $0) }, report: report), 0)
        restore(locked)
        XCTAssertEqual(probe.events.count, 1)
        assertFallback(probe.events.first, "taille_fichier_lecture", zone: .importation, cause: expected, ref: nil)
    }

    func testSite7PublicEntryStillReadsARealFile() throws {
        let url = root.appendingPathComponent("f.pdf")
        try Data(repeating: 1, count: 1234).write(to: url)
        XCTAssertEqual(DocumentImporter.fileSize(of: url), 1234)
    }

    // MARK: - Sites 8 à 10

    func testSite8TitleReadFailureImportsWithoutSuffix() throws {
        let nominal = try importer(storage(root.appendingPathComponent("nominal")))
        _ = try nominal.importFile(at: try makePDF(pages: 1, marker: "t1"), displayName: "Cours.pdf")
        let second = try nominal.importFile(at: try makePDF(pages: 1, marker: "t2"), displayName: "Cours.pdf").document
        XCTAssertEqual(second.title, "Cours (2)", "nominal : suffixe")
        XCTAssertTrue(probe.events.isEmpty)

        let failing = try importer(storage(root.appendingPathComponent("panne")),
                                   fault: fault("import.titres") { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError) })
        let a = try failing.importFile(at: try makePDF(pages: 1, marker: "p1"), displayName: "Cours.pdf").document
        probe.reset()
        let b = try failing.importFile(at: try makePDF(pages: 1, marker: "p2"), displayName: "Cours.pdf").document
        XCTAssertEqual(b.title, "Cours", "panne : repli d'origine, aucun titre pris")
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(try failing.database.allDocuments().count, 2, "rien d'écrasé")
        XCTAssertEqual(probe.count("import.titres"), 2)
        assertFallback(probe.events.first, "import_titres_lecture_base", zone: .importation,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError), ref: b.id)
    }

    func testSite9DestinationSizeFailureStoresZero() throws {
        let store = storage(root.appendingPathComponent("docs"))
        let failing = try importer(store, fault: fault("import.taille") { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError) })
        let pdf = try makePDF(pages: 2, marker: "taille")
        let doc = try failing.importFile(at: pdf).document
        XCTAssertEqual(try failing.database.document(id: doc.id)?.fileSize, 0, "repli d'origine relu en base")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: doc.id).path), "copie présente")
        assertFallback(probe.events.first, "import_taille_lecture", zone: .importation,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError), ref: doc.id)
        probe.reset()
        let nominal = try importer(storage(root.appendingPathComponent("nominal")), fault: fault("aucun"))
        let ok = try nominal.importFile(at: pdf).document
        XCTAssertEqual(probe.count("import.taille"), 2, "un passage par importeur (même sonde)")
        XCTAssertEqual(ok.fileSize, Int64(try Data(contentsOf: pdf).count))
        XCTAssertTrue(probe.events.isEmpty)
    }

    func testSite10ReplacementSizeFailureStoresZeroAndKeepsTheReplacement() throws {
        let store = storage(root.appendingPathComponent("docs"))
        let imp = try importer(store, fault: fault("remplacement.taille") { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError) })
        let v1 = try imp.importFile(at: try makePDF(pages: 3, marker: "v1")).document
        try imp.database.save(PageComment(documentId: v1.id, pageIndex: 1, body: "garde-moi"))
        try imp.database.updateReadingPosition(documentId: v1.id, pageIndex: 1)
        probe.reset()
        let v2 = try imp.replace(documentId: v1.id, withFileAt: try makePDF(pages: 2, marker: "v2"))
        XCTAssertEqual(try imp.database.document(id: v2.id)?.fileSize, 0)
        XCTAssertNil(try imp.database.document(id: v1.id), "bascule faite")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: v2.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: v1.id).path), "ancien PDF retiré normalement")
        XCTAssertEqual(try imp.database.comments(documentId: v2.id).first?.body, "garde-moi")
        XCTAssertEqual(v2.lastPageIndex, 1)
        XCTAssertEqual(probe.events.count, 1)
        assertFallback(probe.events.first, "remplacement_taille_lecture", zone: .importation,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError), ref: v2.id)
    }

    /// Sites 9-10 : le PDF de destination vient d'être copié (ou existait) ; même « introuvable », c'est un repli.
    func testSites9And10MissingDestinationIsStillAFallback() throws {
        let missing = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        let imp = try importer(storage(root.appendingPathComponent("docs")), fault: fault("import.taille") { throw missing })
        let doc = try imp.importFile(at: try makePDF(pages: 1, marker: "absent9")).document
        assertFallback(probe.events.first, "import_taille_lecture", zone: .importation,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError), ref: doc.id)
        probe.reset()
        let rep = try importer(storage(root.appendingPathComponent("docs2")), fault: fault("remplacement.taille") { throw missing })
        let v1 = try rep.importFile(at: try makePDF(pages: 2, marker: "absent10a")).document
        let v2 = try rep.replace(documentId: v1.id, withFileAt: try makePDF(pages: 1, marker: "absent10b"))
        XCTAssertEqual(probe.events.count, 1)
        assertFallback(probe.events.first, "remplacement_taille_lecture", zone: .importation,
                       cause: .systeme(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError), ref: v2.id)
    }

    func testSites9And10EarlyReturnsNeverReachTheSize() throws {
        let imp = try importer(storage(root.appendingPathComponent("docs")), fault: fault("aucun"))
        let pdf = try makePDF(pages: 1, marker: "dup")
        let first = try imp.importFile(at: pdf).document
        XCTAssertEqual(probe.count("import.taille"), 1)
        _ = try imp.importFile(at: pdf) // doublon : retour anticipé
        XCTAssertEqual(probe.count("import.taille"), 1)
        _ = try imp.replace(documentId: first.id, withFileAt: pdf) // même empreinte : retour anticipé
        XCTAssertEqual(probe.count("remplacement.taille"), 0)
        XCTAssertTrue(probe.events.isEmpty)
    }

    // MARK: - Confidentialité

    func testRenderedLinesCarryNoNameNorRawIdentifier() throws {
        let sentinel = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError, userInfo: [
            NSLocalizedDescriptionKey: "Titre-sentinelle.pdf", NSFilePathErrorKey: "/private/dossier-sentinelle/Titre-sentinelle.pdf",
        ])
        let store = storage(root.appendingPathComponent("docs"), fault: fault("stockage.retrait") { throw sentinel })
        store.remove(documentId: "identifiant-sentinelle")
        let withRef = DiagnosticLine.event(try XCTUnwrap(probe.events.first), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(withRef.contains("[erreur] [bibliotheque] étape=stockage_pdf_non_efface issue=repli cause=\(NSCocoaErrorDomain)#\(NSFileWriteNoPermissionError) doc=\(DiagnosticCenter.shared.ref("identifiant-sentinelle").text)"), withRef)
        for leak in ["sentinelle", "Titre", "/private", "identifiant"] { XCTAssertFalse(withRef.contains(leak), withRef) }
        probe.reset()
        _ = storage(root.appendingPathComponent("absent2"), fault: fault("import.temporaires_liste") { throw sentinel }).removeAbandonedTemporaries()
        let withoutRef = DiagnosticLine.event(try XCTUnwrap(probe.events.first), at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(withoutRef.contains("[erreur] [import] étape=import_temporaires_liste"), withoutRef)
        XCTAssertFalse(withoutRef.contains("doc="), withoutRef)
        for leak in ["sentinelle", "Titre", "/private"] { XCTAssertFalse(withoutRef.contains(leak), withoutRef) }
    }
}
