// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
import OCRKit
@testable import ReaderCore
import XCTest

/// Même forme que le marqueur de l'app (`Kyokasho.DocumentExport.ExportPreparationFailed`, `LocalizedError`) dans le
/// module de test : sert d'oracle littéral au rendu de la cause (remarque GLM n° 4, `E4-CONTRAT-v5.md` § 6 c).
enum DocumentExport {
    struct ExportPreparationFailed: LocalizedError {
        var errorDescription: String? { "DescriptionSecrete" }
    }
}

/// E4 option A, A4 (`E4-CONTRAT-v5.md` § 3, § 6 a-c, conditions de Codex § 7) : protocole du journal d'A3
/// (`ExportPreflightTests`, vrai centre, magasin jetable, octets relus, multiplicité, clés uniques, sentinelles).
extension ExportPreflightTests {
    // MARK: - a. Replis indépendants

    /// Erreur d'E/S portant des sentinelles dans sa description et son chemin.
    func ioError(_ code: Int) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: code,
                userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete", NSFilePathErrorKey: "/CheminSecret"])
    }

    /// Rapport des lecteurs E3 vers le centre du test, au niveau de leur défaut de production (`ExportReads.center`).
    var e3Report: ExportReads.Report { let center = self.center!; return { center.emit(.erreur, $0) } }

    /// Un export complet du point de vue des replis indépendants, sur les **vraies** lectures E3 : rotations, référence
    /// d'égalisation, annotations (OCR indécodable, retransmis par `ExportPreflight`), encre décodée au rendu par
    /// `ExportReads.drawing`, textes du Markdown (IA illisible, traductions illisibles, fichier absent silencieux).
    func exportReads(_ j: DiagnosticJourney, filter: DiagnosticOnceFilter, rotation: NSError, files: URL) throws {
        let db = self.db!, docId = self.docId
        XCTAssertEqual(ExportReads.pageTransforms(db, documentId: docId, filter: filter, report: e3Report,
                                                  read: { _, _ in throw rotation }), [:])
        XCTAssertNil(ExportReads.equalizationReference(db, documentId: docId, filter: filter, report: e3Report,
                                                       read: { _, _ in throw self.ioError(256) }))
        guard case .ready(let a) = ExportPreflight.annotations(journey: j, forward: forward,
                                                               read: readAnnotations(filter: filter)) else {
            return XCTFail("annotations rendues")
        }
        XCTAssertFalse(a.ink.isEmpty, "encre de la plage restituée")
        for data in a.ink.values { XCTAssertNil(ExportReads.drawing(data, documentId: docId, filter: filter, report: e3Report)) }
        let unreadable = files.appendingPathComponent("illisible.txt"), missing = files.appendingPathComponent("absent.txt")
        for step: StaticString in ["export_lecture_ia_illisible", "export_traduction_fr_illisible", "export_traduction_en_illisible"] {
            XCTAssertNil(ExportReads.text(unreadable, step: step, documentId: docId, filter: filter, report: e3Report))
            XCTAssertNil(ExportReads.text(missing, step: step, documentId: docId, filter: filter, report: e3Report))
        }
    }

    /// Deux racines, même filtre de test : chaque repli écrit une fois, sans `op`, `parent` ni durée, au niveau `erreur`,
    /// avec la référence salée ; même clé (étape + cause) plafonnée ; autre cause à la même étape et même cause à une
    /// autre étape admises ; fichier absent silencieux. Les replis n'ouvrent ni ne ferment les racines.
    func testIndependentFallbacksStayOutsideTheJourney() throws {
        try seed()
        let files = folder.appendingPathComponent("CheminSecret", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        // Octets non UTF-8 : la vraie lecture `String(contentsOf:encoding:)` échoue (et n'est pas un fichier absent).
        try (Data("ContenuSecret".utf8) + Data([0xFF, 0xFE, 0xC3])).write(to: files.appendingPathComponent("illisible.txt"))
        let filter = DiagnosticOnceFilter()
        let first = journey(), second = journey()
        try exportReads(first, filter: filter, rotation: ioError(256), files: files)
        try exportReads(second, filter: filter, rotation: ioError(256), files: files)   // tout plafonné
        // Autre cause, même étape : admise.
        XCTAssertEqual(ExportReads.pageTransforms(db, documentId: docId, filter: filter, report: e3Report,
                                                  read: { _, _ in throw self.ioError(257) }), [:])
        XCTAssertFalse(first.isClosed); XCTAssertFalse(second.isClosed)
        // Oracles littéraux (jamais recalculés par le classificateur), mesurés le 01/12/2026 sur macOS : `DecodingError`
        // → Cocoa 4864 ; `PKDrawing(data:)` sur des octets invalides → Cocoa 3 ; texte non UTF-8 → Cocoa 259.
        let undecodableOCR = "NSCocoaErrorDomain#4864", undecodableInk = "NSCocoaErrorDomain#3", unreadable = "NSCocoaErrorDomain#259"
        let fallbacks = [
            literalFallback("export_rotations_lecture", "NSCocoaErrorDomain#256"),
            literalFallback("export_rotations_lecture", "NSCocoaErrorDomain#257"),
            literalFallback("export_reference_egalisation", "NSCocoaErrorDomain#256"),
            literalFallback("export_ocr_illisible", undecodableOCR),
            literalFallback("export_encre_illisible", undecodableInk),
            literalFallback("export_lecture_ia_illisible", unreadable),
            literalFallback("export_traduction_fr_illisible", unreadable),
            literalFallback("export_traduction_en_illisible", unreadable),
        ]
        try assertJournal(second, others: [first], [begin(first), begin(second)] + fallbacks)
        ExportJourneyConclusion.decide(replaced: false, closed: false, error: nil, preparationFailed: false).close(first)
        ExportJourneyConclusion.decide(replaced: false, closed: false, error: nil, preparationFailed: false).close(second)
        try assertJournal(second, others: [first],
                          [begin(first), begin(second), root(first, "succes"), root(second, "succes")] + fallbacks)
    }

    func literalFallback(_ step: String, _ cause: String) -> Line {
        Line(level: "erreur", zone: "export", fields: ["étape": step, "issue": "repli", "cause": cause, "doc": doc])
    }

    // MARK: - c. Module de l'app approuvé (valeur réelle, pas une lecture de texte)

    /// Remarque GLM n° 4 et analyse de dérive `E4-A4-ANALYSE-DERIVE-GARDES.md` : la **valeur exécutée** de l'ensemble
    /// contient le module de l'app, et le domaine du vrai marqueur de l'app passe le rendu tel quel (pas `autre`). Toute
    /// expression qui retirerait le module, quelle que soit sa forme, fait échouer ce témoin.
    func testAppModuleIsInTheExecutedSetAndTheRealMarkerRendersAsIs() {
        XCTAssertTrue(DiagnosticCause.approvedModules.contains("Kyokasho"))
        let marker = "Kyokasho.DocumentExport.ExportPreparationFailed"
        XCTAssertEqual(DiagnosticCause.safeDomain(marker), marker)
    }

    // MARK: - b, c. Fin de tâche jusqu'aux octets

    /// Chaque sortie de `decide` puis `close`, sur une racine propre, avec des erreurs typées réelles (classification,
    /// pas écriture réelle d'export). Oracles littéraux ; durée de l'horloge fixe ; pas de `parent`.
    func testTaskEndThroughDecideAndCloseToBytes() throws {
        let marker = DocumentExport.ExportPreparationFailed()
        // Le titre entre dans les noms de fichiers écrits (`DocumentExport.baseName(doc.title)`) : chemin de l'erreur d'écriture
        // tel que l'app le fabrique. Les autres usages du titre (métadonnées PDF, titre Markdown, paquet Anki) ne passent par
        // aucune entrée du diagnostic (câblage statique et recette, `E4-CONTRAT-v5.md` § 7).
        let write = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/CheminSecret/TitreSecret (annoté).pdf",
                                                                  NSURLErrorKey: URL(fileURLWithPath: "/CheminSecret/NomSecret.pdf")])
        let corrupt = CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "DescriptionSecrete"])
        typealias Case = (closed: Bool, error: Error?, preparation: Bool, issue: String, step: String, level: String, cause: String?)
        let cases: [Case] = [
            (false, nil, false, "succes", "export", "info", nil),
            (true, nil, false, "annule", "export_ferme", "info", nil),
            (false, CancellationError(), false, "annule", "export", "info", nil),
            (true, CancellationError(), false, "annule", "export_ferme", "info", nil),
            (false, write, false, "erreur", "export", "erreur", "NSCocoaErrorDomain#513"),
            (true, write, false, "erreur", "export", "erreur", "NSCocoaErrorDomain#513"),
            (false, corrupt, false, "erreur", "export", "erreur", "NSCocoaErrorDomain#259"),
            (false, marker, true, "erreur", "export_egalisation", "erreur", "ReaderCoreTests.DocumentExport.ExportPreparationFailed#1"),
            (true, marker, true, "erreur", "export_egalisation", "erreur", "ReaderCoreTests.DocumentExport.ExportPreparationFailed#1"),
        ]
        var roots: [DiagnosticJourney] = [], expected: [Line] = []
        for c in cases {
            let j = journey()
            ExportJourneyConclusion.decide(replaced: false, closed: c.closed, error: c.error, preparationFailed: c.preparation).close(j)
            roots.append(j)
            expected += [begin(j), root(j, c.issue, step: c.step, level: c.level, cause: c.cause)]
        }
        let last = roots.removeLast()
        try assertJournal(last, others: roots, expected)
    }

    /// Remplacement prioritaire sur une panne ordinaire et sur le marqueur : seul l'ancien `op` est fermé
    /// (`export_remplace`) ; la nouvelle racine reste intacte (début seul), puis est conclue séparément.
    func replacement(_ error: Error) throws {
        let old = journey(), new = journey()
        ExportJourneyConclusion.decide(replaced: true, closed: false, error: error,
                                       preparationFailed: error is DocumentExport.ExportPreparationFailed).close(old)
        XCTAssertFalse(new.isClosed)
        try assertJournal(new, others: [old], [begin(old), begin(new), root(old, "annule", step: "export_remplace")])
        ExportJourneyConclusion.decide(replaced: false, closed: false, error: nil, preparationFailed: false).close(new)
        try assertJournal(new, others: [old],
                          [begin(old), begin(new), root(old, "annule", step: "export_remplace"), root(new, "succes")])
    }
    func testReplacementOnOrdinaryFailureClosesOnlyTheOldRoot() throws { try replacement(ioError(640)) }
    func testReplacementOnPreparationMarkerClosesOnlyTheOldRoot() throws { try replacement(DocumentExport.ExportPreparationFailed()) }
}
