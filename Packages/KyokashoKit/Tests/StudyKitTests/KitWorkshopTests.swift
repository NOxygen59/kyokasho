// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import MorphologyKit
import XCTest
import GrammarKit
@testable import StudyKit

/// Corrections d'un livre de mots, écrites à la main d'après l'image de ses pages. Une ligne par mot :
/// `numéro|mot|lecture sous les kanjis|phrase|lecture sous ses kanjis|sens|traduction`. Une case vide garde ce que l'IA a lu, « - » l'efface,
/// « =かな » donne la lecture entière du mot ; « - » à la place du mot retire la ligne. `@12` : les lignes suivantes viennent de la page 12 (à partir de 0), vue et confirmée ;
/// `@12!` : elle est redonnée en entier. `+ mot : sens` : un mot voisin du dernier numéro. Rien après « # » n'est lu.
struct WordCorrections {
    private var pages: [(page: Int?, isWhole: Bool, lines: [String])] = [(nil, false, [])]

    init(_ text: String) {
        for raw in text.components(separatedBy: .newlines) {
            let line = (raw.hasPrefix("#") ? "" : raw.components(separatedBy: " # ")[0]).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("@") { pages.append((Int(line.dropFirst().filter(\.isNumber)), line.hasSuffix("!"), [])) } else { pages[pages.count - 1].lines.append(line) }
        }
    }

    func applied(to entries: [VocabularyPages.Draft], sections: [VocabularyPages.Section]) -> [VocabularyPages.Draft] {
        var out = entries
        for block in pages {
            if let page = block.page {
                if block.isWhole { out.removeAll { $0.page == page } }
                for index in out.indices where out[index].page == page { out[index].isLoose = false }
            }
            var last = 0
            for line in block.lines {
                if line.hasPrefix("+") {
                    let parts = line.dropFirst().components(separatedBy: " : ").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count == 2, let page = block.page else { XCTFail("ligne illisible"); continue }
                    var draft = VocabularyPages.Draft(number: last, page: page, section: Self.section(page, sections))
                    (draft.rank, draft.word, draft.meaning) = ((out.filter { $0.number == last }.map(\.rank).max() ?? 0) + 1, parts[0], parts[1])
                    out.append(draft)
                    continue
                }
                let cells = line.components(separatedBy: "|"), id = cells[0].split(separator: "-").compactMap { Int($0) }
                guard cells.count == 7, let number = id.first else { XCTFail("ligne illisible"); continue }
                let rank = id.count > 1 ? id[1] : 0
                last = number
                // Le numéro peut être répété ailleurs : celui de la page d'abord ; une page redonnée ne touche qu'à elle.
                let same = out.indices.filter { out[$0].number == number && out[$0].rank == rank }
                let place = same.first { out[$0].page == block.page } ?? (block.isWhole ? nil : same.first)
                guard place != nil || block.page != nil else { XCTFail("mot \(cells[0]) absent"); continue }
                var draft = place.map { out[$0] } ?? VocabularyPages.Draft(number: number, page: block.page ?? 0, section: Self.section(block.page ?? 0, sections), rank: rank)
                func set(_ value: String, _ path: WritableKeyPath<VocabularyPages.Draft, String>) { if !value.isEmpty { draft[keyPath: path] = value == "-" ? "" : value } }
                set(cells[1], \.word)
                if cells[2].hasPrefix("=") { draft.reading = String(cells[2].dropFirst()) } else { set(cells[2], \.furigana) }
                set(cells[3], \.ja)
                set(cells[4], \.sentenceFurigana)
                set(cells[5], \.meaning)
                set(cells[6], \.translation)
                if let place { out[place] = draft } else { out.append(draft) }
            }
        }
        return out.filter { !$0.word.isEmpty }.sorted { ($0.number, $0.rank) < ($1.number, $1.rank) }
    }

    private static func section(_ page: Int, _ sections: [VocabularyPages.Section]) -> Int { max(0, (sections.firstIndex { $0.page > page } ?? sections.count) - 1) }
}

/// L'atelier du kit : fabrique « Ma base.zip » sur le Mac, avec les corrections faites à la main et les textes en français. Rien n'est
/// dans le dépôt : `KYOKASHO_ATELIER` désigne un dossier qui contient un dossier par livre, avec `livre.json` (`id`, `title`, et `control`, à
/// augmenter pour que la nouvelle version remplace celle de l'iPad), les pages lues
/// par l'IA (`ovisocr2-N.md`) et, s'il y en a, `corrections*.txt`, `francais.json`, `choix.json` et `lectures.json` (lectures relues à la main) ; `KYOKASHO_UNIDIC`, l'analyseur.
/// Le résultat va à côté, dans `sortie/`.
extension StudySentence {
    /// « 自転 » suivi de « 車 » devient « 自転車 » si ce mot est connu. Rien ne change si le mot connu finit au milieu d'un mot de la phrase
    /// (« 上空 » dans 地球上空気), ou si sa lecture ne commence pas comme celle du livre.
    func joining(_ whole: [String: String]) -> StudySentence {
        guard !whole.isEmpty else { return self }
        let text = Array(ja)
        var out = self, end = 0
        out.words = words.compactMap { word in
            if word.start < end { return nil }
            guard word.kind.hasPrefix("名詞") || word.kind.hasPrefix("形状詞"), !word.kind.contains("固有名詞"), word.end < text.count else { return word }
            for stop in stride(from: min(text.count, word.start + 8), to: word.end, by: -1) where text[word.end..<stop].allSatisfy({ ReadingCheck.isKanji($0) || ("ァ"..."ヺ").contains($0) || $0 == "ー" }) {
                guard let reading = whole[String(text[word.start..<stop])], reading.hasPrefix(word.reading) else { continue }
                let inside = words.filter { $0.start >= word.start && $0.start < stop }
                guard inside.allSatisfy({ $0.end <= stop }) else { continue }
                end = stop
                return StudyWord(start: word.start, end: stop, tail: stop, base: String(text[word.start..<stop]), reading: reading, isSure: inside.allSatisfy(\.isSure), kind: word.kind, form: word.form)
            }
            return word
        }
        return out
    }
}

/// Les lectures d'une phrase, relues à la main : elles remplacent celles de l'analyseur. `bases`, « place du mot : 入る », quand il a pris un mot pour un autre ;
/// `translation`, quand la page n'a pas donné la sienne.
struct ReadSentence: Decodable {
    struct Ruby: Decodable { let start, end: Int; let reading: String }
    let ja: String, rubies: [Ruby], bases: [String: String]?, translation: String?

    func applied(to sentence: StudySentence, tokens: (String) -> [MeCab.Token]) -> StudySentence {
        let old = sentence
        var sentence = StudySentence(id: old.id, lesson: old.lesson, page: old.page, ja: old.ja, reading: old.reading, translation: translation ?? old.translation, state: old.state)
        (sentence.cuts, sentence.mark) = (old.cuts, old.mark)
        let characters = Array(ja), rubies = rubies.map { ReadingCheck.Ruby(start: $0.start, end: $0.end, reading: $0.reading) }
        func line(_ rubies: [ReadingCheck.Ruby]) -> String? { SentenceWords.reading(of: characters.indices, characters, rubies) }
        guard sentence.ja == ja, let kana = line(rubies) else { XCTFail("lecture à refaire : \(sentence.id)"); return sentence }
        // La ligne du livre reste si elle dit la même chose.
        if ReadingCheck.rubies(ja, reading: sentence.reading).flatMap(line) != kana { sentence.reading = kana }
        var words = SentenceWords(ja, tokens(ja), rubies: rubies), heard = HeardReadings()
        for _ in 1...2 { words.tell(&heard) }
        words.settle(heard)
        sentence.rubies = rubies
        sentence.words = words.words.map { StudyWord(start: $0.start, end: $0.end, tail: $0.tail, base: bases?["\($0.start)"] ?? $0.base, lemma: bases?["\($0.start)"] == nil ? $0.lemma : nil,
                                                      reading: SentenceWords.reading(of: $0.range, characters, rubies) ?? $0.reading, isSure: true, kind: $0.kind, form: $0.form) }
        sentence.state = sentence.translation.isEmpty ? .incomplete : .sure
        return sentence
    }
}

final class KitWorkshopTests: XCTestCase {
    private struct Cover: Decodable { let id, title: String; let control: Int? }

    func testWorkshop() throws {
        let environment = ProcessInfo.processInfo.environment, files = FileManager.default
        guard let root = environment["KYOKASHO_ATELIER"].map(URL.init(fileURLWithPath:)), let unidic = environment["KYOKASHO_UNIDIC"] else { throw XCTSkip("atelier absent") }
        let mecab = try MeCab(dictionary: URL(fileURLWithPath: unidic)), out = root.appendingPathComponent("sortie", isDirectory: true)
        if files.fileExists(atPath: out.path) { try files.trashItem(at: out, resultingItemURL: nil) }
        let kit = StudyFolder(out.appendingPathComponent("kit", isDirectory: true))
        // `entiers.txt`, « 自転車 <tab> じてんしゃ » : l'analyseur coupe ces mots en deux.
        var whole: [String: String] = [:]
        let known = root.appendingPathComponent("entiers.txt")
        for line in files.fileExists(atPath: known.path) ? try String(contentsOf: known, encoding: .utf8).components(separatedBy: "\n") : [] {
            let parts = line.components(separatedBy: "\t")
            if parts.count == 2 { whole[parts[0]] = parts[1] }
        }
        for folder in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where files.fileExists(atPath: folder.appendingPathComponent("livre.json").path) {
            func data(_ name: String) throws -> Data? { files.fileExists(atPath: folder.appendingPathComponent(name).path) ? try Data(contentsOf: folder.appendingPathComponent(name)) : nil }
            let cover = try JSONDecoder().decode(Cover.self, from: XCTUnwrap(data("livre.json"))), names = try files.contentsOfDirectory(atPath: folder.path).sorted()
            var pages: [Int: String] = [:]
            for name in names where name.hasPrefix("ovisocr2-") && name.hasSuffix(".md") { pages[try XCTUnwrap(Int(name.dropFirst(9).dropLast(3)))] = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
            let corrections = try names.filter { $0.hasPrefix("corrections") && $0.hasSuffix(".txt") }.map { WordCorrections(try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)) }
            var book = try ManualReader.read(id: cover.id, title: cover.title, pages: pages, tokens: mecab.tokens) { sections, entries in corrections.reduce(entries) { $1.applied(to: $0, sections: sections) } }
            book.control = cover.control ?? (corrections.isEmpty ? 0 : 1)
            book.french = try data("francais.json").map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            // `fiches.json`, « leçon : fiche » : la fiche de l'app qui a le sens de la leçon, choisie à la main.
            for (lesson, card) in try data("fiches.json").map({ try JSONDecoder().decode([String: String].self, from: $0) }) ?? [:] {
                book.lessons[try XCTUnwrap(book.lessons.firstIndex { $0.id == lesson }, lesson)].card = card
            }
            var choices = try data("choix.json").map { try JSONDecoder().decode(StudyChoices.self, from: $0) } ?? StudyChoices()
            book = ManualReader.applying(choices, to: book, tokens: mecab.tokens)
            // `lectures.json`, « phrase : son texte et ses lectures ».
            for (id, read) in try data("lectures.json").map({ try JSONDecoder().decode([String: ReadSentence].self, from: $0) }) ?? [:] {
                let index = try XCTUnwrap(book.sentences.firstIndex { $0.id == id }, id)
                book.sentences[index] = read.applied(to: book.sentences[index], tokens: mecab.tokens)
                if !choices.rejected.contains(id) { choices.approved.insert(id) } // écartée ensuite : son japonais est fautif
            }
            XCTAssertTrue(choices.approved.isDisjoint(with: choices.rejected), "\(folder.lastPathComponent) : phrase validée et écartée")
            // Une correction qui ne change que la lecture serait recalculée sur l'iPad, sans la relecture ni les mots entiers : la phrase est déjà juste.
            for sentence in book.sentences where choices.corrected[sentence.id]?.original == sentence.ja && !choices.rejected.contains(sentence.id) {
                choices.corrected[sentence.id] = nil
                choices.approved.insert(sentence.id)
            }
            // `graphies.json`, « entrée : 春 » : les kanjis d'une entrée en kana, vérifiés à la main sur son sens.
            for (id, base) in try data("graphies.json").map({ try JSONDecoder().decode([String: String].self, from: $0) }) ?? [:] {
                let entry = try XCTUnwrap(book.entries.firstIndex { $0.id == id }, id), kana = book.entries[entry].base
                book.entries[entry].base = base
                guard let i = book.sentences.firstIndex(where: { $0.id == book.entries[entry].sentence }) else { continue }
                for j in book.sentences[i].words.indices where book.sentences[i].words[j].base == kana { (book.sentences[i].words[j].base, book.sentences[i].words[j].kana) = (base, kana) }
            }
            book.sentences = book.sentences.map { $0.joining(whole) }
            try kit.save(book, book.reserving(choices))
            let again = try kit.book(cover.id)
            XCTAssertEqual(again.entries, book.entries)
            let states = Dictionary(grouping: book.sentences, by: \.state).mapValues(\.count), numbers = Set(book.entries.compactMap { Int($0.id) })
            let missing = numbers.isEmpty ? [] : (1...(numbers.max() ?? 1)).filter { !numbers.contains($0) }
            print("\(folder.lastPathComponent) : \(book.lessons.count) leçons, \(book.entries.count) mots, sûrs \(book.entries.filter(\.isSure).count), sans sens \(book.entries.filter(\.meaning.isEmpty).count), absents \(missing) ; phrases \(states.map { "\($0.key) \($0.value)" }.sorted())")
            let list = ["== \(folder.lastPathComponent) mots"] + book.entries.map { "\($0.isSure ? "=" : "?") \($0.id) p\($0.page) \($0.word) | \($0.reading) | \($0.kind) | \($0.meaning)" }
                + ["== \(folder.lastPathComponent)"] + book.sentences.map { "\($0.state) p\($0.page) \($0.id) \($0.ja) | \($0.reading) | \($0.translation)" }
            try list.joined(separator: "\n").write(to: out.appendingPathComponent(folder.lastPathComponent + ".txt"), atomically: true, encoding: .utf8)
            // Lecture de l'analyseur, seule : elle fait ressortir les furigana mal lus sur la page.
            let analyzed = book.sentences.map { sentence in
                "\(sentence.id)\t" + mecab.tokens(sentence.ja).map { ReadingCheck.hiragana($0.surface.contains(where: ReadingCheck.isKanji) ? $0.reading : $0.surface) }.joined()
            }
            try analyzed.joined(separator: "\n").write(to: out.appendingPathComponent(folder.lastPathComponent + ".analyse.txt"), atomically: true, encoding: .utf8)
        }
        // Livres sans PDF, déjà au format du kit : les mots de la grammaire absents des livres de mots.
        let extra = StudyFolder(root.appendingPathComponent("extra", isDirectory: true))
        for id in try extra.bookIds() { try kit.save(try extra.book(id), try extra.choices(id)) }
        try kit.export(to: out.appendingPathComponent("Ma base.zip"))
        // Mots croisés dans les phrases sans sens donné par un livre de mots : ce qui manque aux listes.
        let books = StudySpelling.unified(try kit.bookIds().map(kit.book)).map { (book: $0, choices: StudyChoices()) }
        // Fiches de l'app liées à chaque leçon, avec leurs deux sens : un faux lien se voit à la relecture. Les fiches traduites sont hors du dépôt.
        let points = root.appendingPathComponent("fiches-ninjal.json")
        let link = LessonLink(try GrammarBook.shared.points + (FileManager.default.fileExists(atPath: points.path) ? JSONDecoder().decode([GrammarPoint].self, from: Data(contentsOf: points)) : []))
        try books.map(\.book).flatMap { book in
            book.lessons.map { lesson in
                ([book.level, lesson.id, book.inFrench(lesson.meaning)] + link.cards(for: lesson, level: book.level).map { "\($0.id) \($0.level) \($0.title) = \($0.meaning)" }).joined(separator: "\t")
            }
        }.joined(separator: "\n").write(to: out.appendingPathComponent("liens.txt"), atomically: true, encoding: .utf8)
        // Entrées en kana rangées sous leurs kanjis : un homophone se voit à son sens.
        let raw = try kit.bookIds().map(kit.book)
        try zip(raw, books).flatMap { old, new in zip(old.entries, new.book.entries).filter { $0.base != $1.base }.map { "\($0.base)\t\($1.base)\t\(old.french($0) ?? $0.meaning)\t\(old.title)\t\($0.id)" } }.joined(separator: "\n")
            .write(to: out.appendingPathComponent("entrees.txt"), atomically: true, encoding: .utf8)
        let joined = Dictionary(books.flatMap(\.book.sentences).flatMap(\.words).compactMap { word in word.kana.map { ("\($0)\t\(word.base)", 1) } }, uniquingKeysWith: +)
        try joined.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { "\($0.key)\t\($0.value)" }.joined(separator: "\n").write(to: out.appendingPathComponent("graphies.txt"), atomically: true, encoding: .utf8)
        try StudyIndex(books).words.map { "\($0.base)\t\($0.reading)\t\($0.meaning)\t\($0.lessons.count)\t\($0.lessons.first ?? "")" }.joined(separator: "\n")
            .write(to: out.appendingPathComponent("index.txt"), atomically: true, encoding: .utf8)
    }

    func testWholeWords() {
        func word(_ start: Int, _ end: Int, _ base: String, _ reading: String, _ kind: String = "名詞-普通名詞-一般") -> StudyWord {
            StudyWord(start: start, end: end, tail: end, base: base, reading: reading, isSure: true, kind: kind, form: "")
        }
        func sentence(_ ja: String, _ words: [StudyWord]) -> StudySentence { StudySentence(id: "a#1", lesson: "a", page: 0, ja: ja, reading: "", translation: "", state: .sure, words: words) }
        let whole = ["自転車": "じてんしゃ", "上空": "じょうくう", "日本語": "にほんご"]
        let joined = sentence("自転車で行く。", [word(0, 2, "自転", "じてん"), word(4, 6, "行く", "いく", "動詞-非自立可能")]).joining(whole)
        XCTAssertEqual(joined.words.map(\.base), ["自転車", "行く"])
        XCTAssertEqual(joined.words[0].range, 0..<3)
        XCTAssertEqual(joined.words[0].reading, "じてんしゃ")
        XCTAssertEqual(sentence("地球上空気", [word(0, 2, "地球", "ちきゅう"), word(2, 3, "上", "じょう"), word(3, 5, "空気", "くうき")]).joining(whole).words.count, 3)
        XCTAssertEqual(sentence("日本語", [word(0, 2, "日本", "にっぽん")]).joining(whole).words[0].base, "日本")
    }

    func testCorrections() {
        func draft(_ number: Int, _ word: String, page: Int = 4) -> VocabularyPages.Draft {
            var draft = VocabularyPages.Draft(number: number, page: page, section: 0)
            (draft.word, draft.meaning, draft.isLoose) = (word, "lu", true)
            return draft
        }
        let sections = [VocabularyPages.Section(title: "一", meaning: "", page: 1), VocabularyPages.Section(title: "二", meaning: "", page: 5)]
        let text = "# essai\n1||=いぬ||||\n@4\n2|猫|ねこ|||cat| # vu\n@5!\n4|鳥|とり|鳥です。|とり|bird|It's a bird.\n+ 小鳥 : small bird\n@6\n3|||-|||\n7|-|||||"
        let now = WordCorrections(text).applied(to: [draft(1, "犬"), draft(2, "描"), draft(3, "魚", page: 6), draft(7, "二回目", page: 6), draft(9, "faux", page: 5)], sections: sections)
        XCTAssertEqual(now.map(\.word), ["犬", "猫", "魚", "鳥", "小鳥"])
        XCTAssertEqual(now.map(\.meaning), ["lu", "cat", "lu", "bird", "small bird"])
        XCTAssertEqual(now[0].reading, "いぬ")
        XCTAssertEqual(now.map(\.isLoose), [false, false, false, false, false])
        XCTAssertEqual(now[4].rank, 1)
        XCTAssertEqual(now[3].section, 1)
        XCTAssertEqual(StudyEntry(now[0], lesson: "l", nil).reading, "いぬ")
        XCTAssertTrue(StudyEntry(now[0], lesson: "l", nil).isSure)
    }
}
