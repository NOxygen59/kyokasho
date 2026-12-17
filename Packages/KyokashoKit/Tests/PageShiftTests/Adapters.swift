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
    var trash = DocumentTrash()
    var trashedDocuments: [LibraryDocument] = []
    func restoreFromTrash(_ document: LibraryDocument) {
        trash.remove(document.id)
        trashedDocuments.removeAll { $0.id == document.id }
    }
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
/// Conversations du livre (`ChatLibrary.move`, testé dans GLMOCRKitTests) : seul l'appel est relevé ici.
@MainActor enum BookChats {
    static var moves: [[String]] = []
    static func move(from oldId: String, to newId: String) { moves.append([oldId, newId]) }
}
final class ThumbnailCache { func removeAll(for id: String) {} }
enum ScanSharpening {
    static func removeCache(documentId: String) {}
    static func clearMemory() {}
}
enum FuriganaLayer { static func clearMemory() {} }
enum ToneCache { static func clear() {} }
/// Enregistreur du harnais (PLAN-DIAG-001 E3) : **un seul flux**, dans l'ordre d'admission, des anciennes lignes
/// `Diagnostics.error` (zone fermée, niveau) et des événements typés (`Diagnostics.failure`, et récepteur de
/// `DiagnosticCenter.shared` quand le harnais d'effets le branche). `errors` et `events` en sont des vues. Verrou :
/// `failure` peut venir d'une écriture de base détachée (site 7).
/// r8.1 point 1 (P1.6, P1.10) : appel désigné en cours (`A`, `B`) pour la tâche qui émet ; posé par le point de
/// réception du harnais, hérité par les tâches enfants `Task {}`, jamais par `Task.detached` ni par la file de remise
/// du centre (`-` alors : attribution par la seule référence, limite déclarée).
enum EffectCall {
    @TaskLocal static var role = "-"
}
final class DiagnosticRecorder: @unchecked Sendable {
    static let shared = DiagnosticRecorder()
    enum Entry {
        case legacy(level: DiagnosticLevel, zone: String, message: String)
        case typed(DiagnosticEvent)
    }
    private let lock = NSLock()
    private var flow: [Entry] = []
    private var flowCalls: [String] = []
    var entries: [Entry] { lock.withLock { flow } }
    /// Entrées avec l'appel désigné en cours à leur admission (r8.1 point 1).
    var attributed: [(call: String, entry: Entry)] { lock.withLock { Array(zip(flowCalls, flow)) } }
    var events: [DiagnosticEvent] { entries.compactMap { if case .typed(let e) = $0 { e } else { nil } } }
    var errors: [String] { entries.compactMap { if case .legacy(_, _, let m) = $0 { m } else { nil } } }
    func record(_ event: DiagnosticEvent) {
        let call = EffectCall.role
        lock.withLock { flow.append(.typed(event)); flowCalls.append(call) }
    }
    func record(error message: String, area: String = "app") {
        let call = EffectCall.role
        lock.withLock {
            flow.append(.legacy(level: .erreur, zone: DiagnosticZone.legacy(area).rawValue, message: message))
            flowCalls.append(call)
        }
    }
    func reset() { lock.withLock { flow.removeAll(); flowCalls.removeAll() } }
    /// Récepteur de production (`DiagnosticCenter.shared`) branché sur ce flux, une fois par processus (E4 L10 r8,
    /// P1.11 a). `true` si le récepteur est celui de l'enregistreur ; `false` si un autre occupe déjà le centre.
    static let centerSalt: UInt64 = 0x4B59_4C31_3052
    private static let centerLock = NSLock()
    nonisolated(unsafe) private static var centerOwned = false
    nonisolated(unsafe) static var centerConnected = true // mutant « récepteur débranché » : faux, rien n'est branché
    static func connectCenter() -> Bool {
        centerLock.withLock {
            if centerOwned { return true }
            centerOwned = DiagnosticCenter.shared.install(sink: { event in
                if DiagnosticRecorder.centerConnected { DiagnosticRecorder.shared.record(event) }
            }, salt: centerSalt)
            return centerOwned
        }
    }
}
enum Diagnostics {
    static func error(_ message: String, _ area: String = "app") {
        DiagnosticRecorder.shared.record(error: message, area: area)
    }
    /// Même contrat que l'app : même fabrique, même filtre ; l'émission est remplacée par l'enregistreur.
    nonisolated static func failure(_ step: StaticString, zone: DiagnosticZone = .pages, error: Error, documentId: String?,
                                    once: Bool = false) {
        let event = DiagnosticEvent.fallback(step, zone: zone, error: error,
                                             ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        guard !once || DiagnosticOnceFilter.shared.admit(step, event.cause) else { return }
        DiagnosticRecorder.shared.record(event)
    }
    static func log(_ message: @autoclosure () -> String, _ area: String = "app") {}
    /// Même rendu que l'app (`App/Settings/Diagnostics.swift`) : réduction de production, jamais le message
    /// (E4 L10 r8 : l'ancien rendu `NSError.domain#code` divergeait de l'app, ex. `autre#1`).
    static func describe(_ error: Error) -> String { DiagnosticCause.from(error).text }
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
    /// r8.1 point 3 (P1.7) : identifiant **reçu** et réservation de ce même identifiant, enregistrés ensemble à
    /// l'appel ; l'URL reçue est gardée à part (jamais l'identifiant retrouvé par le nom du PDF).
    struct Call { let documentId: String; let url: String; let reserved: Bool }
    static var calls: [Call] = []
    static func start(_ document: LibraryDocument, url: URL, ocr: OCRService) {
        let reserved = PageShift.blocksAI(jobKey: "scan|\(document.id)")
        started.append(url.path)
        startedWhileReserved.append(reserved)
        calls.append(Call(documentId: document.id, url: url.path, reserved: reserved))
    }
}
