// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GLMOCRKit
import OCRKit
import ReaderCore

extension Notification.Name {
    /// Une page vient d'être lue par l'IA (`object` : `DocumentScan.PageRead`).
    static let aiPageRead = Notification.Name("kyokasho.aiPageRead")
}

/// Lecture IA (kit choisi) de tout le document, à l'import et à l'ouverture : seulement les pages **pas encore lues**
/// (fichier `Analysis/<id>/ovisocr2-<page>.md`, le même que l'analyse et la mise en page IA). Tâche de l'app
/// (`AITaskCenter`) : continue hors du lecteur, pastille avec progression et journal, arrêt confirmé deux fois.
/// Son texte sert aux furigana (lectures justes), à la mise en page IA et à la vérification.
@MainActor
enum DocumentScan {
    struct PageRead { let documentId: String; let page: Int }

    static func key(_ documentId: String) -> String { "scan|\(documentId)" }

    /// Réglage (page d'OvisOCR2 dans les Réglages) : lecture automatique à l'import et à l'ouverture.
    static let autoKey = "scan.auto"

    /// Pages lues à la suite par chaque IA du kit Complet. Moins que l'analyse (`DeepChain.batch`) : les pages finies arrivent
    /// pendant la lecture du livre.
    private static let completeLot = 5

    /// Lance la lecture si un kit de lecture est installé et qu'il reste des pages ; rien si elle tourne déjà ou si l'analyse
    /// du document entier (qui lit les mêmes pages) est en cours.
    static func start(_ document: LibraryDocument, url: URL, ocr: OCRService) {
        guard document.capabilities.study, UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true, let kit = ReadingKit.current,
              !analysisReads(document.id) else { return }
        let id = document.id
        let pages = (0..<document.pageCount).filter { !FileManager.default.fileExists(atPath: file(id, $0).path) }
        guard !pages.isEmpty else { return }
        let language = OCRTargetLanguage.forDocument(id)
        AITaskCenter.shared.run(key(id), title: String(localized: "Lecture IA de « \(document.title) »"),
                                modelId: ModelSpec.ovisocr2.id, activity: "lecture", diagnosticKind: .aiReading) { job in
            try await read(kit, pages, of: document, url: url, ocr: ocr, language: language, job: job)
        }
    }

    /// L'analyse de ce livre est en cours : elle lit elle-même ses pages.
    private static func analysisReads(_ id: String) -> Bool {
        DocumentAnalysisService.shared.progress.map { $0.documentId == id && $0.readsBook } ?? false
    }

    /// Corps de la tâche. Sur le fil principal, comme `readWithKit` : les effets de `DeepChain` écrivent et préviennent l'app.
    private static func read(_ kit: ReadingKit, _ pages: [Int], of document: LibraryDocument, url: URL, ocr: OCRService,
                             language: OCRTargetLanguage, job: UUID) async throws {
        let id = document.id
        let center = AITaskCenter.shared
        let cpuID = center.jobs.first { $0.id == job }?.diagnosticID
        center.log(job, "\(pages.count) page(s) à lire sur \(document.pageCount)")
        // Une lecture de document à la fois (import de plusieurs PDF, analyse d'un autre livre) : un seul modèle, pas de
        // va-et-vient. Jamais sans fin : l'analyse n'attend personne et rend toujours `progress` à sa fin (réussite, erreur,
        // arrêt) ; app en arrière-plan, les deux dorment et repartent ensemble. L'attente s'annule avec la tâche.
        let mine = center.jobs.first { $0.id == job }?.started ?? .distantPast
        ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(total: document.pageCount, stage: .waiting))
        func earlierScan() -> Bool { center.jobs.contains { $0.key.hasPrefix("scan|") && $0.id != job && $0.started < mine } }
        func awaitTurn() async throws {
            var waiting = false
            while AITurn.scanWaits(documentId: id, analyzing: DocumentAnalysisService.shared.progress?.documentId,
                                   readsBook: analysisReads(id), earlierScan: earlierScan()) {
                if !waiting {
                    center.log(job, earlierScan() ? "En attente de la lecture d'un autre document…" : "En attente de la fin d'une analyse, d'une traduction ou de corrections…")
                    waiting = true
                    ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(total: document.pageCount, stage: .waiting))
                }
                try await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        var failures = 0
        func input(_ page: Int) async -> OCRInput {
            .pdfPage(url: url, index: page, additionalRotation: await ocr.additionalRotation(documentId: id, pageIndex: page))
        }
        func keep(_ text: String, _ page: Int) throws {
            // Arrêtée : texte partiel, jamais gardé. Lue entre-temps par un autre écran : sa lecture reste.
            try Task.checkCancellation()
            guard !FileManager.default.fileExists(atPath: file(id, page).path) else { return }
            ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: page, total: document.pageCount, stage: .saving))
            try ActivityCenter.shared.measure(activity: cpuID) {
                try DocumentAITextStore.write(text, documentId: id, reader: ModelSpec.ovisocr2.id, page: page)
            }
            DocumentAnalysisService.shared.invalidatePage(page, documentId: id)
            center.log(job, "p. \(page + 1) : \(text.count) caractères")
            NotificationCenter.default.post(name: .aiPageRead, object: PageRead(documentId: id, page: page))
        }
        func failed(_ page: Int, _ error: Error) {
            failures += 1
            center.log(job, "p. \(page + 1) : erreur — \(error.localizedDescription)",
                       journal: "p. \(page + 1) : erreur — \(Diagnostics.describe(error))")
            Diagnostics.error("scan IA p. \(page) : \(Diagnostics.describe(error))", "scan")
        }
        func reading<T>(_ page: Int, _ body: () async throws -> T) async throws -> T {
            ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: page, total: document.pageCount, stage: .aiReading))
            return try await Diagnostics.measure("scan IA p. \(page)", "scan") {
                try await DiagnosticThreadHook.withContext(documentID: id, page: page, renderKind: .ovisRender) { try await body() }
            }
        }
        // L'analyse du document entier a démarré : elle lit ces pages elle-même (mêmes fichiers, même mémoire). Regardé avant
        // chaque lecture, au milieu d'un lot aussi ; une page laissée ainsi n'est pas en erreur. L'analyse d'un autre livre,
        // lancée en route, passe d'abord.
        struct LeftToAnalysis: Error {}
        var left = false
        func checkAnalysis() async throws {
            try await awaitTurn()
            guard analysisReads(id) else { return }
            left = true
            throw LeftToAnalysis()
        }
        // Kit Complet : chaque IA lit plusieurs pages avant de laisser sa place, au lieu d'être rechargée à chaque page.
        let lot = kit == .auto ? completeLot : 1
        for start in stride(from: 0, to: pages.count, by: lot) {
            center.setProgress(job, done: start, total: pages.count)
            try Task.checkCancellation()
            do { try await checkAnalysis() } catch { break }
            // Lue entre-temps (mise en page IA, vérification) : rien à refaire.
            let todo = pages[start..<min(start + lot, pages.count)].filter { !FileManager.default.fileExists(atPath: file(id, $0).path) }
            if kit == .auto {
                let reader = DuoReader()
                // Rien n'est enregistré à mi-chemin : arrêté, le lot en cours est relu à la prochaine ouverture.
                await DeepChain.run(pages: todo, batch: lot, effects: .init(
                    first: { page in try await checkAnalysis(); return try await reading(page) { try await reader.first(await input(page)) } },
                    second: { page, exchange in try await checkAnalysis(); return try await reading(page) { try await reader.second(await input(page), exchange) } },
                    release: { await reader.release($0) }, load: { _ in nil }, save: { exchange, _ in exchange },
                    finish: { result, page in try keep(result.markdown, page) },
                    failed: { page, error in if !(error is LeftToAnalysis) { failed(page, error) } },
                    progress: { stage, count in
                        // Chaque page passe deux fois : la première IA fait la moitié du chemin.
                        let half = stage == .first ? count / 2 : (todo.count + count) / 2
                        center.setProgress(job, done: start + half, total: pages.count)
                    }))
            } else if let page = todo.first {
                do {
                    let budget = await budget(id, page, ocr: ocr)
                    try keep(try await reading(page) { try await kit.read(await input(page), language: language, maxTokens: budget) }, page)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    failed(page, error)
                    // Arrêt signalé sous une autre forme d'erreur : on s'arrête quand même.
                    try Task.checkCancellation()
                }
            }
        }
        try Task.checkCancellation()
        if left {
            center.log(job, "Analyse du document lancée : elle lit la suite.")
            return
        }
        center.setProgress(job, done: pages.count, total: pages.count)
        center.log(job, failures == 0 ? String(localized: "Terminé.") : String(localized: "Terminé, \(failures) page(s) en erreur (relancées à la prochaine ouverture)."))
    }

    static func file(_ id: String, _ page: Int) -> URL {
        DocumentAnalysisService.rawURL(id, ModelSpec.ovisocr2.id, page)
    }

    /// Longueur de lecture : d'après l'OCR en cache s'il y en a un (un modèle qui boucle ne remplit pas la mémoire).
    private static func budget(_ id: String, _ page: Int, ocr: OCRService) async -> Int {
        for engine in [OCREngineID.ndlocr, OCREngineID.ppocr5, OCREngineID.glmocr, OCREngineID.vision, OCREngineID.pdfText] {
            if let cached = await ocr.cached(documentId: id, pageIndex: page, engine: engine), !cached.lines.isEmpty {
                return DocumentAnalysisService.tokenBudget(cached)
            }
        }
        return 3072
    }
}
