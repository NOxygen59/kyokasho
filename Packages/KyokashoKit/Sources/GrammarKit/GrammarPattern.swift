// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Motif de repérage d'un point de grammaire sur les mots de MeCab, écrit dans la fiche. Éléments séparés par des espaces :
/// `ない|無い` mot écrit ainsi · `<出来る>` forme de base · `{助詞-接続助詞}` catégorie (début) · `{動詞:連体形}` catégorie et forme.
/// Les trois se combinent (`て{助詞-接続助詞}`) ; `/` sépare deux écritures possibles (`{動詞:連体形}/の`). Devant un élément : `?` facultatif ; `!` le mot suivant n'est pas celui-là ;
/// `~` le mot précédent n'est pas celui-là. `(…)` est exigé mais n'est pas surligné. `^` et `$` : début et fin de phrase.
public struct GrammarPattern: Sendable, Equatable {
    struct Word: Sendable, Equatable {
        struct Tag: Sendable, Equatable { let pos, form: String }
        var surfaces: [String] = [], lemmas: [String] = [], tags: [Tag] = []

        func accepts(_ token: MeCab.Token) -> Bool {
            if !surfaces.isEmpty, !surfaces.contains(token.surface) { return false }
            if !lemmas.isEmpty, !lemmas.contains(token.lemma) { return false }
            guard !tags.isEmpty else { return true }
            let pos = token.pos.joined(separator: "-")
            return tags.contains { pos.hasPrefix($0.pos) && token.form.hasPrefix($0.form) }
        }
    }

    struct Element: Sendable, Equatable {
        enum Kind: Sendable, Equatable { case word, optional, notHere, notBefore, start, end }
        var kind = Kind.word
        var context = false
        var words: [Word] = []

        func accepts(_ token: MeCab.Token) -> Bool { words.contains { $0.accepts(token) } }
    }

    let elements: [Element]
    /// Mots écrits ou formes de base sans lesquels rien ne peut correspondre : un tri rapide avant la lecture mot à mot.
    private let keys: [Element]

    /// `nil` : motif mal écrit. Un test refuse une fiche dont un motif ne se lit pas.
    public init?(_ source: String) {
        var elements: [Element] = []
        for part in source.split(separator: " ") {
            guard let element = Self.element(String(part)) else { return nil }
            elements.append(element)
        }
        // Au moins un mot obligatoire et surligné, sinon le motif correspondrait partout.
        guard elements.contains(where: { $0.kind == .word && !$0.context }) else { return nil }
        self.elements = elements
        keys = elements.filter { $0.kind == .word && $0.words.allSatisfy { !$0.surfaces.isEmpty || !$0.lemmas.isEmpty } }
    }

    /// Faux quand un mot obligatoire manque à la phrase ; vrai ne promet rien.
    func canMatch(surfaces: Set<String>, lemmas: Set<String>) -> Bool {
        keys.allSatisfy { key in
            key.words.contains { word in
                (word.surfaces.isEmpty || word.surfaces.contains(where: surfaces.contains)) && (word.lemmas.isEmpty || word.lemmas.contains(where: lemmas.contains))
            }
        }
    }

    private static func element(_ source: String) -> Element? {
        var element = Element(), rest = Substring(source)
        if rest == "^" { element.kind = .start; return element }
        if rest == "$" { element.kind = .end; return element }
        switch rest.first {
        case "?": element.kind = .optional; rest.removeFirst()
        case "!": element.kind = .notHere; rest.removeFirst()
        case "~": element.kind = .notBefore; rest.removeFirst()
        default: break
        }
        if rest.first == "(" {
            guard rest.last == ")" else { return nil }
            element.context = true
            rest = rest.dropFirst().dropLast()
        }
        for source in rest.split(separator: "/") {
            guard let word = word(source) else { return nil }
            element.words.append(word)
        }
        return element.words.isEmpty ? nil : element
    }

    private static func word(_ source: Substring) -> Word? {
        var word = Word(), rest = source
        /// Retire `<…>` ou `{…}` de la fin et rend ses choix. `nil` : signe ouvert et mal fermé.
        func choices(_ open: Character, _ close: Character) -> [String]? {
            guard let start = rest.firstIndex(of: open) else { return [] }
            guard rest.last == close else { return nil }
            defer { rest = rest[..<start] }
            return rest[rest.index(after: start)...].dropLast().split(separator: "|").map(String.init)
        }
        guard let tags = choices("{", "}"), let lemmas = choices("<", ">"), !rest.contains(where: { "<>{}()".contains($0) }) else { return nil }
        word.tags = tags.map { tag in
            let halves = tag.split(separator: ":", maxSplits: 1).map(String.init)
            return Word.Tag(pos: halves[0], form: halves.count == 2 ? halves[1] : "")
        }
        word.lemmas = lemmas
        word.surfaces = rest.split(separator: "|").map(String.init)
        return word == Word() ? nil : word
    }

    /// Mots surlignés de chaque correspondance, sans chevauchement.
    func matches(in tokens: [MeCab.Token]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start = 0
        while start < tokens.count {
            if let marked = match(0, at: start, tokens, marked: nil), !marked.isEmpty {
                // La virgule qui suit 間 aide à reconnaître la tournure, elle n'en fait pas partie.
                let end = tokens[marked].lastIndex { $0.pos.first != "補助記号" }.map { $0 + 1 }
                out.append(marked.lowerBound..<(end ?? marked.upperBound))
                start = max(marked.upperBound, start + 1)
            } else {
                start += 1
            }
        }
        return out
    }

    private func match(_ index: Int, at position: Int, _ tokens: [MeCab.Token], marked: Range<Int>?) -> Range<Int>? {
        guard index < elements.count else { return marked }
        let element = elements[index]
        func next(_ position: Int, _ marked: Range<Int>?) -> Range<Int>? { match(index + 1, at: position, tokens, marked: marked) }
        switch element.kind {
        case .start: return position == 0 ? next(position, marked) : nil
        case .end: return position == tokens.count || tokens[position].pos.prefix(2) == ["補助記号", "句点"] ? next(position, marked) : nil
        case .notHere: return position < tokens.count && element.accepts(tokens[position]) ? nil : next(position, marked)
        case .notBefore: return position > 0 && element.accepts(tokens[position - 1]) ? nil : next(position, marked)
        case .word, .optional:
            if position < tokens.count, element.accepts(tokens[position]) {
                let grown = element.context ? marked : (marked?.lowerBound ?? position)..<(position + 1)
                if let found = next(position + 1, grown) { return found }
            }
            return element.kind == .optional ? next(position, marked) : nil
        }
    }
}
