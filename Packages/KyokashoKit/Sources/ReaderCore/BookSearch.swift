// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Les pages d'un manuel qui parlent d'une question (chat du livre). Essai du 01/01/2027 sur un vrai manuel, dix questions : la bonne page
/// en tête 5 fois au lieu de 2. Un mot rare compte plus qu'un mot partout (種類), et la page entière plus qu'un paragraphe seul.
public struct BookSearch: Sendable {
    public struct Hit: Equatable, Sendable {
        public let page: Int, text: String
        /// Assez de mots trouvés pour s'y fier ; sinon l'app cherche encore.
        public let isClear: Bool
    }

    private struct Block: Sendable {
        let text: String, folded: [UInt8], words: Set<String>

        /// `String.contains` prenait dix fois plus de temps sur un manuel entier.
        func holds(_ term: [UInt8]) -> Bool {
            folded.withUnsafeBytes { text in term.withUnsafeBytes { memmem(text.baseAddress!, text.count, $0.baseAddress!, $0.count) != nil } }
        }
    }
    private let pages: [(page: Int, blocks: [Block])]

    /// `pages` : numéro et texte lu, paragraphes séparés par une ligne vide.
    public init(_ pages: [(page: Int, text: String)]) {
        self.pages = pages.map { page, text in
            (page, text.components(separatedBy: "\n\n").compactMap { block in
                let text = block.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : Block(text: text, folded: Array(text.lowercased().utf8), words: Set(Self.latin(text)))
            })
        }
    }

    /// Mots japonais : suites de kanji ou de katakana, sans les particules autour. Un signe seul se trouve partout.
    static func japanese(_ text: String) -> [String] {
        var runs: [String] = [], kind = 0
        for character in text.lowercased() {
            let scalar = character.unicodeScalars.first!.value
            let next = (0x3400...0x9FFF).contains(scalar) || scalar == 0x3005 ? 1 : (0x30A1...0x30FA).contains(scalar) || (scalar == 0x30FC && kind == 2) ? 2 : 0
            if next != 0, next == kind { runs[runs.count - 1].append(character) } else if next != 0 { runs.append(String(character)) }
            kind = next
        }
        return runs.filter { $0.count >= 2 }
    }

    /// Mots en lettres latines, comparés entiers : « sol » n'est pas dans « resolution ».
    static func latin(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            .filter { $0.count >= 4 && $0.unicodeScalars.allSatisfy(\.isASCII) && !stopWords.contains($0) }
    }
    private static let stopWords: Set<String> = ["page", "pages", "comment", "faire", "dans", "avec", "pour", "quel", "quels", "quelle", "quelles", "what", "which", "that",
                                                 "this", "with", "from", "sont", "sans", "plus", "cette", "leur", "leurs", "entre", "quoi", "utiliser", "expliquer", "explique"]

    public func hits(for query: String, limit: Int, length: Int = 700) -> [Hit] {
        let japanese = Set(Self.japanese(query)), latin = Set(Self.latin(query))
        var weights: [String: Double] = [:]
        /// Mots trouvés dans chaque paragraphe, page après page.
        var matches = pages.map { [Set<String>](repeating: [], count: $0.blocks.count) }
        let total = Double(matches.reduce(0) { $0 + $1.count })
        func look(for term: String, factor: Double, _ isIn: (Block) -> Bool) {
            var count = 0
            for page in pages.indices {
                for block in pages[page].blocks.indices where isIn(pages[page].blocks[block]) {
                    matches[page][block].insert(term)
                    count += 1
                }
            }
            if count > 0 { weights[term] = log(1 + total / Double(1 + count)) * factor }
        }
        func look(for term: String, factor: Double) {
            let bytes = Array(term.utf8)
            look(for: term, factor: factor) { $0.holds(bytes) }
        }
        for term in japanese { look(for: term, factor: Double(term.count) / 2) }
        // Les morceaux d'un mot composé absent (音響絶縁) retrouvent ses voisins, pour moins.
        let pieces = Set(japanese.filter { $0.count > 2 }.flatMap { term in zip(term, term.dropFirst()).map { String([$0, $1]) } })
        for piece in pieces.subtracting(japanese) { look(for: piece, factor: 0.3) }
        for term in latin { look(for: term, factor: 1) { $0.words.contains(term) } }
        func score(_ words: Set<String>) -> Double { words.reduce(0) { $0 + (weights[$1] ?? 0) } }

        var found: [(score: Double, hit: Hit)] = []
        for (index, page) in pages.enumerated() {
            let scores = matches[index].map(score)
            guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] > 0 else { continue }
            let whole = matches[index].reduce(into: Set<String>()) { $0.formUnion($1) }, words = whole.filter { japanese.contains($0) || latin.contains($0) }
            found.append((scores[best] + score(whole) / 2,
                          Hit(page: page.page, text: Self.passage(page.blocks, around: best, matches[index][best].max { (weights[$0] ?? 0) < (weights[$1] ?? 0) }, length),
                              isClear: words.count >= 2 || words.contains { $0.count >= 4 && japanese.contains($0) })))
        }
        return found.sorted { $0.score == $1.score ? $0.hit.page < $1.hit.page : $0.score > $1.score }.prefix(limit).map(\.hit)
    }

    /// Le meilleur paragraphe, coupé autour du mot le plus rare s'il est long, suivi puis précédé de ses voisins s'il est court.
    private static func passage(_ blocks: [Block], around best: Int, _ rarest: String?, _ length: Int) -> String {
        var text = blocks[best].text, next = best + 1
        if text.count > length {
            let start = rarest.flatMap { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) }
                .flatMap { text.index($0.lowerBound, offsetBy: -150, limitedBy: text.startIndex) } ?? text.startIndex
            return String(text[start...].prefix(length))
        }
        while text.count < length, next < blocks.count { text += "\n\n" + blocks[next].text; next += 1 }
        // Deux signes pour la ligne vide, un au moins pour le texte.
        if text.count + 2 < length, best > 0 { text = blocks[best - 1].text.suffix(length - text.count - 2) + "\n\n" + text }
        return String(text.prefix(length))
    }
}
