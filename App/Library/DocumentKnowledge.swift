// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GLMOCRKit
import OCRKit
import ReaderCore

/// Recherche locale dans les pages déjà lues par OvisOCR2. Aucun PDF ni modèle n'est relu ici.
enum DocumentKnowledge {
    struct Passage: Sendable {
        let page: Int
        let text: String
        let score: Int
    }

    static func readCount(_ document: LibraryDocument) -> Int {
        (0..<document.pageCount).filter { isRead(document, page: $0) }.count
    }

    private static func isRead(_ document: LibraryDocument, page: Int) -> Bool {
        let file = DocumentAnalysisService.rawURL(document.id, ModelSpec.ovisocr2.id, page)
        return ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > 0
    }

    /// Une page lue suffit : exiger tout le livre fermait le chat pour toujours dès qu'une page échouait (recette 1.8.0). Le
    /// chat dit lui-même quelles pages demandées n'ont pas encore de lecture.
    static func isReady(_ document: LibraryDocument) -> Bool {
        (0..<document.pageCount).contains { isRead(document, page: $0) }
    }

    /// La reformulation japonaise vient de Qwen ; seuls les mots effectivement présents dans le manuel comptent.
    static func passages(for document: LibraryDocument, question: String, japaneseTerms: String,
                         limit: Int = BookChatPages.maxPages) -> [Passage] {
        let terms = searchTerms(question + " " + japaneseTerms)
        // Revue Codex B1 : une question qui nomme des pages n'est jamais remplacée par une recherche libre, même si
        // aucune de ces pages n'existe ou n'est lue (l'app le dit à l'utilisateur).
        let request = pageRequest(question, document: document)
        if request.explicit {
            return request.pages.prefix(limit).compactMap { page in
                guard let content = DocumentAITextStore.read(documentId: document.id, reader: ModelSpec.ovisocr2.id, page: page),
                      !content.isEmpty else { return nil }
                return Passage(page: page, text: String(content.prefix(3500)), score: 100)
            }
        }
        var matches: [Passage] = []
        for page in 0..<document.pageCount {
            guard let content = DocumentAITextStore.read(documentId: document.id, reader: ModelSpec.ovisocr2.id, page: page) else { continue }
            let blocks = content.components(separatedBy: "\n\n")
            for block in blocks {
                let clean = block.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let normalized = clean.folding(options: String.CompareOptions([.caseInsensitive, .diacriticInsensitive]), locale: .current)
                let score = terms.reduce(0) { $0 + (normalized.contains($1) ? max(1, $1.count / 2) : 0) }
                if score > 0 {
                    let hit = terms.first { normalized.contains($0) }
                    let start = hit.flatMap { clean.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }
                        .flatMap { clean.index($0.lowerBound, offsetBy: -150, limitedBy: clean.startIndex) } ?? clean.startIndex
                    let end = clean.index(start, offsetBy: 700, limitedBy: clean.endIndex) ?? clean.endIndex
                    matches.append(Passage(page: page, text: String(clean[start..<end]), score: score))
                }
            }
        }
        // Éviter que cinq paragraphes de la même page masquent les autres sources.
        var selected: [Passage] = []
        for passage in matches.sorted(by: { $0.score == $1.score ? $0.page < $1.page : $0.score > $1.score }) {
            if !selected.contains(where: { $0.page == passage.page }) { selected.append(passage) }
            if selected.count == limit { break }
        }
        return selected
    }

    private static func searchTerms(_ input: String) -> [String] {
        let folded = input.folding(options: String.CompareOptions([.caseInsensitive, .diacriticInsensitive]), locale: .current)
        return Array(Set(folded.split { $0.isWhitespace || $0.isPunctuation }.map(String.init)
            .filter { $0.count >= 2 && !["page", "pages", "comment", "faire", "dans", "avec", "pour", "quel", "quelle", "what", "the", "les", "des", "une", "est"].contains($0) }))
            .sorted { $0.count > $1.count }
    }

    /// Recette 1.5.6 (5.3) : la page affichée sert d'extrait quand la recherche ne trouve rien, pour que l'IA sache
    /// ce que l'utilisateur regarde (une page pas encore lue n'en donne aucun).
    static func pagePassage(_ document: LibraryDocument, page: Int) -> Passage? {
        guard let content = DocumentAITextStore.read(documentId: document.id, reader: ModelSpec.ovisocr2.id, page: page),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Passage(page: page, text: String(content.prefix(3500)), score: 0)
    }

    /// Pages nommées dans la question, dans l'ordre, intervalles dépliés (« page 53 à la 54 » : PLAN-CHAT-LIVRE-001 E1),
    /// avec celles qui manquent et le dépassement du plafond (revue Codex B1).
    static func pageRequest(_ question: String, document: LibraryDocument) -> BookChatPages.Request {
        BookChatPages.request(in: question, pageCount: document.pageCount, label: document.pageLabel)
    }
}
