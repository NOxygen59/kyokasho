// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Traduction française choisie par NOxygen59 pour **un sens** d'un mot (ligne « FR » de la fiche, AV-UX-C-17).
public struct KeptWord: Codable, Equatable, Sendable {
    /// Sens consulté. Sans date de version du dictionnaire : une mise à jour qui garde le même texte garde le choix.
    /// `dictionary` et `text` vides : le mot lui-même, quand la fiche n'a aucun sens anglais.
    public struct Sense: Codable, Hashable, Sendable {
        public var expression: String
        public var reading: String
        public var dictionary: String
        public var text: String

        public init(expression: String, reading: String = "", dictionary: String = "", text: String = "") {
            self.expression = expression
            self.reading = reading
            self.dictionary = dictionary
            self.text = text
        }
    }

    /// Proposition, et la ou les questions qui l'ont donnée.
    public struct Choice: Codable, Hashable, Sendable {
        public var text: String
        public var english: Bool
        public var japanese: Bool

        public init(text: String, english: Bool, japanese: Bool) {
            self.text = text
            self.english = english
            self.japanese = japanese
        }
    }

    public var sense: Sense
    public var text: String
    /// Propositions d'alors : elles reviennent quand on touche le mot, sans relancer l'IA.
    public var choices: [Choice]

    public init(sense: Sense, text: String, choices: [Choice]) {
        self.sense = sense
        self.text = text
        self.choices = choices
    }

    /// Tapé au crayon : c'est sa traduction, même si l'IA avait proposé le même mot.
    public static func written(_ text: String, for sense: Sense, choices: [Choice]) -> KeptWord {
        KeptWord(sense: sense, text: text, choices: choices.filter { $0.text != text })
    }

    /// Choisi parmi les propositions de l'IA.
    public var isFromAI: Bool { choices.contains { $0.text == text } }

    /// L'anglais d'abord : plus souvent juste à l'essai (21 mots sur 30, contre 17). Deux réponses égales n'en font qu'une.
    public static func choices(english: String?, japanese: String?) -> [Choice] {
        if let english, let japanese, english.compare(japanese, options: .caseInsensitive) == .orderedSame { return [Choice(text: english, english: true, japanese: true)] }
        return [english.map { Choice(text: $0, english: true, japanese: false) },
                japanese.map { Choice(text: $0, english: false, japanese: true) }].compactMap { $0 }
    }

    /// Mots gardés pour cette graphie et cette lecture dont le sens n'est plus dans la fiche (dictionnaire mis à jour) :
    /// à reproposer, jamais à appliquer seuls. Même mot tapé pour un sens et choisi pour un autre : le tapé, c'est le sien.
    public static func orphans<Words: Sequence>(of sense: Sense, shown: Set<Sense>, in words: Words) -> [KeptWord] where Words.Element == KeptWord {
        var seen: Set<String> = []
        return words.filter {
            $0.sense.expression == sense.expression && !shown.contains($0.sense)
                && ($0.sense.reading == sense.reading || $0.sense.reading.isEmpty)
        }.sorted { ($0.text, $0.isFromAI ? 1 : 0) < ($1.text, $1.isFromAI ? 1 : 0) }.filter { seen.insert($0.text).inserted }
    }
}

/// Sens anglais d'une fiche, qu'un dictionnaire français réponde ou non : le menu « Traduire » les propose tous.
public enum EnglishSenses {
    /// Sens, et de quoi le demander à l'IA.
    public struct Place: Equatable, Sendable {
        /// Toute la définition : le moindre changement de texte en fait un autre sens.
        public let sense: KeptWord.Sense
        /// Ce qui part à l'IA : les gloses, sans les longues explications.
        public let question: String
    }

    /// Dictionnaire qui donne du français : catalogue, lexique fourni, ou langue dite dans le titre (« wty-ja-fr »).
    public static func isFrench(title: String) -> Bool {
        DictionaryCatalog.entry(forInstalledTitle: title)?.language == .french || BundledLexicon.language(forTitle: title) == .french
            || title.range(of: #"\bfr\b|french|fran[cç]ais"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Ce que dit déjà un dictionnaire français du mot consulté, rappelé en tête du menu.
    public static func french(in terms: [TermResult]) -> String? {
        guard let first = terms.first else { return nil }
        return terms.filter { $0.expression == first.expression && $0.reading == first.reading }.flatMap(\.definitions).lazy
            .filter { isFrench(title: $0.dictionaryTitle) }
            .map { GlossaryText.plain($0.glossaryJSON) }.first { !$0.isEmpty }
    }

    public static func french(in kanji: KanjiResult) -> String? {
        kanji.entries.first { isFrench(title: $0.dictionaryTitle) && !$0.meanings.isEmpty }?.meanings.joined(separator: ", ")
    }

    /// Texte surtout en lettres latines (et pas de kana/kanji) : anglais.
    public static func isEnglish(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 3 else { return false }
        return Double(letters.filter { $0.isASCII }.count) / Double(letters.count) > 0.8
    }

    /// Glose courte (« up ») d'un dictionnaire connu comme anglais : lettres latines seulement.
    private static func isLatin(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return !letters.isEmpty && letters.allSatisfy(\.isASCII)
    }

    /// Sens anglais du mot consulté : les résultats de même graphie que le premier.
    public static func places(in terms: [TermResult]) -> [Place] {
        guard let expression = terms.first?.expression else { return [] }
        var places: [Place] = []
        for term in terms where term.expression == expression {
            for definition in term.definitions {
                let title = definition.dictionaryTitle
                let entry = DictionaryCatalog.entry(forInstalledTitle: title)
                // Le français s'écrit lui aussi en lettres latines : son dictionnaire passerait pour de l'anglais.
                guard entry?.role != .names, !isFrench(title: title) else { continue }
                for found in texts(definition.glossaryJSON) where isEnglish(found.question) || (entry?.language == .english && isLatin(found.question)) {
                    places.append(Place(sense: KeptWord.Sense(
                        expression: term.expression, reading: term.reading, dictionary: DictionaryCatalog.baseTitle(title), text: found.text),
                        question: found.question))
                }
            }
        }
        return places
    }

    /// Sens à montrer dans le menu : deux dictionnaires qui disent la même chose (JMdict et Jitendex) ne font qu'une ligne.
    /// Toutes celles qui portent un mot gardé restent : on doit pouvoir le retirer.
    public static func distinct(_ places: [Place], kept: (KeptWord.Sense) -> Bool) -> [Place] {
        func glosses(_ place: Place) -> [String] {
            let list = place.question.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            return [place.sense.reading] + Set(list.prefix(4)).sorted()
        }
        return Dictionary(grouping: places.enumerated(), by: { glosses($0.element) }).values
            .sorted { $0[0].offset < $1[0].offset }
            .flatMap { same in
                var seen: Set<KeptWord.Sense> = []
                let mine = same.map(\.element).filter { kept($0.sense) && seen.insert($0.sense).inserted }
                return mine.isEmpty ? [same[0].element] : mine
            }
    }

    /// Sens anglais d'un kanji : un seul, celui du premier dictionnaire anglais. Le mot gardé reste rattaché au kanji
    /// lui-même (`Sense` sans dictionnaire ni texte), comme avant qu'un sens anglais lui soit associé.
    public static func places(in kanji: KanjiResult) -> [Place] {
        for entry in kanji.entries where !isFrench(title: entry.dictionaryTitle) {
            let question = entry.meanings.joined(separator: ", ")
            if isEnglish(question) {
                return [Place(sense: KeptWord.Sense(expression: kanji.character), question: question)]
            }
        }
        return []
    }

    /// Un texte par nœud `glossary` (Jitendex), dans l'ordre de la page, vides compris ; sinon un seul pour la définition,
    /// fait de ses gloses courtes (les longues sont des explications).
    static func texts(_ glossaryJSON: String) -> [(text: String, question: String)] {
        guard let items = try? JSONSerialization.jsonObject(with: Data(glossaryJSON.utf8)) as? [Any] else { return [] }
        var nodes: [Any] = []
        func search(_ node: Any?) {
            if let list = node as? [Any] { list.forEach(search) }
            guard let object = node as? [String: Any] else { return }
            if (object["data"] as? [String: Any])?["content"] as? String == "glossary" { nodes.append(object) } else { search(object["content"]) }
        }
        items.forEach(search)
        if nodes.isEmpty {
            let glosses = GlossaryText.items(glossaryJSON, links: true)
            let all = glosses.joined(separator: "; ")
            let short = glosses.filter { $0.count <= 80 }.prefix(4).joined(separator: "; ")
            return [(all, short.isEmpty ? all : short)]
        }
        return nodes.map { node in
            let glosses = (node as? [String: Any])?["content"] as? [Any] ?? [(node as? [String: Any])?["content"] ?? ""]
            let wrapped = glosses.map { ["type": "structured-content", "content": $0] as [String: Any] }
            let json = (try? JSONSerialization.data(withJSONObject: wrapped)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            let text = GlossaryText.items(json).joined(separator: "; ")
            return (text, text)
        }
    }

    /// Mot à mettre en carte : les traductions gardées passent devant les définitions.
    public static func term(_ term: TermResult, withFrench french: [String]) -> TermResult {
        guard !french.isEmpty, let first = term.definitions.first,
              let json = try? JSONEncoder().encode(french) else { return term }
        var term = term
        term.definitions.insert(.init(dictionaryId: first.dictionaryId, dictionaryTitle: "FR", tags: [], termTags: [], rules: [],
                                      glossaryJSON: String(decoding: json, as: UTF8.self), score: 0, sequence: 0), at: 0)
        return term
    }
}
