// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import MorphologyKit
import XCTest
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
/// par l'IA (`ovisocr2-N.md`) et, s'il y en a, `corrections*.txt`, `francais.json` et `choix.json` ; `KYOKASHO_UNIDIC`, l'analyseur.
/// Le résultat va à côté, dans `sortie/`.
final class KitWorkshopTests: XCTestCase {
    private struct Cover: Decodable { let id, title: String; let control: Int? }

    func testWorkshop() throws {
        let environment = ProcessInfo.processInfo.environment, files = FileManager.default
        guard let root = environment["KYOKASHO_ATELIER"].map(URL.init(fileURLWithPath:)), let unidic = environment["KYOKASHO_UNIDIC"] else { throw XCTSkip("atelier absent") }
        let mecab = try MeCab(dictionary: URL(fileURLWithPath: unidic)), out = root.appendingPathComponent("sortie", isDirectory: true)
        if files.fileExists(atPath: out.path) { try files.trashItem(at: out, resultingItemURL: nil) }
        let kit = StudyFolder(out.appendingPathComponent("kit", isDirectory: true))
        for folder in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where files.fileExists(atPath: folder.appendingPathComponent("livre.json").path) {
            func data(_ name: String) throws -> Data? { files.fileExists(atPath: folder.appendingPathComponent(name).path) ? try Data(contentsOf: folder.appendingPathComponent(name)) : nil }
            let cover = try JSONDecoder().decode(Cover.self, from: XCTUnwrap(data("livre.json"))), names = try files.contentsOfDirectory(atPath: folder.path).sorted()
            var pages: [Int: String] = [:]
            for name in names where name.hasPrefix("ovisocr2-") && name.hasSuffix(".md") { pages[try XCTUnwrap(Int(name.dropFirst(9).dropLast(3)))] = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
            let corrections = try names.filter { $0.hasPrefix("corrections") && $0.hasSuffix(".txt") }.map { WordCorrections(try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8)) }
            var book = try ManualReader.read(id: cover.id, title: cover.title, pages: pages, tokens: mecab.tokens) { sections, entries in corrections.reduce(entries) { $1.applied(to: $0, sections: sections) } }
            book.control = cover.control ?? (corrections.isEmpty ? 0 : 1)
            book.french = try data("francais.json").map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            let choices = try data("choix.json").map { try JSONDecoder().decode(StudyChoices.self, from: $0) } ?? StudyChoices()
            book = ManualReader.applying(choices, to: book, tokens: mecab.tokens)
            try kit.save(book, book.reserving(choices))
            let again = try kit.book(cover.id)
            XCTAssertEqual(again.entries, book.entries)
            let states = Dictionary(grouping: book.sentences, by: \.state).mapValues(\.count), numbers = Set(book.entries.compactMap { Int($0.id) })
            let missing = numbers.isEmpty ? [] : (1...(numbers.max() ?? 1)).filter { !numbers.contains($0) }
            print("\(folder.lastPathComponent) : \(book.lessons.count) leçons, \(book.entries.count) mots, sûrs \(book.entries.filter(\.isSure).count), sans sens \(book.entries.filter(\.meaning.isEmpty).count), absents \(missing) ; phrases \(states.map { "\($0.key) \($0.value)" }.sorted())")
            let list = ["== \(folder.lastPathComponent) mots"] + book.entries.map { "\($0.isSure ? "=" : "?") \($0.id) p\($0.page) \($0.word) | \($0.reading) | \($0.kind) | \($0.meaning)" }
                + ["== \(folder.lastPathComponent)"] + book.sentences.map { "\($0.state) p\($0.page) \($0.id) \($0.ja) | \($0.reading) | \($0.translation)" }
            try list.joined(separator: "\n").write(to: out.appendingPathComponent(folder.lastPathComponent + ".txt"), atomically: true, encoding: .utf8)
        }
        try kit.export(to: out.appendingPathComponent("Ma base.zip"))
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
