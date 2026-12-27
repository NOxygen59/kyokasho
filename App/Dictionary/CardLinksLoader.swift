// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import GLMOCRKit
import OCRKit
import ReaderCore
import UIKit

/// Les livres, vus d'une fiche du dictionnaire : où chercher ses phrases, et comment aller à une page.
struct BookShelf {
    let app: AppModel
    /// Appelé une fois la fiche fermée.
    let open: (_ documentId: String, _ page: Int) -> Void
}

/// Une phrase d'un livre où le mot a été lu.
struct WordSighting: Sendable {
    let documentId: String, page: Int, text: String
    let mark: Range<String.Index>
}

/// Textes des livres déjà lus par l'IA (ou corrigés à la main), gardés deux minutes : passer d'un mot à l'autre ne rouvre pas des
/// milliers de fichiers. Au-delà de `limit`, un livre est lu sans être gardé : la mémoire reste bornée. Les pages qui n'ont qu'un OCR n'y sont pas, comme dans l'onglet « Exemples ».
actor BookTexts {
    static let shared = BookTexts()
    static let lifetime: TimeInterval = 120
    /// Octets de texte gardés, tous livres réunis (une page : 2 à 4 Ko).
    static let limit = 24_000_000

    private struct Page { let number: Int, text: String }
    private var books: [String: (read: Date, changed: Date?, size: Int, pages: [Page])] = [:]
    private var cleaning: Task<Void, Never>?

    private init() {
        Task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification) { await self.forget() }
        }
    }

    private func forget() { books = [:] }

    /// Un livre n'est gardé que lu en entier, et tant qu'aucune page n'est lue, corrigée ou effacée depuis (date de son dossier).
    private func pages(of id: String) throws -> [Page] {
        try Task.checkCancellation()
        let numbers: [Int], changed: Date?
        do {
            changed = try DocumentAITextStore.folder.appendingPathComponent(id, isDirectory: true)
                .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let kept = books[id], kept.changed == changed, kept.read.timeIntervalSinceNow > -Self.lifetime { return kept.pages }
            books[id] = nil
            numbers = try DocumentAITextStore.readPages(documentId: id)
        } catch where DiagnosticFileError.isMissing(error) {
            return [] // aucune page lue par l'IA
        } catch {
            Diagnostics.failure("lectures_ia_liste", zone: .dictionnaire, error: error, documentId: id, once: true)
            return []
        }
        var pages: [Page] = [], size = 0, isWhole = true
        for number in numbers {
            try Task.checkCancellation()
            do {
                guard let text = try DocumentAITextStore.ovisReadForExport(documentId: id, page: number) else { continue }
                pages.append(Page(number: number, text: ReservedSentences.hide(text, documentId: id, page: number)))
                size += text.utf8.count
            } catch {
                Diagnostics.failure("lectures_ia_liste", zone: .dictionnaire, error: error, documentId: id, once: true)
                isWhole = false
            }
        }
        guard isWhole, books.values.reduce(size, { $0 + $1.size }) <= Self.limit else { return pages }
        books[id] = (Date(), changed, size, pages)
        cleaning?.cancel()
        cleaning = Task {
            do { try await Task.sleep(nanoseconds: UInt64(Self.lifetime * 1e9)) } catch { return } // seule erreur : l'annulation
            forget()
        }
        return pages
    }

    /// Nombre de pages où le mot est écrit, conjugué ou non, et douze phrases au plus, une par page, dans l'ordre de `ids`.
    func sightings(of word: String, in ids: [String]) throws -> (pages: Int, sightings: [WordSighting]) {
        var count = 0, found: [WordSighting] = []
        for id in ids {
            for page in try pages(of: id) {
                try Task.checkCancellation()
                guard WordExamples.has(word, in: page.text) else { continue }
                count += 1
                guard found.count < 12, let text = WordExamples.sentences(in: page.text, with: word).first(where: { text in !found.contains { $0.text == text } }),
                      let mark = WordExamples.place(of: word, in: text) else { continue }
                found.append(WordSighting(documentId: id, page: page.number, text: text, mark: mark))
            }
        }
        return (count, found)
    }

    /// Ceux de ces mots, tous écrits avec `kanji`, qui sont dans un livre. Seul le voisinage de ce kanji est comparé.
    func known(_ words: [String], with kanji: Character, in ids: [String]) throws -> Set<String> {
        var around: Set<String> = [] // copies courtes : un extrait garderait en mémoire toute sa page
        for id in ids {
            for page in try pages(of: id) {
                try Task.checkCancellation()
                var rest = page.text[...]
                while let place = rest.firstIndex(of: kanji) {
                    let start = page.text.index(place, offsetBy: -8, limitedBy: page.text.startIndex) ?? page.text.startIndex
                    let end = page.text.index(place, offsetBy: 9, limitedBy: page.text.endIndex) ?? page.text.endIndex
                    around.insert(String(page.text[start..<end]))
                    rest = page.text[page.text.index(after: place)...]
                }
            }
        }
        let text = around.joined(separator: "\n")
        return try Set(words.filter { try Task.checkCancellation(); return WordExamples.has($0, in: text) })
    }
}

extension LookupSession {
    /// Kanjis, phrases des livres et mots proches d'une page de la fiche, posés dans la page sans la recharger.
    struct Links {
        var rows: [String: String] = [:]
        var sightings: [WordSighting] = []
        /// Faux tant que les livres n'ont pas été lus : une lecture interrompue reprend au retour sur la page.
        var isComplete = false
    }

    /// Tracés et composants (KanjiVG) rangés dans le paquet ; `nil` dans une compilation qui ne les a pas.
    nonisolated private static let drawings: KanjiDrawings? = {
        guard let url = Bundle.main.url(forResource: "kanjivg", withExtension: "tsv") else { return nil }
        do { return KanjiDrawings(try Data(contentsOf: url, options: .mappedIfSafe)) } catch {
            Diagnostics.failure("kanji_traces_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true)
            return nil
        }
    }()

    /// Page qui attend ses liens ; `nil` : elle n'en a pas (formes, exemples, mot français, recherche en cours).
    var linksKey: String? {
        switch current {
        case .terms(_, let results)? where tab == .word:
            return results.first.flatMap { JapaneseHeadword($0.expression) == nil ? nil : "\(pageID)|\($0.id)" }
        case .kanji(let kanji)?: return "\(pageID)|\(kanji.character)"
        default: return nil
        }
    }

    /// Lit d'abord les dictionnaires (quelques millisecondes), puis les livres. Annulée si la page change.
    func loadLinks(from shelf: BookShelf?) async {
        guard let key = linksKey, links[key]?.isComplete != true, let database = dictionary.database, let page = current else { return }
        let excluded = dictionary.lookupOptions.excludedDictionaryIds
        let maker = CardLinks(database: database, dictionaries: dictionary.dictionaries.filter { !excluded.contains($0.id ?? -1) })
        let renderer = dictionary.renderer()
        // Le livre ouvert d'abord.
        let app = shelf?.app, open = app?.openDocumentId, trashed = app?.trashedDocumentIds ?? []
        let documents = (app?.documents ?? []).filter { !trashed.contains($0.id) && !$0.isInMangaSpace }
        let ids = documents.map(\.id).filter { $0 == open } + documents.map(\.id).filter { $0 != open }
        do {
            switch page {
            case .terms(_, let results):
                guard let term = results.first else { return }
                let rows = try await Self.reading { renderer.rows(try maker.links(of: term)) }
                links[key] = Links(rows: rows)
                guard !ids.isEmpty, WordExamples.canBeFound(term.expression), await dwelled() else { return }
                let found = try await BookTexts.shared.sightings(of: term.expression, in: ids)
                try Task.checkCancellation()
                let quotes = found.sightings.compactMap { sighting -> BookQuote? in
                    guard let document = documents.first(where: { $0.id == sighting.documentId }) else { return nil }
                    let label = document.pageLabel(sighting.page)
                    return BookQuote(text: sighting.text, mark: sighting.mark, place: "\(document.title) · p. \(label)", open: String(localized: "Ouvrir la p. \(label)"))
                }
                links[key] = Links(rows: rows.merging(renderer.row(quotes, pages: found.pages)) { $1 }, sightings: found.sightings, isComplete: true)
            case .kanji(let kanji):
                let found = try await Self.reading { try maker.links(of: kanji, drawing: Self.drawings?.drawing(of: kanji.character)) }
                // La liste des mots attend les livres : posée avant, elle changerait d'ordre sous le doigt. Au survol, elle vient
                // tout de suite et reste telle quelle, sans les livres : le pointeur est souvent déjà passé du mot à la fiche.
                let waits = !hovered && !ids.isEmpty && !found.words.isEmpty
                links[key] = Links(rows: renderer.rows(found, known: waits ? nil : []))
                guard waits, let character = kanji.character.first else { return }
                let known = try await BookTexts.shared.known(found.words.map(\.expression), with: character, in: ids)
                try Task.checkCancellation()
                links[key] = Links(rows: renderer.rows(found, known: known), isComplete: true)
            case .loading: return
            }
        } catch is CancellationError {
            return
        } catch {
            Diagnostics.failure("fiche_liens_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true)
        }
    }

    /// Hors du fil principal, arrêté avec la page qui le demande.
    private static func reading<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated) { try work() }
        let found = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        return found
    }
}
