// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
@testable import DiagnosticKit
import ImageIO
@testable import ReaderCore
import UniformTypeIdentifiers
import XCTest
import ZIPFoundation

/// E4 option A, étape A2 (AV-DIAG-012, inventaire `E4-A2-INVENTAIRE-IMPORT.md`) : la boucle d'import réelle, déplacée
/// d'`AppModel`, éprouvée sur Mac avec un faux importeur : gardes, effets dans l'ordre, décision par fichier, bilan,
/// enfants tus, jusqu'aux lignes d'un journal jetable.
final class ImportBatchTests: XCTestCase {
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [DiagnosticEvent] = []
        var report: DiagnosticJourney.Report { { [self] e, _ in lock.withLock { items.append(e) } } }
        var events: [DiagnosticEvent] { lock.withLock { items } }
    }

    /// Journal des appels aux effets, dans l'ordre.
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ s: String) { lock.withLock { items.append(s) } }
        var all: [String] { lock.withLock { items } }
    }

    struct Cancelled: Error {}

    static func document(_ id: String, title: String) -> LibraryDocument {
        LibraryDocument(id: id, title: title, originalFileName: "x", pageCount: 1, fileSize: 1)
    }

    /// Faux importeur piloté par le nom du fichier.
    static func importer(_ name: String, comic: Bool) throws -> ImportResult {
        let stem = (name as NSString).deletingPathExtension
        switch stem {
        case let s where s.hasPrefix("panne"):
            throw NSError(domain: NSCocoaErrorDomain, code: s == "panne2" ? 513 : 257,
                          userInfo: [NSLocalizedDescriptionKey: "TitreSentinelle illisible", NSFilePathErrorKey: "/private/Sentinelle.pdf"])
        case let s where s.hasPrefix("annule"): throw CancellationError()
        case let s where s.hasPrefix("doublon"): return ImportResult(document: document("id-\(s)", title: "TitreSentinelle \(s)"), isNew: false)
        case let s where s.hasPrefix("reutilise"): return ImportResult(document: document("id-\(s)", title: "T"), isNew: false)
        case let s where s.hasPrefix("pages"):
            return ImportResult(document: document("id-\(s)", title: "T"), isNew: true, skippedPages: 3)
        default: return ImportResult(document: document("id-\(stem)", title: "TitreSentinelle"), isNew: true)
        }
    }

    func hooks(_ calls: Calls, access: Bool = true, cleanUp: Bool = true) -> ImportBatch.Hooks {
        let progress: @Sendable (Int, String) async -> Void = { i, name in calls.add("progress \(i) \(name)") }
        let accessHook: @Sendable (URL) -> Bool = { url in calls.add("access \(url.lastPathComponent)"); return access }
        let release: @Sendable (URL) -> Void = { url in calls.add("release \(url.lastPathComponent)") }
        let activity: @Sendable (Bool, String) -> @Sendable () -> Void = { comic, name in
            calls.add("activity \(comic ? "comics" : "pdf") \(name)")
            return { calls.add("end \(name)") }
        }
        let importOne: @Sendable (URL, Bool) throws -> ImportResult = { url, comic in
            calls.add("import \(url.lastPathComponent)")
            return try ImportBatchTests.importer(url.lastPathComponent, comic: comic)
        }
        let markNew: @Sendable (String) -> Void = { id in calls.add("new \(id)") }
        let skipped: @Sendable (String, Int) -> String = { name, n in "SKIP \(name) \(n)" }
        let notice: @Sendable (String) async -> Void = { title in calls.add("notice \(title)") }
        var clean: (@Sendable (URL) -> Void)?
        if cleanUp { clean = { url in calls.add("clean \(url.lastPathComponent)") } }
        return ImportBatch.Hooks(progress: progress, access: accessHook, release: release, activity: activity,
                                 importOne: importOne, markNew: markNew, skippedMessage: skipped, duplicateNotice: notice,
                                 cleanUp: clean)
    }

    func urls(_ names: [String]) -> [URL] { names.map { URL(fileURLWithPath: "/private/Sentinelle/\($0)") } }

    func run(_ names: [String], sink: Sink, calls: Calls = Calls(), access: Bool = true, cleanUp: Bool = true)
        async -> (ImportBatch.Result, DiagnosticJourney)? {
        guard case .admitted(let journey) = ImportBatch.admit(count: names.count, storageBlocked: { false }, backupInProgress: { false },
            makeJourney: { DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil }) })
        else { XCTFail("lot non admis"); return nil }
        let result = await ImportBatch.run(urls: urls(names), journey: journey, hooks: hooks(calls, access: access, cleanUp: cleanUp))
        return (result, journey)
    }

    /// Issue terminale par `op` (exactement une, sinon échec).
    func terminal(_ sink: Sink, _ op: DiagnosticOperation) -> DiagnosticEvent? {
        let ends = sink.events.filter { $0.op == op && $0.outcome != .debut }
        XCTAssertEqual(ends.count, 1, "une issue par op")
        return ends.first
    }

    /// Issues des enfants (chacun remet sur sa propre file : attente bornée du nombre attendu ; ordre non garanti).
    func childEnds(_ sink: Sink, _ journey: DiagnosticJourney, expected: Int) -> [String] {
        let deadline = Date().addingTimeInterval(5)
        var ends: [DiagnosticEvent] = []
        repeat {
            ends = sink.events.filter { $0.parent == journey.op && $0.outcome != .debut }
            if ends.count >= expected { break }
            usleep(1_000)
        } while Date() < deadline
        XCTAssertEqual(ends.count, expected, "issues d'enfants remises")
        return ends.map { e in
            ([e.outcome.rawValue, e.cause.text] + e.counts.map { "\($0.name)=\($0.value)" }).joined(separator: " ")
        }.sorted()
    }

    // MARK: Admission

    /// Matrice des gardes : ordre stockage → sauvegarde, chacune lue au plus une fois et seulement si atteinte ; racine
    /// seulement pour une liste non vide, une issue `refus` à l'étape exacte, aucun enfant ; liste vide : aucune ligne.
    func testAdmissionMatrix() {
        for count in [0, 2] {
            for storage in [false, true] {
                for backup in [false, true] {
                    let sink = Sink(); var made = 0, storageReads = 0, backupReads = 0
                    let admission = ImportBatch.admit(count: count, storageBlocked: { storageReads += 1; return storage },
                                                      backupInProgress: { backupReads += 1; return backup }, makeJourney: {
                        made += 1
                        return DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil })
                    })
                    let label = "count=\(count) stockage=\(storage) sauvegarde=\(backup)"
                    XCTAssertEqual(made, count > 0 ? 1 : 0, label)
                    XCTAssertEqual(storageReads, 1, label)
                    XCTAssertEqual(backupReads, storage ? 0 : 1, "sauvegarde lue seulement si le stockage passe : \(label)")
                    var refusalStep: String?
                    switch admission {
                    case .refused(.storage): XCTAssertTrue(storage, label); refusalStep = "import_refus_stockage"
                    case .refused(.backup): XCTAssertTrue(!storage && backup, label); refusalStep = "import_refus_sauvegarde"
                    case .empty: XCTAssertTrue(count == 0 && !storage && !backup, label)
                    case .admitted(let j):
                        XCTAssertTrue(count > 0 && !storage && !backup, label)
                        j.cancel("import")   // ferme la racine de ce témoin
                    }
                    if count == 0 { XCTAssertTrue(sink.events.isEmpty, "liste vide : aucune ligne, \(label)"); continue }
                    let deadline = Date().addingTimeInterval(5)
                    while sink.events.count < 2, Date() < deadline { usleep(1_000) }
                    XCTAssertEqual(sink.events.count, 2, label)
                    if let refusalStep {
                        XCTAssertEqual(sink.events.map(\.outcome), [.debut, .refus], label)
                        XCTAssertEqual(sink.events.last?.step.description, refusalStep, label)
                    }
                    XCTAssertFalse(sink.events.contains { $0.parent != nil }, "aucun enfant : \(label)")
                }
            }
        }
    }

    // MARK: Boucle

    func testEffectsInTheOriginalOrderPerFile() async throws {
        let sink = Sink(), calls = Calls()
        guard await run(["a.pdf", "panne.pdf", "doublon.cbz", "annule.pdf"], sink: sink, calls: calls) != nil else { return }
        XCTAssertEqual(calls.all, [
            "progress 0 a.pdf", "access a.pdf", "activity pdf a.pdf", "import a.pdf", "new id-a", "release a.pdf", "clean a.pdf", "end a.pdf",
            "progress 1 panne.pdf", "access panne.pdf", "activity pdf panne.pdf", "import panne.pdf", "release panne.pdf", "clean panne.pdf", "end panne.pdf",
            "progress 2 doublon.cbz", "access doublon.cbz", "activity comics doublon.cbz", "import doublon.cbz",
            "notice TitreSentinelle doublon", "release doublon.cbz", "clean doublon.cbz", "end doublon.cbz",
            "progress 3 annule.pdf", "access annule.pdf", "activity pdf annule.pdf", "import annule.pdf", "release annule.pdf",
            "clean annule.pdf", "end annule.pdf",
        ])
    }

    /// Accès sécurisé refusé : l'import est tenté quand même (pas un refus), rien n'est rendu ; nettoyage seulement si demandé.
    func testAccessNotGrantedIsNotReleasedAndCleanUpOnlyWhenAsked() async {
        let sink = Sink(), calls = Calls()
        guard let (result, _) = await run(["a.pdf", "doublon.cbz"], sink: sink, calls: calls, access: false, cleanUp: false) else { return }
        XCTAssertEqual(calls.all, [
            "progress 0 a.pdf", "access a.pdf", "activity pdf a.pdf", "import a.pdf", "new id-a", "end a.pdf",
            "progress 1 doublon.cbz", "access doublon.cbz", "activity comics doublon.cbz", "import doublon.cbz",
            "notice TitreSentinelle doublon", "end doublon.cbz",
        ])
        XCTAssertEqual(result.tally.useful, 1, "accès refusé ≠ refus d'import")
    }

    /// Règles PDF/CBZ sur les tableaux rendus à l'app.
    func testPDFAndComicRulesOnReturnedValues() async {
        let sink = Sink(), calls = Calls()
        guard let (result, _) = await run(["nouveau.pdf", "reutilise.pdf", "pages.cbz", "doublon.cbz"], sink: sink, calls: calls) else { return }
        XCTAssertEqual(calls.all.filter { $0.hasPrefix("new ") }, ["new id-nouveau", "new id-pages"], "langue : nouveaux seulement (PDF et comics)")
        XCTAssertEqual(result.newDocuments.map(\.id), ["id-nouveau"], "question de catégorie : PDF nouveau seulement")
        XCTAssertEqual(result.imported.map(\.id), ["id-nouveau", "id-reutilise", "id-pages", "id-doublon"], "doublon ajouté quand même")
        XCTAssertEqual(result.lastImported, "id-pages", "le doublon ne change pas le dernier importé")
        XCTAssertEqual(result.errors, ["SKIP pages.cbz 3"], "doublon et réutilisé : aucune erreur")
        XCTAssertEqual(calls.all.filter { $0.hasPrefix("notice") }, ["notice TitreSentinelle doublon"])
    }

    /// Sans résultat utile, la première panne et une seconde cause distincte sont **tues** (au-delà du budget) : la
    /// racine garde la première cause.
    func testFirstCauseKeptWhenItsChildIsSilenced() async {
        let sink = Sink()
        let names = (0..<20).map { "doublon\($0).cbz" } + ["panne.pdf", "panne2.pdf"]
        guard let (result, journey) = await run(names, sink: sink) else { return }
        result.tally.close(journey)
        guard journey.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(childEnds(sink, journey, expected: 20).filter { $0.hasPrefix("erreur") }, [], "pannes tues")
        XCTAssertEqual(terminal(sink, journey.op)?.outcome, .erreur)
        XCTAssertEqual(terminal(sink, journey.op)?.cause.text, "NSCocoaErrorDomain#257", "première cause, enfant tu")
    }

    /// Nettoyage réel (`AppModelOperations.removeImportedCopy`) en panne : repli E3 à part, sans `op` ni `parent`, sans
    /// effet sur le bilan ; copie déjà absente : silence.
    func testRealCleanUpFailureIsAnIndependentFallback() async {
        let sink = Sink(), fallbacks = Calls(), filter = DiagnosticOnceFilter()
        let counted = DiagnosticCount("x", 0); _ = counted
        let failing: @Sendable (URL) -> Void = { url in
            AppModelOperations.removeImportedCopy(url, filter: filter, report: { e in
                fallbacks.add("\(e.step) \(e.outcome.rawValue) \(e.cause.text) op=\(e.op == nil ? "-" : "x") parent=\(e.parent == nil ? "-" : "x")")
            }, remove: { u in
                throw NSError(domain: NSCocoaErrorDomain, code: u.lastPathComponent.hasPrefix("absent") ? 4 : 513)
            })
        }
        var h = hooks(Calls()); h.cleanUp = failing
        guard case .admitted(let journey) = ImportBatch.admit(count: 2, storageBlocked: { false }, backupInProgress: { false },
            makeJourney: { DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil }) })
        else { return XCTFail() }
        let result = await ImportBatch.run(urls: urls(["a.pdf", "absent.pdf"]), journey: journey, hooks: h)
        XCTAssertEqual(fallbacks.all, ["import_copie_non_effacee repli NSCocoaErrorDomain#513 op=- parent=-"])
        XCTAssertEqual(result.tally.useful, 2)
        XCTAssertEqual(result.tally.errors, 0, "nettoyage en panne : pas une panne d'import")
    }

    /// Importeur **réel** sur une bibliothèque jetable : PDF importé puis réimporté (réutilisé), CBZ importé puis doublon.
    func testRealImporterThroughRun() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("a2r-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let importer = DocumentImporter(storage: DocumentStorage(root: folder.appendingPathComponent("Docs")), database: try AppDatabase.inMemory())
        let pdf = try makePDF(pages: 2)
        defer { try? FileManager.default.removeItem(at: pdf) }
        let cbz = folder.appendingPathComponent("tome.cbz")
        let image: Data = try {
            let context = try XCTUnwrap(CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 30, height: 20))
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return data as Data
        }()
        let archive = try Archive(url: cbz, accessMode: .create)
        try archive.addEntry(with: "1.jpg", type: .file, uncompressedSize: Int64(image.count)) { position, size in
            image.subdata(in: Int(position)..<Int(position) + size)
        }
        var h = hooks(Calls(), cleanUp: false)
        h.importOne = { url, comic in
            comic ? try importer.importComicArchive(at: url, displayName: url.lastPathComponent)
                : try importer.importFile(at: url, displayName: url.lastPathComponent)
        }
        let sink = Sink()
        guard case .admitted(let journey) = ImportBatch.admit(count: 4, storageBlocked: { false }, backupInProgress: { false },
            makeJourney: { DiagnosticJourney(.importation, "import", report: sink.report, wants: { _ in true }, memory: { nil }) })
        else { return XCTFail() }
        let result = await ImportBatch.run(urls: [pdf, pdf, cbz, cbz], journey: journey, hooks: h)
        result.tally.close(journey)
        guard journey.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(childEnds(sink, journey, expected: 4), ["refus doublon", "succes aucune", "succes aucune", "succes aucune reutilise=1"])
        XCTAssertEqual(terminal(sink, journey.op)?.counts.map { "\($0.name)=\($0.value)" },
                       ["fichiers=4", "utiles=3", "erreurs=0", "annules=0", "refus=1"])
        XCTAssertEqual(result.newDocuments.count, 1)
        XCTAssertEqual(result.imported.count, 4)
    }

    func testDecisionPerFileAndBatchSummary() async throws {
        let sink = Sink()
        let names = ["nouveau.pdf", "reutilise.pdf", "pages.cbz", "doublon.cbz", "panne.pdf", "annule.pdf"]
        guard let (result, journey) = await run(names, sink: sink) else { return }
        XCTAssertEqual(result.imported.map(\.id), ["id-nouveau", "id-reutilise", "id-pages", "id-doublon"])
        XCTAssertEqual(result.newDocuments.map(\.id), ["id-nouveau"], "comics nouveau : pas de question de catégorie")
        XCTAssertEqual(result.lastImported, "id-pages", "le doublon ne devient pas le dernier importé")
        XCTAssertEqual(result.errors.count, 3)
        XCTAssertEqual(result.errors[0], "SKIP pages.cbz 3", "pages ignorées : texte de l'app, pas une panne")
        XCTAssertTrue(result.errors[1].hasPrefix("panne.pdf : "))
        result.tally.close(journey)
        guard journey.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(childEnds(sink, journey, expected: 6), [
            "annule aucune", "erreur NSCocoaErrorDomain#257", "refus doublon",
            "succes aucune", "succes aucune pages_ignorees=3", "succes aucune reutilise=1",
        ])
        let parent = terminal(sink, journey.op)
        XCTAssertEqual(parent?.outcome, .succes)
        XCTAssertEqual(parent?.counts.map { "\($0.name)=\($0.value)" }, ["fichiers=6", "utiles=3", "erreurs=1", "annules=1", "refus=1"])
    }

    func testPriorityAndFirstCauseWithoutUsefulFile() async {
        for (names, outcome, cause) in [
            (["doublon.cbz", "panne.pdf", "panne2.pdf", "annule.pdf"], DiagnosticOutcome.erreur, "NSCocoaErrorDomain#257"),
            (["doublon.cbz", "annule.pdf"], .annule, "aucune"),
            (["doublon.cbz", "doublon2.cbz"], .refus, "doublon"),
        ] {
            let sink = Sink()
            guard let (result, journey) = await run(names, sink: sink) else { return }
            result.tally.close(journey)
            guard journey.flush() else { return XCTFail("remise non finie à temps") }
            XCTAssertEqual(terminal(sink, journey.op)?.outcome, outcome, "\(names)")
            XCTAssertEqual(terminal(sink, journey.op)?.cause.text, cause, "\(names)")
        }
    }

    func testSilencedChildrenStillCountInTheSummary() async {
        let sink = Sink()
        let names = (0..<20).map { "f\($0).pdf" } + ["panne.pdf", "annule.pdf", "doublon.cbz", "reutilise.pdf", "f99.pdf"]
        guard let (result, journey) = await run(names, sink: sink) else { return }
        result.tally.close(journey)
        guard journey.flush() else { return XCTFail("remise non finie à temps") }
        XCTAssertEqual(childEnds(sink, journey, expected: DiagnosticJourney.childBudget).count, DiagnosticJourney.childBudget)
        usleep(50_000)   // laisse une chance à un enfant tu de se montrer à tort
        XCTAssertEqual(sink.events.filter { $0.parent == journey.op && $0.outcome != .debut }.count, DiagnosticJourney.childBudget)
        XCTAssertEqual(terminal(sink, journey.op)?.counts.map { "\($0.name)=\($0.value)" },
                       ["fichiers=25", "utiles=22", "erreurs=1", "annules=1", "refus=1", "enfants_tus=5"])
    }

    /// Jusqu'aux octets d'un journal jetable, avec le vrai centre : une issue par `op`, `parent` sur chaque enfant, aucun
    /// nom de fichier, titre ni chemin.
    func testJournalLinesThroughRealCenterAndStore() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("a2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DiagnosticStore(folder: folder)
        XCTAssertEqual(store.migrate(storedRevision: 0) { _ in }, .ready)
        let center = DiagnosticCenter()
        let lock = NSLock()
        _ = center.install(sink: { e in
            lock.withLock { _ = store.appendJournal(DiagnosticLine.event(e, at: Date(timeIntervalSince1970: 0)) + "\n") }
        }, salt: 1)
        center.setDetailed(true)
        guard case .admitted(let journey) = ImportBatch.admit(count: 3, storageBlocked: { false }, backupInProgress: { false }, makeJourney: {
            DiagnosticJourney(.importation, "import", report: { e, l in center.emit(l, e) }, wants: { center.wants($0) }, memory: { nil })
        }) else { return XCTFail() }
        let names = ["TitreSentinelle-秘密.pdf", "panne.pdf", "doublon.cbz"]   // titre et description d'erreur : sentinelles aussi
        let result = await ImportBatch.run(urls: urls(names), journey: journey, hooks: hooks(Calls()))
        result.tally.close(journey)
        guard journey.flush() else { return XCTFail("remise non finie à temps") }
        // Les enfants remettent sur leur propre file : on attend leurs issues, bornées.
        let deadline = Date().addingTimeInterval(5)
        var lines: [String] = []
        repeat {
            let bytes = try store.shareable().map { try Data(contentsOf: $0) }.reduce(Data(), +)
            lines = (String(data: bytes, encoding: .utf8) ?? "").split(separator: "\n").map(String.init)
        } while lines.filter({ $0.contains("issue=") && !$0.contains("issue=debut") }).count < 4 && Date() < deadline
        XCTAssertEqual(journey.extraFinishes, 0, "aucune seconde fermeture tentée")
        XCTAssertEqual(journey.lateChildren, 0, "aucun enfant tardif")
        let starts = lines.filter { $0.contains("issue=debut") && $0.contains("étape=import_fichier") }
        XCTAssertEqual(starts.filter { $0.contains("parent=\(journey.op.text) ") }.count, 3, "parent sur le début de chaque enfant")
        let ends = lines.filter { !$0.contains("issue=debut") }
        XCTAssertEqual(ends.count, 4, "trois enfants et le bilan : \(ends)")
        XCTAssertEqual(ends.filter { $0.contains("op=\(journey.op.text) ") }.count, 1)
        XCTAssertEqual(ends.filter { $0.contains("parent=\(journey.op.text) ") }.count, 3, "parent sur chaque issue d'enfant")
        for line in lines {
            for leak in ["Sentinelle", "秘密", ".pdf", ".cbz", "/private"] { XCTAssertFalse(line.contains(leak), line) }
        }
    }
}
