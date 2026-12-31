// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import YomitanKit

/// Phrase d'exemple de l'onglet « Exemples » : tirée d'un dictionnaire (Jitendex, Wiktionnaire) ou du livre ouvert.
public struct ExampleSentence: Equatable, Sendable {
    /// Phrase sans ses lectures : ce qui part à l'IA, et ce qui reconnaît un doublon.
    public let text: String
    /// Écrite en petit sous la phrase.
    public let source: String
    let dictionary: String
    let dictionaryId: Int64
    /// Nœuds Yomitan (JSON) de la phrase et de sa traduction : lectures et mot en couleur sont gardés.
    let sentence: String
    let translation: String?

    /// Ni traduction, ni traduction en français : l'IA peut la donner.
    public var needsFrench: Bool { translation == nil || !EnglishSenses.isFrench(title: dictionary) }

    /// Phrase trouvée dans le livre. Même forme que celle d'un dictionnaire : elle reçoit ses lectures au même endroit.
    public static func book(_ text: String, source: String) -> ExampleSentence {
        let node: [String: Any] = ["tag": "div", "data": ["content": WordExamples.sentenceNode], "content": text]
        return ExampleSentence(text: text, source: source, dictionary: "", dictionaryId: 0, sentence: WordExamples.json(node), translation: nil)
    }
}

public enum WordExamples {
    static let sentenceNode = "example-sentence-a"
    /// Nœuds retirés de l'onglet « Mot » : l'onglet « Exemples » les montre.
    static let nodes: Set<String> = ["example-sentence", "details-entry-examples"]

    /// Exemples de tous les dictionnaires d'un mot, dans leur ordre. Une même phrase n'est montrée qu'une fois.
    public static func examples(in term: TermResult?) -> [ExampleSentence] {
        var found: [ExampleSentence] = [], seen: Set<String> = []
        for definition in term?.definitions ?? [] {
            for node in search(definition.glossaryJSON, for: ["example-sentence"]) {
                let parts = json(node["content"] ?? [])
                guard let sentence = search(parts, for: [sentenceNode]).first else { continue }
                let text = plain(sentence)
                guard !text.isEmpty, seen.insert(text).inserted else { continue }
                found.append(ExampleSentence(text: text, source: DictionaryCatalog.shortName(definition.dictionaryTitle),
                                             dictionary: definition.dictionaryTitle, dictionaryId: definition.dictionaryId,
                                             sentence: json(sentence), translation: search(parts, for: ["example-sentence-b"]).first.map(json)))
            }
        }
        return found
    }

    /// Puce, numéro ou début de légende. « 2.4m » et « -5℃ » sont des mesures ; « ①は最も安全 » parle du numéro lui-même.
    private static let itemStart = #"^([*•・※]\s*|-\s+|\d+[.)](?!\d)\s*|([①-⑳]|[(（][0-9A-Za-zア-ン]{1,2}[)）])\s*+(?![はがをのとにでも、・〜～①-⑳（(）)]|から)|(?=(図|表|写真)\s*\d))"#

    /// Fin d'une ligne coupée sans point : étiquette de figure, ou longue ligne d'un paragraphe. Des caractères qu'aucun texte lu
    /// ne contient.
    private static let labelEnd = "\u{1}", lineEnd = "\u{2}"

    /// Une étiquette est courte, ou commence par 図, 表 ou 写真.
    private static func isLabel(_ line: String) -> Bool {
        line.count <= 12 || ["図", "表", "写真"].contains(where: line.hasPrefix)
    }

    /// Verbes dont la forme « pouvoir… » est aussi un autre verbe courant (付ける : attacher). Les composés suivent (片付く, 近付く).
    private static let paired = ["付く", "着く", "開く", "空く", "続く", "届く", "向く", "傾く", "近づく", "傷つく", "焼く", "抜く", "解く", "欠く", "砕く", "裂く", "剥く",
                                 "脱ぐ", "剥ぐ", "育つ", "立つ", "建つ", "並ぶ", "進む", "緩む", "沈む", "縮む", "傷む", "痛む", "止む", "込む", "入る", "切る", "割る",
                                 "折る", "取る", "売る", "破る", "釣る", "揃う", "整う", "違う", "添う", "従う", "叶う"]

    /// Une ligne sans point est la suite d'une phrase si elle a une virgule ou finit par un kana (particule, verbe).
    /// Sinon c'est une étiquette de figure (« 吊り戸車 ») : elle ne se colle pas à la phrase d'après.
    private static func continues(_ line: String) -> Bool {
        line.contains("、") || line.contains("を") || line.last.map { "はがをにでとのもへやて".contains($0) } == true
    }

    public static func has(_ word: String, in sentence: String) -> Bool { place(of: word, in: sentence) != nil }

    /// Faux pour un mot de moins de quatre hiragana : rien ne le sépare de ses voisins (« もか » dans 何年もかける).
    public static func canBeFound(_ word: String) -> Bool { word.count > 3 || !word.allSatisfy(isKana) }

    /// Où `word` est dans la phrase, tel quel ou conjugué : 塗った pour 塗る, 高く pour 高い.
    public static func place(of word: String, in sentence: String) -> Range<String.Index>? {
        // Trop court pour être reconnu dans un mot plus long : ni 部 dans 部屋, ni 人 dans 人々, ni イス dans サービス.
        let isNeighbour: ((Character) -> Bool)? = word.count == 1 && word.allSatisfy(JapaneseText.isKanji) ? { JapaneseText.isKanji($0) || $0 == "々" }
            : word.count < 4 && word.allSatisfy(isKatakana) ? isKatakana : nil
        var ahead = sentence[...]
        while let range = ahead.range(of: word) {
            guard let isNeighbour, sentence[..<range.lowerBound].last.map(isNeighbour) == true || sentence[range.upperBound...].first.map(isNeighbour) == true else { return range }
            ahead = sentence[range.upperBound...]
        }
        guard let ending = word.last, isKana(ending), word.contains(where: JapaneseText.isKanji) else { return nil }
        let stem = String(word.dropLast())
        // « 付ける » serait aussi « pouvoir 付く » : c'est presque toujours l'autre verbe de la paire. « 付けば » reste à 付く.
        let other = !paired.contains(where: word.hasSuffix) ? nil : zip("くぐすつぬぶむるう", "けげせてねべめれえ").first { $0.0 == ending }?.1
        var rest = sentence[...]
        while let found = rest.range(of: stem) {
            // Un kana après le radical, pas de kanji avant : ni 塗装 pour 塗る, ni 出来ない pour 来る.
            let inside = sentence[..<found.lowerBound].last.map(JapaneseText.isKanji) == true
            let tail = inside ? "" : sentence[found.upperBound...].prefix(8).prefix(while: isKana)
            let isOther = other != nil && tail.first == other && tail.dropFirst().first != "ば"
            for length in stride(from: isOther ? 0 : tail.count, to: 0, by: -1)
            where LanguageTransformer.japanese.transform(stem + tail.prefix(length)).contains(where: { $0.text == word }) {
                return found.lowerBound..<sentence.index(found.upperBound, offsetBy: length)
            }
            rest = sentence[found.upperBound...]
        }
        return nil
    }

    private static func isKana(_ character: Character) -> Bool { ("\u{3041}"..."\u{309F}").contains(character) }
    private static func isKatakana(_ character: Character) -> Bool { ("\u{30A1}"..."\u{30FC}").contains(character) && character != "・" }

    /// Phrases d'un texte lu par l'IA (Markdown) qui ont `word` : ni titre, ni case de tableau, ni phrase trop longue.
    public static func sentences(in markdown: String, with word: String) -> [String] {
        guard !word.isEmpty, has(word, in: markdown) else { return [] }
        // Un retour à la ligne coupe souvent la phrase d'un scan : les lignes d'un paragraphe sont réunies. Un titre, un
        // tableau ou une image les sépare ; une puce ou un numéro en commence un autre.
        let lines = markdown.components(separatedBy: "\n").map { line -> String in
            let line = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("|") || line.contains("<") { return "\n" }
            return line.replacingOccurrences(of: itemStart, with: "\n", options: .regularExpression)
                + (continues(line) ? "" : isLabel(line) ? labelEnd : lineEnd)
        }
        // « 広い居間⏎の天井 » : une ligne qui commence par un hiragana est une suite, sauf un mot qui ouvre une phrase après une étiquette.
        let text = lines.joined().replacingOccurrences(of: "(\(lineEnd)|\(labelEnd)(?!こ[のれこう]|そ[のれこう]|また|まず|なお|ただし|しかし|さらに))(?=[ぁ-ん])", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[\(labelEnd)\(lineEnd)]", with: "\n", options: .regularExpression)
        return text.components(separatedBy: "\n").flatMap { paragraph -> [String] in
            var sentences: [String] = [], current = ""
            for character in paragraph {
                current.append(character)
                if "。！？".contains(character) { sentences.append(current); current = "" }
            }
            return sentences
        }
        .filter { (word.count + 3...120).contains($0.count) && has(word, in: $0) }
    }

    /// Définition sans ses exemples.
    static func removing(from glossaryJSON: String) -> String {
        guard nodes.contains(where: glossaryJSON.contains), let items = try? JSONSerialization.jsonObject(with: Data(glossaryJSON.utf8)) else { return glossaryJSON }
        return json(removing(nodes, from: items))
    }

    // MARK: Nœuds Yomitan

    static func json(_ node: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: node, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// Texte simple d'un nœud, sans ses lectures.
    static func plain(_ node: Any) -> String {
        GlossaryText.items(json([["type": "structured-content", "content": node] as [String: Any]])).joined(separator: " ")
    }

    /// Nom qu'un dictionnaire donne à un nœud (`data.content`).
    static func name(_ node: [String: Any]) -> String { (node["data"] as? [String: Any])?["content"] as? String ?? "" }

    /// Premiers nœuds de ces noms, sans descendre dedans.
    static func search(_ json: String, for names: Set<String>) -> [[String: Any]] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed]) else { return [] }
        var found: [[String: Any]] = []
        func walk(_ node: Any?) {
            if let list = node as? [Any] { list.forEach(walk) }
            guard let object = node as? [String: Any] else { return }
            if names.contains(name(object)) { found.append(object) } else { walk(object["content"]) }
        }
        walk(root)
        return found
    }

    /// Le même contenu sans les nœuds de ces noms.
    static func removing(_ names: Set<String>, from node: Any) -> Any {
        if let list = node as? [Any] {
            return list.filter { ($0 as? [String: Any]).map { !names.contains(name($0)) } ?? true }.map { removing(names, from: $0) }
        }
        guard var object = node as? [String: Any], let content = object["content"] else { return node }
        if let inner = content as? [String: Any], names.contains(name(inner)) { object["content"] = "" } else { object["content"] = removing(names, from: content) }
        return object
    }
}

/// Explication écrite en japonais par un dictionnaire japonais → japonais, à lire ou à traduire.
public struct JapaneseExplanation: Hashable, Sendable {
    /// Un sens par ligne.
    public let text: String
    public let dictionary: String

    /// Ce qui accompagne une définition sans en faire partie : exemples, étymologie, étiquettes, synonymes, liens.
    private static let extras: Set<String> = WordExamples.nodes.union(
        ["extra-info", "preamble", "tags", "related-words", "synonyms", "antonyms", "backlink", "attribution", "part-of-speech-info", "misc-info"])

    /// Sens d'une définition en texte simple, sans rien autour.
    static func senses(_ glossaryJSON: String) -> [String] {
        guard let items = try? JSONSerialization.jsonObject(with: Data(glossaryJSON.utf8)) as? [Any] else { return [] }
        let clean = WordExamples.json(WordExamples.removing(extras, from: items))
        // Wiktionnaire : une liste « glosses » ; Jitendex : une liste « glossary » par sens. Une puce, un sens.
        let lists = WordExamples.search(clean, for: ["glosses", "glossary"])
        guard !lists.isEmpty else { return GlossaryText.items(clean) }
        return lists.flatMap { list in (list["content"] as? [Any] ?? [list["content"] ?? ""]).map(WordExamples.plain) }.filter { !$0.isEmpty }
    }

    /// Explications du mot. Seulement un dictionnaire dont la langue n'est pas connue pour être une autre.
    public static func all(in term: TermResult?) -> [JapaneseExplanation] {
        var seen: Set<String> = []
        return (term?.definitions ?? []).compactMap { definition in
            let title = definition.dictionaryTitle, entry = DictionaryCatalog.entry(forInstalledTitle: title)
            guard entry == nil || entry?.language == .japanese, BundledLexicon.language(forTitle: title) == nil, !EnglishSenses.isFrench(title: title) else { return nil }
            let text = senses(definition.glossaryJSON).joined(separator: "\n")
            guard isJapanese(text), seen.insert(text).inserted else { return nil }
            return JapaneseExplanation(text: text, dictionary: DictionaryCatalog.shortName(title))
        }
    }

    /// Une phrase japonaise a des kana ; le chinois n'en a pas. Une lecture seule (« てんじょう ») n'explique rien.
    static func isJapanese(_ text: String) -> Bool {
        let letters = text.filter(\.isLetter)
        let kana = letters.filter { ("\u{3041}"..."\u{30FF}").contains($0) }.count, kanji = letters.filter(JapaneseText.isKanji).count
        return kana > 0 && kanji > 0 && Double(kana) >= Double(letters.count) * 0.1 && Double(kana + kanji) > Double(letters.count) * 0.6
    }
}
