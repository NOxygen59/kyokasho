// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Lit un manuel analysé par l'IA et en tire ses leçons et ses phrases. Chaque mise en page a son lecteur ; un livre qu'aucun ne
/// reconnaît garde ses pages, sans leçon devinée.
public enum ManualReader {
    /// `pages` : texte brut de l'IA (Markdown), par page à partir de 0. `tokens` : l'analyseur japonais, s'il est installé.
    /// Arrêtée si la tâche est annulée.
    public static func read(id: String, title: String, pages: [Int: String], tokens: ((String) -> [MeCab.Token])?) throws -> StudyBook {
        try read(id: id, title: title, pages: pages, tokens: tokens) { _, entries in entries }
    }

    /// `revising` : les mots d'un livre de mots, corrigés à la main avant d'être mis en forme (l'atelier du kit, sur le Mac).
    static func read(id: String, title: String, pages: [Int: String], tokens: ((String) -> [MeCab.Token])?,
                     revising: ([VocabularyPages.Section], [VocabularyPages.Draft]) -> [VocabularyPages.Draft]) throws -> StudyBook {
        let numbers = pages.keys.sorted()
        let found = LessonPages.read(numbers.map { ($0, pages[$0] ?? "") })
        // Un lexique a aussi des titres et des sens : ce sont les phrases numérotées et lues qui font un manuel de grammaire.
        let recognized = found.filter { draft in draft.examples.contains { !$0.reading.isEmpty } }.count >= 3
        var sentences: [StudySentence] = [], lessons: [StudyLesson] = [], seen: [String: Int] = [:], drafts: [SentenceDraft] = [], heard = HeardReadings()
        if recognized {
            for (index, draft) in found.enumerated() {
                try Task.checkCancellation()
                let count = seen[draft.title, default: 0] + 1
                seen[draft.title] = count
                let lesson = StudyLesson(id: count == 1 ? draft.title : "\(draft.title)-\(count)", number: index + 1, title: draft.title, reading: draft.reading,
                                         page: draft.page, meaning: draft.meaning, forms: draft.forms, notes: draft.notes)
                let pattern = LessonPattern(lesson, tokens: tokens)
                lessons.append(lesson)
                var numbers: Set<Int> = []
                for example in draft.examples {
                    // Un numéro relu de travers ne doit pas donner deux phrases de même identifiant.
                    var number = example.number
                    while !numbers.insert(number).inserted { number += 100 }
                    let sentence = StudySentence(id: "\(lesson.id)#\(number)", lesson: lesson.id, page: example.page, ja: example.ja,
                                                 reading: example.reading, translation: example.translation, state: .incomplete)
                    drafts.append(SentenceDraft(sentence, pattern, tokens))
                    drafts[drafts.count - 1].words.tell(&heard)
                }
            }
            sentences = drafts.map { $0.settled(heard) }
        }
        var book = StudyBook(id: id, title: title, level: level(title: title, pages: numbers.prefix(12).compactMap { pages[$0] }),
                             layout: recognized ? LessonPages.name : nil, version: StudyBook.readerVersion, hasWords: tokens != nil,
                             pages: fingerprints(pages), lessons: lessons, sentences: sentences)
        if !recognized { try readWords(numbers.map { ($0, pages[$0] ?? "") }, into: &book, tokens, revising) }
        return book
    }

    /// Un livre de mots numérotés : ses mots, et leurs phrases rangées par partie du livre.
    private static func readWords(_ pages: [(number: Int, text: String)], into book: inout StudyBook, _ tokens: ((String) -> [MeCab.Token])?,
                                  _ revising: ([VocabularyPages.Section], [VocabularyPages.Draft]) -> [VocabularyPages.Draft]) throws {
        let (sections, read) = VocabularyPages.read(pages), found = revising(sections, read)
        guard found.filter({ !$0.meaning.isEmpty && !$0.ja.isEmpty }).count >= 30 else { return }
        book.layout = VocabularyPages.name
        var seen: [String: Int] = [:]
        book.lessons = sections.enumerated().map { index, section in
            let title = section.title.isEmpty ? "Section \(index + 1)" : section.title, count = seen[title, default: 0] + 1
            seen[title] = count
            return StudyLesson(id: count == 1 ? title : "\(title)-\(count)", number: index + 1, title: title, reading: "", page: section.page, meaning: section.meaning, forms: [], notes: [])
        }
        var drafts: [(draft: SentenceDraft, printed: PrintedReading.Result?)] = [], heard = HeardReadings()
        for entry in found {
            try Task.checkCancellation()
            let word = StudyEntry(entry, lesson: book.lessons[entry.section].id, tokens)
            book.entries.append(word)
            guard !entry.ja.isEmpty else { continue }
            let printed = PrintedReading.build(entry.ja, furigana: entry.sentenceFurigana, tokens: tokens.map { $0(entry.ja) } ?? [])
            let sentence = StudySentence(id: word.sentence, lesson: word.lesson, page: entry.page, ja: entry.ja, reading: printed?.reading ?? "", translation: entry.translation, state: .incomplete)
            drafts.append((SentenceDraft(sentence, nil, tokens), printed))
            // Une lecture que le livre n'imprime pas vient de l'analyseur : elle ne confirme rien.
            if printed?.missing.isEmpty == true { drafts[drafts.count - 1].draft.words.tell(&heard) }
        }
        book.sentences = drafts.map { draft, printed in
            var sentence = draft.settled(heard)
            guard let printed, !printed.missing.isEmpty else { return sentence }
            if sentence.state == .sure { sentence.state = .plausible }
            sentence.words = sentence.words.map { word in printed.missing.contains { $0.overlaps(word.range) } ? word.unsure : word }
            return sentence
        }
    }

    /// Une phrase corrigée à la main, contrôlée comme les autres. `book` : ses autres phrases disent quelles lectures sont habituelles.
    public static func checked(_ sentence: StudySentence, in book: StudyBook, tokens: ((String) -> [MeCab.Token])?) -> StudySentence {
        guard let lesson = book.lessons.first(where: { $0.id == sentence.lesson }) else { return sentence }
        var heard = HeardReadings()
        for word in book.sentences.flatMap({ sentence in sentence.words.filter(\.isSure).map { (String(Array(sentence.ja)[$0.range]), $0.reading) } }) { heard.hear(word.0, word.1) }
        return SentenceDraft(sentence, book.layout == VocabularyPages.name ? nil : LessonPattern(lesson, tokens: tokens), tokens).settled(heard)
    }

    /// Remet les corrections faites à la main sur un livre relu. `choices` a déjà suivi le livre (`StudyChoices.following`).
    /// `analysing` : l'analyseur japonais vient d'arriver, une phrase gardée d'une page absente n'a pas encore ses mots.
    public static func applying(_ choices: StudyChoices, to book: StudyBook, tokens: ((String) -> [MeCab.Token])?, analysing: Bool = false) -> StudyBook {
        var book = book
        if analysing, tokens != nil { book.hasWords = true }
        for index in book.sentences.indices {
            var sentence = book.sentences[index]
            if let correction = choices.corrected[sentence.id], correction.original == sentence.ja { (sentence.ja, sentence.reading) = (correction.ja, correction.reading) }
            else if !analysing || tokens == nil || !sentence.words.isEmpty { continue }
            book.sentences[index] = checked(sentence, in: book, tokens: tokens)
        }
        return book
    }

    public static func fingerprints(_ pages: [Int: String]) -> [Int: String] { pages.mapValues(StudyBook.fingerprint) }

    /// Niveau écrit dans le titre, sinon le plus cité dans les premières pages.
    static func level(title: String, pages: [String]) -> String {
        func levels(_ text: String) -> [String] {
            // « N2 », pas « N20 » ni « EN2 » ; les chiffres pleine chasse des couvertures japonaises comptent aussi.
            let plain = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
            let pattern = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9])N([1-5])(?![0-9])")
            return pattern?.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)).compactMap { Range($0.range(at: 1), in: plain).map { "N" + plain[$0] } } ?? []
        }
        if let first = levels(title).first { return first }
        let counts = Dictionary(grouping: pages.flatMap(levels), by: { $0 }).mapValues(\.count)
        guard let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return "" }
        return best.key
    }
}

/// Une phrase en cours de contrôle : tout ce qui se sait d'elle seule, avant de la comparer au reste du livre.
private struct SentenceDraft {
    private let sentence: StudySentence, rubies: [ReadingCheck.Ruby]?, tokens: [MeCab.Token], pattern: LessonPattern?
    var words: SentenceWords

    /// `pattern` : la tournure de la leçon ; `nil` dans un livre de mots.
    init(_ sentence: StudySentence, _ pattern: LessonPattern?, _ tokens: ((String) -> [MeCab.Token])?) {
        self.sentence = sentence
        self.pattern = pattern
        rubies = ReadingCheck.rubies(sentence.ja, reading: sentence.reading)
        self.tokens = tokens.map { $0(sentence.ja) } ?? []
        words = SentenceWords(sentence.ja, self.tokens, rubies: rubies ?? [])
    }

    func settled(_ heard: HeardReadings) -> StudySentence {
        var sentence = sentence, words = words
        words.settle(heard)
        sentence.rubies = words.rubies
        sentence.words = rubies == nil ? [] : words.words
        sentence.state = sentence.reading.isEmpty || sentence.translation.isEmpty ? .incomplete : rubies == nil ? .doubtful : words.isUnusual ? .plausible : .sure
        sentence.cuts = words.cuts
        sentence.mark = pattern?.mark(in: sentence.ja, rubies: sentence.rubies, tokens: tokens)
        return sentence
    }
}

/// Mise en page des « Grammar Master » : `# titre`, `## Meaning`, `## How To Use` (un tableau), des remarques, puis `## Example
/// Sentences` où chaque phrase numérotée est suivie de sa lecture et de sa traduction.
enum LessonPages {
    static let name = "jlptsensei"

    struct Example { let number: Int, page: Int; var ja: String, reading = "", translation = "" }
    struct Draft { let title: String, page: Int; var reading = "", meaning = "", forms: [[String]] = [], notes: [String] = [], examples: [Example] = [] }
    private enum Part { case head, meaning, use, examples }

    static func read(_ pages: [(number: Int, text: String)]) -> [Draft] {
        var out: [Draft] = [], part = Part.head
        for page in pages {
            let lines = page.text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            for (index, line) in lines.enumerated() where !line.isEmpty && !isFooter(line) {
                // L'IA oublie parfois le # d'un titre d'une seule lettre (« さ », « げ ») : il est alors en tête de page.
                if let title = line.dropping("# ") ?? (line.count <= 20 && lines[..<index].allSatisfy(\.isEmpty) ? line : nil), hasJapanese(title),
                   lines[index..<min(index + 9, lines.count)].contains(where: { $0.hasPrefix("## Meaning") }) {
                    out.append(Draft(title: plain(title), page: page.number))
                    part = .head
                    continue
                }
                guard !out.isEmpty else { continue }
                let last = out.count - 1
                // « ## 4. 日本では… » : une phrase d'exemple que l'IA a prise pour un titre.
                let text = plain(line.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression))
                if let (number, ja) = numbered(text), hasJapanese(ja), part == .examples || !out[last].meaning.isEmpty {
                    part = .examples
                    out[last].examples.append(Example(number: number, page: page.number, ja: ja))
                    continue
                }
                if line.hasPrefix("## Example Sentences") { part = .examples; continue }
                if line.hasPrefix("## Meaning"), out[last].meaning.isEmpty { part = .meaning; continue }
                if line.hasPrefix("## How To Use") { part = .use; continue }
                switch part {
                case .head: if hasJapanese(text), !hasLatin(text) { out[last].reading += text.filter { !"【】()（） ".contains($0) } }
                case .meaning: out[last].meaning += (out[last].meaning.isEmpty ? "" : " ") + text
                case .use:
                    if line.contains("<table") { out[last].forms += rows(line) } else if out[last].forms.isEmpty, text.contains("+"), text.count < 60 {
                        out[last].forms = [text.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }]
                    } else {
                        if out[last].reading.isEmpty, let reading = bracketed(text) { out[last].reading = reading }
                        if let note = note(text, after: out[last].notes.last) { out[last].notes.append(note) }
                    }
                case .examples: if !out[last].examples.isEmpty { add(text, heading: line.hasPrefix("#"), to: &out[last].examples[out[last].examples.count - 1]) }
                }
            }
        }
        return out
    }

    /// Une ligne sous une phrase : la suite de la phrase (dialogue), sa lecture ou sa traduction.
    private static func add(_ text: String, heading: Bool, to example: inout Example) {
        guard !heading else { return }
        if hasJapanese(text) {
            let letters = text.unicodeScalars.filter { ReadingCheck.isKana($0) || ReadingCheck.isKanji($0) }
            let kana = letters.filter(ReadingCheck.isKana).count
            // Une lecture où l'IA a laissé un kanji reste une lecture : le contrôle la refusera, et la phrase sera « à vérifier ».
            let isReading = kana == letters.count || (example.reading.isEmpty && Double(kana) >= 0.85 * Double(letters.count) && Double(text.count) >= 0.8 * Double(example.ja.count))
            // La même phrase écrite deux fois : l'IA a sauté la lecture.
            if isReading { example.reading += text } else if example.translation.isEmpty, text != example.ja { example.ja += text }
        } else if hasLatin(text) {
            // Certains manuels donnent la lecture en lettres latines : en minuscules, sous la phrase, avant la traduction.
            if example.reading.isEmpty, example.translation.isEmpty, isLatinReading(text) { example.reading = text } else {
                example.translation += (example.translation.isEmpty ? "" : " ") + text
            }
        }
    }

    /// Faux pour de l'anglais : presque chaque mot d'une lecture se découpe en syllabes japonaises.
    static func isLatinReading(_ text: String) -> Bool {
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        let japanese = words.filter { $0.range(of: "^(?:([kstpgdbzjf])(?=\\1)|t(?=ch)|(?:ch|sh|ts|dz|[kgnhbpmr]y|[kgsztdnhbpmyrwjf])?[aiueoāīūēō]|n)+$", options: .regularExpression) != nil }
        return !words.isEmpty && Double(japanese.count) >= 0.8 * Double(words.count)
    }

    private static func numbered(_ text: String) -> (Int, String)? {
        guard let match = text.range(of: "^\\d{1,2}[.．]\\s*", options: .regularExpression), let number = Int(text[match].prefix { $0.isNumber }) else { return nil }
        return (number, String(text[match.upperBound...]))
    }

    private static func isFooter(_ line: String) -> Bool {
        line == "-" || line.hasPrefix("JLPTsensei") || line.range(of: "^(- )?Page \\d+( of \\d+)?$", options: .regularExpression) != nil || line.contains("Practice writing your own")
    }

    /// Une remarque du manuel. La ligne qui répète le titre et le sens n'en est pas une, ni la lecture en lettres latines d'un exemple
    /// en japonais, ni ce que l'IA a pris pour une formule de mathématiques.
    private static func note(_ text: String, after previous: String?) -> String? {
        if text.hasPrefix("Learn Japanese grammar") || text.hasPrefix("Meaning:") || text == "Example Sentences" || isFooter(text) { return nil }
        if let previous, hasJapanese(previous), !hasLatin(previous), isLatinReading(text) { return nil }
        let note = text.replacingOccurrences(of: "\\\\text\\{([^}]*)\\}", with: "$1", options: .regularExpression).replacingOccurrences(of: "^[-•*]\\s*", with: "", options: .regularExpression)
        return note.count > 1 && note != "$$" ? note : nil
    }

    /// « 以上は 【いじょうは】 (ijou wa) » → いじょうは
    private static func bracketed(_ text: String) -> String? {
        guard let range = text.range(of: "【[^】]+】", options: .regularExpression) else { return nil }
        let inner = String(text[range].dropFirst().dropLast())
        return inner.unicodeScalars.contains(where: ReadingCheck.isKana) ? inner : nil
    }

    /// Lignes d'un tableau HTML ; une case qui en couvre plusieurs est répétée sur chacune.
    static func rows(_ html: String) -> [[String]] {
        var out: [[String]] = [], held: [(text: String, left: Int)] = []
        for row in matches("<tr[^>]*>(.*?)</tr>", in: html) {
            var cells: [String] = []
            for cell in matches("<t[dh][^>]*>.*?</t[dh]>", in: row[0]) {
                let span = matches("rowspan=\"(\\d+)\"", in: cell[0]).first.flatMap { Int($0[1]) } ?? 1
                let text = plain(cell[0].replacingOccurrences(of: "<br\\s*/?>", with: " / ", options: .regularExpression).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
                cells.append(text)
                if span > 1 { held.append((text, span)) }
            }
            let known = Set(cells)
            cells += held.filter { $0.left > 0 && !known.contains($0.text) }.map(\.text)
            held = held.map { ($0.text, $0.left - 1) }.filter { $0.1 > 0 }
            cells.removeAll(where: \.isEmpty)
            if !cells.isEmpty, !out.contains(cells) { out.append(cells) }
        }
        return out
    }

    static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }

    /// Sans gras Markdown, ni entités HTML, ni signes de formule : l'IA écrit « $V_{1}$ » pour V1. Un prix (« $15 ») ne bouge pas.
    static func plain(_ text: String) -> String {
        [("**", ""), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " ")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            .replacingOccurrences(of: #"\$([A-Za-z]+)_\{?(\d+)\}?\$"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: #"\$\$([^$]+)\$\$"#, with: "$1", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    static func hasJapanese(_ text: String) -> Bool { text.unicodeScalars.contains { ReadingCheck.isKana($0) || ReadingCheck.isKanji($0) } }
    private static func hasLatin(_ text: String) -> Bool { text.range(of: "[A-Za-z]{2}", options: .regularExpression) != nil }
}

private extension String {
    func dropping(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}
