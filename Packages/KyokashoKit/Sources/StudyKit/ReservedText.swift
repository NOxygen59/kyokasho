// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GrammarKit
import MorphologyKit

/// Les phrases gardées pour l'examen, à retirer du texte d'une page avant d'y chercher des exemples. La page du manuel, elle,
/// les montre toujours : elles y sont imprimées.
public struct ReservedText: Sendable {
    private var pages: [Int: [String]] = [:]
    /// Pages d'un livre de mots : leurs mots et leurs phrases, sans les furigana ni les colonnes que l'IA y a mêlés.
    private var tables: [Int: String] = [:]

    public init(_ book: StudyBook, _ choices: StudyChoices) {
        let sentences = Dictionary(book.sentences.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let hidden = Set(book.sentences.filter { choices.reserved.contains($0.id) || choices.rejected.contains($0.id) }.map(\.ja))
        for entry in book.entries {
            let sentence = sentences[entry.sentence].flatMap { hidden.contains($0.ja) ? nil : $0.ja }
            tables[entry.page, default: ""] += entry.word + "\n" + (sentence.map { $0 + "\n" } ?? "")
        }
        for sentence in book.sentences where choices.reserved.contains(sentence.id) {
            pages[sentence.page, default: []] += [sentence.ja, sentence.reading, sentence.translation].map(Self.compact).filter { !$0.isEmpty }
        }
    }

    /// Change dès que ce qui est caché change ; la même d'un lancement à l'autre.
    public var fingerprint: String {
        StudyBook.fingerprint("\(pages.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })\(tables.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })")
    }

    /// Une phrase tient sur une ligne, ou sur deux pour un dialogue : chaque ligne qui en fait partie s'en va.
    public func hiding(in text: String, page: Int) -> String {
        if let table = tables[page] { return table }
        // Sa page a été retirée, puis peut-être remise ailleurs : une telle phrase se cache partout.
        let hidden = (pages[page] ?? []) + pages.filter { $0.key < 0 }.flatMap(\.value)
        guard !hidden.isEmpty else { return text }
        // Un tableau tient sur une seule ligne : chacune de ses rangées se juge à part.
        return text.replacingOccurrences(of: "<tr", with: "\n<tr").components(separatedBy: "\n").filter { raw in
            let line = Self.compact(raw)
            // Le titre de la leçon est dans la phrase, mais n'en est pas une ; une phrase prise pour un titre finit par un point.
            if raw.hasPrefix("#"), let last = line.last, !"。！？.!?」".contains(last) { return true }
            return !hidden.contains(line) && (line.count < 4 || !hidden.contains { $0.contains(line) || line.contains($0) })
        }.joined(separator: "\n")
    }

    /// Sans espaces ni numéro : « 3.  泊まる… » et « 泊まる… » sont la même ligne.
    private static func compact(_ text: String) -> String {
        let text = text.replacingOccurrences(of: "<[^>]+>|\\\\n", with: "", options: .regularExpression).filter { !$0.isWhitespace && !"#*".contains($0) }
        let rest = text.drop(while: \.isASCIIDigit)
        return rest.count < text.count && rest.first.map { ".．)）".contains($0) } == true ? String(rest.dropFirst()) : text
    }
}

private extension Character { var isASCIIDigit: Bool { ("0"..."9").contains(self) } }

public extension GrammarPoint {
    /// Exemple gardé pour l'examen : le dernier d'une fiche du NINJAL qui en a au moins trois. Les fiches écrites pour l'app n'en
    /// ont pas : l'examen ne pose que des phrases de sources.
    var reservedExample: Example? { isTranslated && examples.count >= 3 ? examples.last : nil }
    /// Ce que la fiche et ses cartes montrent.
    var shownExamples: [Example] { reservedExample == nil ? examples : Array(examples.dropLast()) }

    /// Phrases de cette fiche, prêtes pour une question. Sans lecture imprimée, elles ne servent ni à lire ni à écrire un mot.
    func examSentences(reserved: Bool, tokens: ((String) -> [MeCab.Token])?) -> [ExamSentence] {
        guard isTranslated else { return [] }
        return (reserved ? reservedExample.map { [$0] } ?? [] : shownExamples).enumerated().map { index, example in
            ExamSentence(key: "fiche/\(id)#\(reserved ? examples.count : index + 1)", book: nil, page: nil, lesson: id, title: title, meaning: meaning, level: level,
                         ja: example.ja, translation: example.fr, rubies: [], mark: example.marked, words: [],
                         cuts: tokens.map { SentenceWords(example.ja, $0(example.ja), rubies: []).cuts } ?? [])
        }
    }
}
