// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
@testable import DictionaryKit
import GRDB
import XCTest
import ZIPFoundation

/// E4 lot L6 (`E4-L6-CONTRAT.md`) : la **même** fonction que l'app (`DictionaryOperations.importFile`) sur un vrai zip et
/// une vraie base jetables, vrai parcours, vrai centre relié à un vrai journal jetable, relu octet pour octet.
final class DictionaryInstallJourneyTests: XCTestCase {
    /// Récepteur : état synchronisé, indépendant de la survie du cas de test (la remise est asynchrone).
    private final class Journal: @unchecked Sendable {
        let store: DiagnosticStore
        private let lock = NSLock(); private var failed = 0
        init(_ store: DiagnosticStore) { self.store = store }
        var failures: Int { lock.withLock { failed } }
        func append(_ e: DiagnosticEvent) {
            lock.withLock {
                let line = DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
                if !store.appendJournal(line + "\n") { failed += 1 }
            }
        }
    }

    private var root: URL!
    private var db: DictionaryDatabase!
    private var journal: Journal!
    private var center: DiagnosticCenter!
    private var made: [DiagnosticJourney] = []
    private let title = "TitreSecret"
    private let sentinels = ["TitreSecret", "FichierSecret", "DescriptionSecrete", "食べる", "たべる", ".zip", "/"]

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("l6-" + UUID().uuidString)
        let folder = root.appendingPathComponent("journal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        db = try DictionaryDatabase.open(directory: root.appendingPathComponent("Dictionaries"))
        journal = Journal(DiagnosticStore(folder: folder))
        XCTAssertEqual(journal.store.migrate(storedRevision: 0) { _ in }, .ready)
        center = DiagnosticCenter()
        _ = center.install(sink: { [journal = journal!] in journal.append($0) }, salt: 1)
        center.setDetailed(true)
        made = []
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: - Aides

    private func make(_ step: StaticString) -> DiagnosticJourney {
        let center = self.center!
        let j = DiagnosticJourney(.dictionnaire, step, report: { e, l in center.emit(l, e) }, wants: { center.wants($0) },
                                  now: { 0 }, memory: { nil })
        made.append(j)
        return j
    }

    private func zip(revision: String = "1") throws -> URL {
        let file = root.appendingPathComponent("FichierSecret-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: try FakeDictionary.make(title: title, revision: revision), to: file)
        return file
    }

    @discardableResult
    private func install(_ url: URL, step: StaticString = "dictionnaire_import",
                         progress: (DictionaryImporter.Progress) -> Void = { _ in }) throws -> DictionaryInfo {
        try DictionaryOperations.importFile(url, into: db, step: step, make: make, progress: progress)
    }

    private func caught(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) throws -> Error {
        do { try body() } catch { return error }
        XCTFail("erreur attendue", file: file, line: line)
        throw CancellationError()
    }

    /// `expected` : toutes les lignes du journal, dans l'ordre (`#n` = `op` de la n-ième racine).
    private func assertJournal(roots: Int, _ expected: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(made.count, roots, "nombre de racines", file: file, line: line)
        for (i, j) in made.enumerated() {
            guard j.flush() else { return XCTFail("remise de la racine \(i) non finie", file: file, line: line) }
            XCTAssertNil(j.parent, file: file, line: line)
            XCTAssertTrue(j.isClosed, "issue réservée (racine \(i))", file: file, line: line)
            XCTAssertEqual(j.extraFinishes, 0, "fin en trop (racine \(i))", file: file, line: line)
        }
        XCTAssertEqual(journal.failures, 0, "écritures du journal", file: file, line: line)
        let data = try journal.store.shareable().map { try Data(contentsOf: $0) }.reduce(Data(), +)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8), file: file, line: line)
        XCTAssertEqual(sentinels.filter { text.contains($0) }, [], "sentinelles écrites", file: file, line: line)
        let want = expected.map { raw in
            made.enumerated().reduce("1970-01-01T00:00:00.000Z " + raw) {
                $0.replacingOccurrences(of: "op=#\($1.offset) ", with: "op=\($1.element.op.text) ")
            } + "\n"
        }.joined()
        XCTAssertTrue(data == Data(want.utf8), "journal ≠ attendu. Relu :\n\(text)Attendu :\n\(want)", file: file, line: line)
    }

    // MARK: - Scénarios

    /// Installation puis nouvelle version du même titre : une racine chacune, ouverte avant l'import, un seul dictionnaire.
    func testInstallThenReplace() throws {
        var openAtProgress: [Bool] = []
        let first = try install(try zip()) { _ in openAtProgress.append(self.made.count == 1 && !self.made[0].isClosed) }
        XCTAssertFalse(openAtProgress.isEmpty)
        XCTAssertFalse(openAtProgress.contains(false), "racine ouverte avant l'import, fermée après lui")
        XCTAssertEqual(try db.dictionaries().map { [$0.id, Int64($0.termCount)] }, [[first.id, Int64(first.termCount)]])
        XCTAssertGreaterThan(first.termCount, 0)
        XCTAssertTrue(made[0].flush())
        XCTAssertEqual(try install(try zip(revision: "2"), step: "dictionnaire_fourni").revision, "2")
        XCTAssertEqual(try db.dictionaries().map(\.revision), ["2"])
        try assertJournal(roots: 2, [
            "[info] [dictionnaire] op=#0 étape=dictionnaire_import issue=debut",
            "[info] [dictionnaire] op=#0 étape=dictionnaire_import issue=succes t=0ms",
            "[info] [dictionnaire] op=#1 étape=dictionnaire_fourni issue=debut",
            "[info] [dictionnaire] op=#1 étape=dictionnaire_fourni issue=succes t=0ms",
        ])
    }

    /// « Annuler » pendant l'import : `annule` sans cause, même erreur que l'importeur, rien d'installé.
    func testCancelledImportIsNotAnError() async throws {
        let file = try zip()
        let error: Error? = await Task {
            do {
                try self.install(file) { _ in withUnsafeCurrentTask { $0?.cancel() } }
                return nil
            } catch { return error }
        }.value
        XCTAssertEqual(error as? DictionaryImporter.ImportError, .cancelled)
        XCTAssertEqual(try db.dictionaries(), [], "l'importeur a retiré ce qu'il avait commencé")
        try assertJournal(roots: 1, ["[info] [dictionnaire] op=#0 étape=dictionnaire_import issue=debut",
                                     "[info] [dictionnaire] op=#0 étape=dictionnaire_import issue=annule t=0ms"])
    }

    /// Zip sans `index.json` : cause de l'importeur, même erreur relancée.
    func testNotADictionary() throws {
        let file = root.appendingPathComponent("FichierSecret.zip")
        let archive = try Archive(url: file, accessMode: .create)
        try archive.addEntry(with: "TitreSecret.txt", type: .file, uncompressedSize: Int64(1)) { _, _ in Data("a".utf8) }
        XCTAssertEqual(try caught { try install(file) } as? DictionaryImporter.ImportError, .notADictionary)
        let code = (DictionaryImporter.ImportError.notADictionary as NSError).code
        try assertJournal(roots: 1, [
            "[info] [dictionnaire] op=#0 étape=dictionnaire_import issue=debut",
            "[erreur] [dictionnaire] op=#0 étape=dictionnaire_import issue=erreur cause=DictionaryKit.DictionaryImporter.ImportError#\(code) t=0ms",
        ])
    }

    /// Écriture refusée par SQLite : même panne que l'appel direct, aucun texte d'erreur au journal, rien d'installé ; en
    /// mode normal, seule l'`erreur` est écrite.
    func testRefusedWriteInNormalMode() throws {
        center.setDetailed(false)
        try db.writer.write { try $0.execute(sql: "CREATE TRIGGER refus BEFORE INSERT ON term BEGIN SELECT RAISE(ABORT, 'DescriptionSecrete'); END") }
        let file = try zip()
        let direct = try XCTUnwrap(try caught { try DictionaryImporter(database: db).importDictionary(at: file) } as? DatabaseError)
        let error = try XCTUnwrap(try caught { try install(file) } as? DatabaseError)
        XCTAssertEqual(error.extendedResultCode, direct.extendedResultCode)
        XCTAssertEqual(error.message, direct.message)
        XCTAssertEqual(try db.dictionaries(), [])
        try assertJournal(roots: 1, [
            "[erreur] [dictionnaire] op=#0 étape=dictionnaire_import issue=erreur cause=GRDB.DatabaseError#1811 t=0ms",
        ])
    }
}
