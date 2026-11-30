// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import OCRKit
import ReaderCore
import ReviewKit

// Seule la composition UI est doublée. Le lien PageShift.swift compile le fichier produit exact,
// avec les vrais AppDatabase, ReviewStore, DocumentStorage, PDFKit et DocumentAnalysis.
@MainActor final class AppModel {
    var persistentStorageAvailable = true
    let database: AppDatabase
    let ocr: OCRService
    let storage: DocumentStorage
    let review: ReviewModel
    var storageRecoveryError: String?
    var openDocumentId: String?
    var lastError: String?
    let thumbnails = ThumbnailCache()
    var onDrain: (() async -> Void)?
    func drainWrites() async { await onDrain?() }
    init(root: URL) throws {
        database = try .open(at: root.appendingPathComponent("kyokasho.sqlite"))
        ocr = OCRService(database: database)
        storage = DocumentStorage(root: root.appendingPathComponent("Documents"))
        review = ReviewModel(store: try .open(directory: root.appendingPathComponent("Review")))
    }
}
@MainActor final class ReviewModel {
    var persistentStorageAvailable = true
    let store: ReviewStore
    init(store: ReviewStore) { self.store = store }
}
@MainActor final class DocumentAnalysisService {
    static let shared = DocumentAnalysisService()
    struct Progress { var documentId: String }
    var progress: Progress?
    nonisolated(unsafe) static var folder = FileManager.default.temporaryDirectory
    func shiftReport(_ id: String, by offset: Int) {
        let url = Self.folder.appendingPathComponent(id + ".json")
        guard var report = try? JSONDecoder().decode(DocumentAnalysis.self, from: Data(contentsOf: url)) else { return }
        report.pages = Dictionary(uniqueKeysWithValues: report.pages.map { index, page in
            var value = page; value.source += offset
            return (index + offset, value)
        })
        try? JSONEncoder().encode(report).write(to: url, options: .atomic)
    }
    func reloadAfterPageShift(_ id: String) {}
}
/// C2.3 : les lectures IA vivent dans le même dossier d'analyse que le rapport, comme dans l'app
/// (`DocumentAITextStore.folder` == `DocumentAnalysisService.folder`).
enum DocumentAITextStore {
    static var folder: URL { DocumentAnalysisService.folder }
    static func url(documentId: String, reader: String, page: Int) -> URL {
        folder.appendingPathComponent(documentId, isDirectory: true)
            .appendingPathComponent("\(reader)-\(page).md")
    }
}
@MainActor final class AITaskCenter {
    static let shared = AITaskCenter()
    struct Job { var key: String }
    var jobs: [Job] = []
}
final class ThumbnailCache { func removeAll(for id: String) {} }
enum ScanSharpening {
    static func removeCache(documentId: String) {}
    static func clearMemory() {}
}
enum FuriganaLayer { static func clearMemory() {} }
enum ToneCache { static func clear() {} }
/// Enregistreur du harnais (PLAN-DIAG-001 E3) : événements typés de `Diagnostics.failure` et anciennes lignes
/// `Diagnostics.error`, séparés. Verrou : `failure` peut venir d'une écriture de base détachée (site 7).
final class DiagnosticRecorder: @unchecked Sendable {
    static let shared = DiagnosticRecorder()
    private let lock = NSLock()
    private var typed: [DiagnosticEvent] = []
    private var legacy: [String] = []
    var events: [DiagnosticEvent] { lock.withLock { typed } }
    var errors: [String] { lock.withLock { legacy } }
    func record(_ event: DiagnosticEvent) { lock.withLock { typed.append(event) } }
    func record(error message: String) { lock.withLock { legacy.append(message) } }
    func reset() { lock.withLock { typed.removeAll(); legacy.removeAll() } }
}
enum Diagnostics {
    static func error(_ message: String, _ area: String = "app") { DiagnosticRecorder.shared.record(error: message) }
    /// Même contrat que l'app : même fabrique, même filtre ; l'émission est remplacée par l'enregistreur.
    nonisolated static func failure(_ step: StaticString, zone: DiagnosticZone = .pages, error: Error, documentId: String?,
                                    once: Bool = false) {
        let event = DiagnosticEvent.fallback(step, zone: zone, error: error,
                                             ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        guard !once || DiagnosticOnceFilter.shared.admit(step, event.cause) else { return }
        DiagnosticRecorder.shared.record(event)
    }
    static func log(_ message: @autoclosure () -> String, _ area: String = "app") {}
    /// Même contrat que l'app (PLAN-DIAG-001, DEC-01) : domaine et numéro, jamais le message.
    static func describe(_ error: Error) -> String { "\((error as NSError).domain)#\((error as NSError).code)" }
}
@MainActor final class LayoutRegionsCache {
    static let shared = LayoutRegionsCache()
    func clear() {}
}
/// Sauvegarde complète (#51) : jamais en cours dans le harnais.
@MainActor enum LibraryBackupService { static var inProgress = false }
/// P2 n°2 (lot C2) : enregistreur de la relance de la lecture IA (signature exacte de l'app) ;
/// les URLs reçues se lisent dans `DocumentScan.started` (à vider avant chaque vérification).
/// N1 (revue R2) : l'état de la réservation (`PageShift.blocksAI`) est relevé **au moment de
/// l'appel**, comme le fait le gardien `AITaskCenter.run` dans l'app : une relance encore
/// réservée serait refusée et jamais rejouée.
@MainActor enum DocumentScan {
    static var started: [String] = []
    /// `blocksAI("scan|<identifiant>")` relevé à chaque `start`, dans l'ordre des appels.
    static var startedWhileReserved: [Bool] = []
    static func start(_ document: LibraryDocument, url: URL, ocr: OCRService) {
        started.append(url.path)
        startedWhileReserved.append(PageShift.blocksAI(jobKey: "scan|\(document.id)"))
    }
}
