// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Les phrases des livres où chaque mot est lu, dans l'ordre où les montrer. Relevées une fois, avec le reste de l'étagère : un mot rare
/// ne fait plus parcourir tous les livres à l'ouverture de sa page.
public struct StudyExamples: Sendable {
    public typealias Found = (book: StudyBook, sentence: StudySentence, mark: Range<Int>?)
    private let books: [StudyBook]
    /// Par mot : le rang du livre, puis celui de la phrase.
    private let places: [String: [(book: Int32, sentence: Int32)]]

    /// Le livre le plus facile d'abord, et le livre de mots avant les autres : sa phrase est faite pour ce mot.
    public init(_ unordered: [StudyBook] = []) {
        books = unordered.sorted { ($1.level, $0.isWordList ? 0 : 1) < ($0.level, $1.isWordList ? 0 : 1) }
        var places: [String: [(book: Int32, sentence: Int32)]] = [:]
        for (rank, book) in books.enumerated() {
            // Un livre de mots écrit souvent sa phrase tout en kana : l'analyseur n'y retrouve pas toujours le mot, le livre si.
            let own = Dictionary(grouping: book.entries, by: \.sentence).mapValues { Set($0.map(\.base)) }
            for (place, sentence) in book.sentences.enumerated() {
                for base in Set(sentence.words.map(\.base)).subtracting(StudySpelling.tools).union(own[sentence.id] ?? []) {
                    places[base, default: []].append((Int32(rank), Int32(place)))
                }
            }
        }
        self.places = places
    }

    /// Les `limit` premières que `isWanted` accepte, et la place du mot dans chacune.
    public func sentences(with base: String, limit: Int, where isWanted: (StudyBook, StudySentence) -> Bool) -> [Found] {
        var out: [Found] = []
        for place in places[base] ?? [] {
            let book = books[Int(place.book)], sentence = book.sentences[Int(place.sentence)]
            guard isWanted(book, sentence) else { continue }
            let word = sentence.words.first { $0.base == base }
            out.append((book, sentence, word.map { $0.start..<max($0.end, $0.tail) }
                ?? book.entries.first { $0.base == base && $0.sentence == sentence.id }.flatMap { StudySpelling.place(of: base, reading: $0.reading, in: sentence.ja) }))
            if out.count == limit { return out }
        }
        return out
    }
}
