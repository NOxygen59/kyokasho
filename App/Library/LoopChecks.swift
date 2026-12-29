// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import OCRKit

/// Pages en boucle d'un livre : recherche gardée dans son rapport, tenue à jour sans tout relire.
extension DocumentAnalysisService {
    /// Examine ces pages (lecture seule, hors du fil principal). Fichier absent = page pas encore lue ou traduite : absence
    /// normale, silencieuse. Texte brut du lecteur, jamais la correction à la main (revue Codex B2).
    nonisolated static func scanLoops(_ pages: [Int], documentId: String, language: OCRTargetLanguage) async -> RepetitionDetector.Scan {
        let scan = Task.detached(priority: .userInitiated) {
            RepetitionDetector.scan(
                pages: pages, readers: [ModelSpec.ovisocr2.id] + AIPageFile.translationReaders, ocrReader: ModelSpec.ovisocr2.id,
                read: { try DocumentAITextStore.rawRead(documentId: documentId, reader: $1, page: $0, language: language) },
                corrected: { DocumentAITextStore.hasCorrection(documentId: documentId, page: $0) },
                cancelled: { Task.isCancelled })
        }
        let found = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        // Revue Codex B2 (passage 2) : une page corrigée pendant la recherche perd sa lecture Ovis à la publication.
        return found.dropping(reader: ModelSpec.ovisocr2.id) { DocumentAITextStore.hasCorrection(documentId: documentId, page: $0) }
    }

    /// Recherche complète finie. `started`, `language` : relevés au départ ; un texte écrit pendant la recherche, ou une langue
    /// changée, sera réexaminé. Faux : rien n'est publié, la recherche est périmée (`search`, voir `beginLoopSearch`) ou le
    /// rapport n'a pas pu être enregistré.
    func recordLoopSearch(_ scan: RepetitionDetector.Scan, started: Date, language: OCRTargetLanguage, search: Int,
                          documentId: String) -> Bool {
        guard loopSearches[documentId] == search, !PageShift.isBusy(documentId) else { return false }
        // Aucun texte : un livre jamais cherché reste sans rapport ; sinon l'ancien résultat ne vaut plus.
        if scan.examined == 0, scan.unreadable == 0, report(for: documentId)?.loopCheck == nil { return true }
        // Langue changée pendant la recherche : réexamen aussitôt dans la nouvelle.
        defer { if language != .forDocument(documentId) { Task { await refreshLoops(documentId) } } }
        return update(documentId, creating: true) {
            $0.loopCheck = LoopCheck(date: started, scan: scan, language: language, previous: $0.loopCheck)
            $0.recordLoops(.init(date: started, kind: .search, pages: $0.loops.count))
        }
    }

    /// Réexamine seulement les pages repérées, revenues, ou dont un texte a changé depuis. Sans recherche gardée : rien à faire.
    func refreshLoops(_ documentId: String) async {
        let search = loopSearches[documentId]
        guard let before = report(for: documentId)?.loopCheck, progress?.documentId != documentId, !PageShift.isBusy(documentId) else { return }
        let started = Date(), language = OCRTargetLanguage.forDocument(documentId)
        let since = before.changes(language: language, now: started)
        let written: Set<Int>, texts: Int
        do {
            (written, texts) = try await Task.detached { try DocumentAITextStore.pagesWritten(since: since, documentId: documentId) }.value
        } catch {
            Diagnostics.failure("boucles_actualisation", zone: .analyse, error: error, documentId: documentId, once: true)
            if loopSearches[documentId] == search, before.late != true, report(for: documentId)?.loopCheck == before {
                update(documentId) { $0.loopCheck?.late = true }
            }
            return
        }
        let pages = written.union(before.pending ?? []).union(before.pages.map(\.page))
        guard !pages.isEmpty || before.late != nil || before.unreadable > 0 || before.examined != texts else { return }
        let found = await Self.scanLoops(pages.sorted(), documentId: documentId, language: language)
        guard !Task.isCancelled, loopSearches[documentId] == search, progress?.documentId != documentId, !PageShift.isBusy(documentId),
              var check = report(for: documentId)?.loopCheck, check == before else { return }
        // Langue changée pendant l'examen : ce résultat n'est plus celui du livre, on reprend dans la nouvelle.
        guard language == .forDocument(documentId) else { return await refreshLoops(documentId) }
        // Texte illisible : sa boucle connue reste, la recherche se dit incomplète, la prochaine ouverture réessaie.
        if found.unreadable > 0 {
            Diagnostics.failure("boucles_actualisation", zone: .analyse, error: CocoaError(.fileReadUnknown), documentId: documentId, once: true)
        }
        check.replace(pages, with: found, texts: texts, checked: before.checked)
        check.language = language
        guard !written.isEmpty || check != before else { return }
        check.checked = started
        update(documentId) { $0.loopCheck = check }
    }
}
