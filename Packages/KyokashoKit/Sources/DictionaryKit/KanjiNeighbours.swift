// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB

/// Kanjis qui se ressemblent, à l'œil ou à l'oreille : les mauvaises réponses d'une question d'écriture. Seulement les kanjis
/// d'usage courant (jōyō), lus une fois dans le dictionnaire de kanji.
public struct KanjiNeighbours: Sendable {
    private struct Entry: Sendable { let sounds: Set<String>, parts: Set<Character>, strokes: Int }
    private let entries: [Character: Entry]
    private let bySound: [String: [Character]], byPart: [Character: [Character]]

    /// - Parameter drawings: composants des kanjis ; sans eux, seul le son rapproche deux kanjis.
    public init(database: DictionaryDatabase, dictionaryIds: Set<Int64>, drawings: KanjiDrawings?) throws {
        let parts = drawings?.allParts() ?? [:]
        let rows = try database.writer.read { db in
            try Row.fetchAll(db, sql: "SELECT dictionaryId, character, onyomi, stats FROM kanji WHERE instr(tags, 'jouyou') > 0").map { ($0[0] as Int64, $0[1] as String, $0[2] as String, $0[3] as String) }
        }
        var entries: [Character: Entry] = [:]
        for (id, text, onyomi, stats) in rows where dictionaryIds.contains(id) {
            guard let character = text.first, text.count == 1, entries[character] == nil else { continue }
            let sounds = onyomi.split(separator: " ").map { String($0).replacingOccurrences(of: "-", with: "").applyingTransform(.hiraganaToKatakana, reverse: true) ?? "" }
            let strokes = (try? JSONDecoder().decode([String: String].self, from: Data(stats.utf8)))?["strokes"].flatMap { Int($0) } ?? 0
            entries[character] = Entry(sounds: Set(sounds.filter { !$0.isEmpty }), parts: parts[character] ?? [], strokes: strokes)
        }
        self.entries = entries
        var bySound: [String: [Character]] = [:], byPart: [Character: [Character]] = [:]
        for (character, entry) in entries {
            for sound in entry.sounds { bySound[sound, default: []].append(character) }
            for part in entry.parts { byPart[part, default: []].append(character) }
        }
        (self.bySound, self.byPart) = (bySound, byPart)
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// Lectures on, en hiragana.
    public func sounds(_ character: Character) -> [String] { entries[character]?.sounds.sorted() ?? [] }

    /// Le plus facile à confondre d'abord : même composant et même son (講, 購), puis l'un des deux, à nombre de traits proche.
    public func lookalikes(_ character: Character, limit: Int = 8) -> [Character] {
        guard let entry = entries[character] else { return [] }
        let near = Set(entry.sounds.flatMap { bySound[$0] ?? [] } + entry.parts.flatMap { byPart[$0] ?? [] }).subtracting([character])
        return near.map { other -> (Character, Double) in
            let them = entries[other]!
            // Un composant rare (冓) rapproche plus que 口 ou 木, présents partout.
            let shared = entry.parts.intersection(them.parts).reduce(0.0) { $0 + 4 / Double(max(2, byPart[$1]?.count ?? 2)).squareRoot() }
            let score = shared + (entry.sounds.isDisjoint(with: them.sounds) ? 0 : 1) - Double(abs(entry.strokes - them.strokes)) / 10
            return (other, score)
        }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(limit).map(\.0)
    }
}

extension KanjiDrawings {
    /// Composants de tous les kanjis, en une lecture du fichier.
    func allParts() -> [Character: Set<Character>] {
        var out: [Character: Set<Character>] = [:]
        for line in String(decoding: raw, as: UTF8.self).components(separatedBy: "\n").dropFirst() {
            let fields = line.components(separatedBy: "\t")
            guard fields.count == 3, fields[0].count == 1, let kanji = fields[0].first else { continue }
            out[kanji] = Set(fields[1].components(separatedBy: " ").compactMap(\.last))
        }
        return out
    }
}
