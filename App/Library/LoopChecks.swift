// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import OCRKit

/// Pages en boucle d'un livre : recherche gardée dans son rapport, tenue à jour sans tout relire.
extension DocumentAnalysisService {
    /// Examine ces pages (lecture seule, hors du fil principal). Fichier absent = page pas encore lue ou traduite : absence
    /// normale, silencieuse. Texte brut du lecteur, jamais la correction à la main (revue Codex B2).
    nonisolated static func scanLoops(_ pages: [Int], documentId: String) async -> RepetitionDetector.Scan {
        let scan = Task.detached(priority: .userInitiated) {
            RepetitionDetector.scan(
                pages: pages, readers: [ModelSpec.ovisocr2.id] + AIPageFile.translationReaders, ocrReader: ModelSpec.ovisocr2.id,
                read: { try DocumentAITextStore.rawRead(documentId: documentId, reader: $1, page: $0) },
                corrected: { DocumentAITextStore.hasCorrection(documentId: documentId, page: $0) },
                cancelled: { Task.isCancelled })
        }
        let found = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        // Revue Codex B2 (passage 2) : une page corrigée pendant la recherche perd sa lecture Ovis à la publication.
        return found.dropping(reader: ModelSpec.ovisocr2.id) { DocumentAITextStore.hasCorrection(documentId: documentId, page: $0) }
    }

    /// Recherche complète finie. `started` : un texte écrit pendant la recherche sera réexaminé. Faux : rien n'est publié,
    /// la recherche est périmée (`search`, voir `beginLoopSearch`) ou le rapport n'a pas pu être enregistré.
    func recordLoopSearch(_ scan: RepetitionDetector.Scan, started: Date, search: Int, documentId: String) -> Bool {
        guard loopSearches[documentId] == search, !PageShift.isBusy(documentId) else { return false }
        // Aucun texte : un livre jamais cherché reste sans rapport ; sinon l'ancien résultat ne vaut plus.
        if scan.examined == 0, scan.unreadable == 0, report(for: documentId)?.loopCheck == nil { return true }
        return update(documentId, creating: true) {
            $0.loopCheck = LoopCheck(date: started, scan: scan)
            $0.recordLoops(.init(date: started, kind: .search, pages: $0.loops.count))
        }
    }

    /// Réexamine seulement les pages repérées, revenues, ou dont un texte a changé depuis. Sans recherche gardée : rien à faire.
    func refreshLoops(_ documentId: String) async {
        let search = loopSearches[documentId]
        guard let before = report(for: documentId)?.loopCheck, progress?.documentId != documentId, !PageShift.isBusy(documentId) else { return }
        let started = Date()
        let changed: Set<Int>
        do {
            changed = try await Task.detached { try DocumentAITextStore.pagesWritten(since: before.checked, documentId: documentId) }.value
                .union(before.pending ?? [])
        } catch {
            Diagnostics.failure("boucles_actualisation", zone: .analyse, error: error, documentId: documentId, once: true)
            if loopSearches[documentId] == search, before.late != true, report(for: documentId)?.loopCheck == before {
                update(documentId) { $0.loopCheck?.late = true }
            }
            return
        }
        let pages = changed.union(before.pages.map(\.page))
        guard !pages.isEmpty || before.late != nil else { return }
        let found = await Self.scanLoops(pages.sorted(), documentId: documentId)
        guard !Task.isCancelled, loopSearches[documentId] == search, progress?.documentId != documentId, !PageShift.isBusy(documentId),
              var check = report(for: documentId)?.loopCheck, check == before else { return }
        if found.unreadable > 0 {
            // L'ancien résultat reste, dit incomplet ; `checked` ne bouge pas, la prochaine ouverture réessaie.
            Diagnostics.failure("boucles_actualisation", zone: .analyse, error: CocoaError(.fileReadUnknown), documentId: documentId, once: true)
            check.late = true
            guard check != before else { return }
        } else {
            check.replace(pages, with: found, checked: started)
            guard !changed.isEmpty || check.pages != before.pages || before.late != nil else { return }
        }
        update(documentId) { $0.loopCheck = check }
    }
}
