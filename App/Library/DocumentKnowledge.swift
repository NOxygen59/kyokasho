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

    /// Trois extraits : au quatrième, l'essai du 01/01/2027 ne trouvait rien de plus, et chacun retarde la réponse.
    private static let searchLimit = 3

    /// Le livre, lu une fois par question : les deux recherches s'en servent.
    static func search(_ document: LibraryDocument) -> BookSearch {
        BookSearch((0..<document.pageCount).compactMap { page in
            DocumentAITextStore.read(documentId: document.id, reader: ModelSpec.ovisocr2.id, page: page).map { (page: page, text: $0) }
        })
    }

    /// Une question qui nomme des pages n'est jamais remplacée par une recherche libre, même si aucune de ces pages n'existe ou n'est lue
    /// (revue Codex B1 : l'app le dit à l'utilisateur).
    static func passages(for document: LibraryDocument, request: BookChatPages.Request) -> [Passage] {
        request.pages.prefix(BookChatPages.maxPages).compactMap { page in pagePassage(document, page: page).map { Passage(page: page, text: $0.text, score: 100) } }
    }

    /// `query` : la question, puis les mots japonais de Qwen ; seuls les mots présents dans le manuel comptent. Score 2 : passage sûr.
    static func passages(in book: BookSearch, query: String) -> [Passage] {
        book.hits(for: query, limit: searchLimit).map { Passage(page: $0.page, text: $0.text, score: $0.isClear ? 2 : 1) }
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
