// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import Foundation
import GrammarKit
import YomitanKit

/// Fiches de l'app jointes à une question du chat général, pour les mots et les tournures qu'elle nomme. Essai du 01/01/2027, sept lectures
/// demandées : six justes avec elles, une sans. Les mots d'une phrase entière n'en reçoivent pas, ni une question sur un livre : la réponse y
/// devenait moins bonne.
enum ChatCards {
    @MainActor static func context(for question: String, _ dictionary: DictionaryModel?) async -> String? {
        let runs = question.split { !JapaneseText.isJapanese($0) && !"〜～".contains($0) }.map(String.init)
        guard !runs.isEmpty, let dictionary, let database = dictionary.database else { return nil }
        let ids = dictionary.activeTermDictionaryIds
        return await Task.detached(priority: .userInitiated) { () -> String? in
            var words: [String] = [], lines: [String] = []
            do {
                let whole = Set(try database.terms(matching: runs, dictionaryIds: ids, withGlossary: false).map(\.expression))
                for run in runs.prefix(20) {
                    let points = GrammarBook.shared.named(in: run)
                    lines += points.map { "\($0.title) (grammaire) : \($0.meaning). \($0.explanation)" }
                    // Ni は, qui serait « oui », ni のに, que sa fiche de grammaire explique mieux.
                    if points.isEmpty, whole.contains(run), run.count > 1 || run.contains(where: { !("ぁ"..."ヿ").contains($0) }) { words.append(run) }
                }
                var seen: Set<String> = []
                words = Array(words.filter { seen.insert($0).inserted }.prefix(12))
                // 一日 se lit いちにち ou ついたち : les deux lectures les plus courantes, sans les rares.
                var scores: [String: [String: Int]] = [:]
                for row in try database.terms(matching: words, dictionaryIds: ids, withGlossary: false) where row.reading.allSatisfy({ ("ぁ"..."ヿ").contains($0) }) {
                    let reading = row.reading.isEmpty ? row.expression : row.reading
                    scores[row.expression, default: [:]][reading] = max(row.score, scores[row.expression]?[reading] ?? .min)
                }
                for word in words {
                    let readings = (scores[word] ?? [:]).sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                    let common = readings.filter { $0.value > 0 }
                    let shown = (common.isEmpty ? readings : common).prefix(2).map { (expression: word, reading: $0.key) }
                    let found = try database.lexiconWords(dictionaryIds: ids, entries: shown)
                    // Une seule ligne par mot, la lecture la plus courante d'abord.
                    let senses = shown.compactMap { entry in
                        found.first { $0.reading == entry.reading || entry.reading == word }.flatMap { $0.summary(.french) ?? $0.summary(.english) }.map { "\(entry.reading), \($0)" }
                    }
                    if !senses.isEmpty { lines.append("\(word) : " + senses.joined(separator: " ; ou bien ")) }
                }
            } catch {
                Diagnostics.failure("chat_fiches", zone: .chat, error: error, documentId: nil, once: true)
            }
            lines = lines.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
            guard !lines.isEmpty else { return nil }
            return "Fiches du dictionnaire de l'app, sûres : suis leurs lectures et leurs sens, et dis que tu n'es pas certain de ce qui n'y est pas.\n"
                + lines.prefix(16).map { "- " + $0.prefix(240) }.joined(separator: "\n")
        }.value
    }
}
