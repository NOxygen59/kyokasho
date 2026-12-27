// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import MorphologyKit
import XCTest
@testable import StudyKit

/// Mesure sur de vrais manuels, hors du dépôt : `KYOKASHO_MANUELS` (un dossier par livre, contenant ses `ovisocr2-N.md`), et
/// `KYOKASHO_UNIDIC` (dictionnaire de l'analyseur, facultatif). N'affiche que des comptes ; les phrases
/// douteuses vont dans le fichier `KYOKASHO_MANUELS_DETAIL`, hors du dépôt.
final class ManualCorpusTests: XCTestCase {
    static func books() throws -> [(StudyBook, StudyChoices)] {
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["KYOKASHO_MANUELS"].map(URL.init(fileURLWithPath:)) else { throw XCTSkip("manuels absents") }
        let mecab = try environment["KYOKASHO_UNIDIC"].map { try MeCab(dictionary: URL(fileURLWithPath: $0)) }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter(\.hasDirectoryPath).sorted { $0.path < $1.path }.map { folder in
            var pages: [Int: String] = [:]
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.lastPathComponent.hasPrefix("ovisocr2-") {
                if let page = Int(file.deletingPathExtension().lastPathComponent.dropFirst(9)) { pages[page] = try String(contentsOf: file, encoding: .utf8) }
            }
            let start = Date()
            let book = try ManualReader.read(id: folder.lastPathComponent, title: "JLPT \(folder.lastPathComponent.uppercased())", pages: pages, tokens: mecab.map { $0.tokens })
            print("\(folder.lastPathComponent) : lu en \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            return (book, book.reserving(StudyChoices()))
        }
    }

    func testRealManuals() throws {
        let detail = ProcessInfo.processInfo.environment["KYOKASHO_MANUELS_DETAIL"].map(URL.init(fileURLWithPath:))
        var lines: [String] = []
        for (book, choices) in try Self.books() {
            let states = Dictionary(grouping: book.sentences, by: \.state).mapValues(\.count)
            let sure = book.sentences.filter { $0.state == .sure }
            let link = LessonLink(GrammarBook.shared.points)
            print("""
            \(book.id) \(book.level) \(book.layout ?? "?") : \(book.lessons.count) leçons, \(book.sentences.count) phrases \(states.map { "\($0.key.rawValue) \($0.value)" }.sorted())
              tournure retrouvée \(sure.filter { $0.mark != nil }.count)/\(sure.count) ; leçons sans repère \(book.lessons.filter { lesson in !sure.contains { $0.lesson == lesson.id && $0.mark != nil } }.count)
              réservées \(choices.reserved.count), dont repérées \(book.sentences.filter { choices.reserved.contains($0.id) && $0.mark != nil }.count) ; mots \(sure.reduce(0) { $0 + $1.words.count })
              leçons reliées à une fiche \(book.lessons.filter { !link.cards(for: $0, level: book.level).isEmpty }.count) ; sans construction \(book.lessons.filter(\.forms.isEmpty).count) ; sans sens \(book.lessons.filter(\.meaning.isEmpty).count)
            """)
            XCTAssertEqual(Set(book.sentences.map(\.id)).count, book.sentences.count)
            if book.isWordList {
                let numbers = Set(book.entries.compactMap { Int($0.id) }), missing = (1...(numbers.max() ?? 1)).filter { !numbers.contains($0) }
                print("  mots \(numbers.count) numérotés, \(book.entries.count - numbers.count) voisins, sûrs \(book.entries.filter(\.isSure).count), sans sens \(book.entries.filter(\.meaning.isEmpty).count), numéros absents \(missing.count)")
                XCTAssertEqual(Set(book.entries.map(\.id)).count, book.entries.count)
                lines.append("== \(book.id) mots ; absents \(missing)")
                lines += book.entries.map { "\($0.isSure ? "=" : "?") \($0.id) p\($0.page) \($0.word) | \($0.reading) | \($0.kind) | \($0.meaning)" }
            }
            lines.append("== \(book.id)")
            for sentence in book.sentences {
                switch sentence.state {
                case .doubtful: lines.append("? p\(sentence.page) \(sentence.ja) | \(sentence.reading)")
                case .incomplete: lines.append("… p\(sentence.page) \(sentence.ja) | \(sentence.reading) | \(sentence.translation)")
                case .sure, .plausible:
                    let marked = sentence.mark.map { String(Array(sentence.ja)[$0]) } ?? "∅"
                    lines.append("\(sentence.state == .sure ? "=" : "~") \(sentence.id) [\(marked)] \(sentence.ja) :: \(sentence.words.map { "\($0.base)/\($0.reading)\($0.isSure ? "" : "?")" }.joined(separator: " "))")
                }
            }
        }
        if let detail { try lines.joined(separator: "\n").write(to: detail, atomically: true, encoding: .utf8) }
    }
}

/// Questions composées sur de vrais manuels et de vrais dictionnaires (`KYOKASHO_DICTIONNAIRES` : dossier de `dictionaries.sqlite`,
/// `KYOKASHO_KANJIVG` : tracés). Écrit des exemples dans `KYOKASHO_EXAMEN`, pour les relire.
final class ExamCorpusTests: XCTestCase {
    func testRealExam() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let output = environment["KYOKASHO_EXAMEN"], let folder = environment["KYOKASHO_DICTIONNAIRES"], let drawings = environment["KYOKASHO_KANJIVG"] else { throw XCTSkip("dictionnaires absents") }
        let database = try DictionaryDatabase.open(directory: URL(fileURLWithPath: folder))
        let ids = Set(try database.dictionaries().compactMap(\.id))
        let start = Date()
        let neighbours = try KanjiNeighbours(database: database, dictionaryIds: ids, drawings: KanjiDrawings(Data(contentsOf: URL(fileURLWithPath: drawings))))
        print("kanjis lus en \(Date().timeIntervalSince(start)) s")
        let lookups = ExamLookups(readings: { word in
            Set(((try? database.terms(matching: [word], dictionaryIds: ids, withGlossary: false)) ?? []).filter { $0.expression == word }.map { ReadingCheck.hiragana($0.reading.isEmpty ? $0.expression : $0.reading) })
        }, sounds: { neighbours.sounds($0) }, lookalikes: { neighbours.lookalikes($0) })
        var lines: [String] = []
        for (book, choices) in try ManualCorpusTests.books() {
            let known = book.examSentences(choices, reserved: false), pool = book.examSentences(choices, reserved: true)
            let builder = ExamBuilder(known: known, lookups: lookups)
            var clock = Date()
            let capacity = builder.capacity(of: pool)
            print("\(book.id) : \(pool.count) phrases, possibles \(ExamPart.allCases.map { "\($0.japanese) \(capacity[$0] ?? 0)" }) en \(Date().timeIntervalSince(clock)) s")
            var random = SeededRandom(7)
            clock = Date()
            let questions = builder.questions(ExamPart.allCases.reduce(into: [:]) { $0[$1] = $1.count * 2 }, from: pool, using: &random)
            print("\(questions.count) questions en \(Date().timeIntervalSince(clock)) s")
            XCTAssertEqual(Set(questions.map(\.sentence.key)).count, questions.count)
            lines.append("== \(book.id)")
            for question in questions {
                let text = Array(question.sentence.ja)
                let choices = question.choices.enumerated().map { $0.offset == question.answer ? "[\($0.element)]" : $0.element }.joined(separator: " / ")
                lines.append("\(question.part.japanese) \(String(text[..<question.zone.lowerBound]))【\(String(text[question.zone]))】\(String(text[question.zone.upperBound...])) → \(choices)")
            }
        }
        try lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
