// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import Foundation
import GrammarKit
import ReaderCore
import ReviewKit
import StudyKit

/// Les trois portes de l'accueil d'Étudier (maquette choisie par NOxygen59 le 01/01/2027). Chacune garde une liste en cours.
enum StudyDoor: String, CaseIterable, Identifiable {
    case words, kanji, grammar

    var id: Self { self }
    var title: String {
        switch self {
        case .words: return String(localized: "Mots")
        case .kanji: return String(localized: "Kanji")
        case .grammar: return String(localized: "Grammaire")
        }
    }
    var sign: String {
        switch self {
        case .words: return "語"
        case .kanji: return "字"
        case .grammar: return "文"
        }
    }
    /// Familles de l'atelier, dans l'ordre de la feuille. Le nom que NOxygen59 a choisi, sinon celui de l'atelier.
    fileprivate var sections: [(section: String, name: String)] {
        switch self {
        case .words: return [("jlpt", String(localized: "JLPT, par niveau")), ("domaines", String(localized: "Thèmes")), ("registres", String(localized: "Façons de parler")),
                             ("culture", String(localized: "Culture japonaise")), ("dialectes", String(localized: "Dialectes")), ("prepa", String(localized: "Préparation au JLPT")),
                             ("classes", String(localized: "Types de mots"))]
        case .kanji: return [("kanji", String(localized: "JLPT, par niveau")), ("ecole", String(localized: "École japonaise")), ("signes", String(localized: "Radicaux et nombres"))]
        case .grammar: return [("gram", String(localized: "JLPT, par niveau")), ("themes", String(localized: "Par thème"))]
        }
    }
    func counted(_ count: Int) -> String {
        switch self {
        case .words: return count == 1 ? String(localized: "1 mot") : String(localized: "\(count) mots")
        case .kanji: return String(localized: "\(count) kanji")
        case .grammar: return count == 1 ? String(localized: "1 tournure") : String(localized: "\(count) tournures")
        }
    }
    func learn(_ count: Int) -> String {
        switch self {
        case _ where count == 0: return String(localized: "M'entraîner")
        case .words: return count == 1 ? String(localized: "Apprendre 1 mot") : String(localized: "Apprendre \(count) mots")
        case .kanji: return String(localized: "Apprendre \(count) kanji")
        case .grammar: return count == 1 ? String(localized: "Apprendre 1 tournure") : String(localized: "Apprendre \(count) tournures")
        }
    }
}

/// Une liste à apprendre : toute faite, ou les mots et les kanjis de ses manuels à un niveau.
struct StudyCourse: Identifiable, Hashable {
    enum Source: Hashable { case ready(StudyCatalogue.List), manuals(String) }
    let door: StudyDoor, source: Source
    let name: String, count: Int

    /// Gardé d'une version à l'autre.
    var id: String {
        switch source {
        case .ready(let list): return list.key
        case .manuals(let level): return "manuels/\(level)"
        }
    }
    var level: String {
        switch source {
        case .ready(let list): return list.level
        case .manuals(let level): return level
        }
    }

    /// La fiche d'un mot de ses manuels existe déjà, avec ses leçons ; celle d'une liste montre le sens de la liste.
    @MainActor func place(_ entry: StudyCatalogue.Entry) -> StudyPlace {
        guard case .manuals = source else { return StudyCourses.shared.place(entry) }
        return entry.isKanji ? entry.word.first.map(StudyPlace.kanji) ?? .listed(entry) : .word(entry.word)
    }
}

/// Une liste, et où il en est. « Appris » : il s'en est souvenu en révision. « En cours » : la carte existe, rien de plus.
struct StudyTally: Equatable, Sendable {
    var learned = 0, started = 0
    var isEmpty: Bool { learned + started == 0 }

    init(_ states: [StudyCards.State] = []) { for state in states { learned += state == .learned ? 1 : 0; started += state == .started ? 1 : 0 } }
}

/// Retrouve la carte d'un élément d'une liste, d'où que la carte vienne.
struct StudyKeys: Sendable {
    let keys: Set<String>
    private let kanji: Set<String>

    init(_ keys: Set<String>) {
        self.keys = keys
        // Les lectures d'un kanji changent d'un dictionnaire à l'autre : sa carte se reconnaît à ses katakana ou à ses points, qu'un mot n'a pas.
        kanji = Set(keys.compactMap { key -> String? in
            let parts = key.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 1, parts[1].unicodeScalars.contains(where: { (0x30A1...0x30FB).contains($0.value) || $0 == "." }) else { return nil }
            return String(parts[0])
        })
    }

    static func all(_ store: ReviewStore) async throws -> StudyKeys {
        try await Task.detached(priority: .userInitiated) { StudyKeys(try store.allKeys()) }.value
    }

    func contains(_ item: StudyCatalogue.Mark) -> Bool {
        if !item.cardSense.isEmpty { return keys.contains(StudyCard.key(expression: item.word, reading: item.reading, ownSense: item.cardSense)) }
        // 峠 n'a que « とうげ » : sa carte ressemble à celle du mot.
        if item.isKanji { return kanji.contains(item.word) || keys.contains(StudyCard.key(expression: item.word, reading: item.reading)) }
        let isKana = item.reading.isEmpty || item.reading == item.word
        return (isKana ? ["", item.word] : [item.reading]).contains { keys.contains(StudyCard.key(expression: item.word, reading: $0)) }
    }
}

struct StudyCards: Sendable {
    enum State: Hashable, Sendable { case new, started, learned }
    let all: StudyKeys, learned: StudyKeys

    static func read(_ store: ReviewStore) async throws -> StudyCards {
        try await Task.detached(priority: .userInitiated) { StudyCards(all: StudyKeys(try store.allKeys()), learned: StudyKeys(try store.learnedKeys())) }.value
    }

    /// Écritures des cartes, pour les chercher dans les listes.
    var words: Set<String> { Set(all.keys.map { String($0.prefix { $0 != "|" }) }) }

    func state(_ mark: StudyCatalogue.Mark) -> State { learned.contains(mark) ? .learned : all.contains(mark) ? .started : .new }

    func tally(_ marks: [StudyCatalogue.Mark]) -> StudyTally { StudyTally(marks.map(state)) }
}

/// Ce qu'on apprend en une fois. `isFree` : tout a déjà sa carte, on s'entraîne sans rien ajouter.
struct StudySession: Identifiable {
    let id = UUID()
    let course: StudyCourse, entries: [StudyCatalogue.Entry], isFree: Bool
}

/// Les listes à apprendre, celle de chaque porte, et la progression dans chacune.
@MainActor
final class StudyCourses: ObservableObject {
    static let shared = StudyCourses()
    /// Livrées avec le paquet privé seulement : sans elles, il reste ses manuels.
    static let bundled = Bundle.main.url(forResource: "listes", withExtension: "sqlite")
    static let batch = 5
    enum Failure: LocalizedError {
        case stillReading
        var errorDescription: String? { String(localized: "Les mots de tes manuels se lisent encore. Réessaie dans un instant.") }
    }

    struct Family: Identifiable {
        let id: String, name: String, courses: [StudyCourse]
    }

    @Published private(set) var catalogue: StudyCatalogue?
    @Published private(set) var tallies: [String: StudyTally] = [:]
    @Published private(set) var error: String?
    @Published private var chosen = Dictionary(uniqueKeysWithValues: StudyDoor.allCases.compactMap { door in UserDefaults.standard.string(forKey: "study.course.\(door.rawValue)").map { (door, $0) } })
    /// Change quand une carte vient d'être faite ici.
    @Published private(set) var added = 0
    private var lists: [StudyCatalogue.List] = []
    private var turn = 0
    /// Ce que l'app sait déjà expliquer, par tournure ; `nil` : plusieurs sens, elle ne devine pas.
    private var lessons: (revision: UUID, byTitle: [String: StudyItem?])?

    func open() async {
        guard catalogue == nil, let url = Self.bundled else { return }
        do {
            let (catalogue, lists) = try await Task.detached(priority: .userInitiated) {
                let catalogue = try StudyCatalogue(url: url)
                return (catalogue, try catalogue.lists())
            }.value
            self.lists = lists
            self.catalogue = catalogue
        } catch { self.error = String(localized: "Listes illisibles : \(error.localizedDescription)") }
    }

    /// Les leçons toutes faites, à côté de celles de ses manuels.
    var readyLessons: [StudyCatalogue.List] { lists.filter { $0.section == "lecons" } }

    func families(_ door: StudyDoor) -> [Family] {
        var families = door.sections.compactMap { section, name -> Family? in
            let own = lists.filter { $0.section == section }.map { StudyCourse(door: door, source: .ready($0), name: $0.name, count: $0.count) }
            return own.isEmpty ? nil : Family(id: section, name: name, courses: own)
        }
        let own = GrammarBook.levels.compactMap { level -> StudyCourse? in
            guard door != .grammar, let index = StudyLibrary.shared.shelf.index[level] else { return nil }
            let count = door == .words ? index.words.count : index.kanji.count
            return count == 0 ? nil : StudyCourse(door: door, source: .manuals(level), name: door == .words ? String(localized: "Mots de mes manuels \(level)") : String(localized: "Kanji de mes manuels \(level)"), count: count)
        }
        if !own.isEmpty { families.insert(Family(id: "manuels", name: String(localized: "Mes manuels"), courses: own), at: min(1, families.count)) }
        return families
    }

    /// La liste en cours ; au début, celle du JLPT à son niveau.
    func current(_ door: StudyDoor, level: String) -> StudyCourse? {
        let courses = families(door).flatMap(\.courses)
        return courses.first { $0.id == chosen[door] } ?? courses.first { $0.level == level } ?? courses.first
    }

    func choose(_ course: StudyCourse) {
        chosen[course.door] = course.id
        UserDefaults.standard.set(course.id, forKey: "study.course.\(course.door.rawValue)")
    }

    /// Un même nom pour les mots et pour les kanjis d'un niveau de ses manuels.
    func tally(_ course: StudyCourse) -> StudyTally { tallies["\(course.door.rawValue)/\(course.id)"] ?? StudyTally() }

    /// Où il en est dans toutes les listes, lu en une fois.
    func refresh(_ review: ReviewModel) async {
        turn += 1
        let turn = turn, store = review.store, catalogue = catalogue
        do {
            let cards = try await StudyCards.read(store)
            let patterns = lists.filter { list in StudyDoor.grammar.sections.contains { $0.section == list.section } }
            let (found, grammar) = try await Task.detached(priority: .userInitiated) {
                (try catalogue?.marks(of: cards.words).mapValues(cards.tally) ?? [:], try patterns.map { ($0.id, try catalogue?.marks($0) ?? []) })
            }.value
            // Un relevé plus récent est déjà parti.
            guard turn == self.turn else { return }
            // Une tournure est aussi suivie par la carte de sa leçon.
            let learned = Dictionary(uniqueKeysWithValues: grammar.map { id, marks in (id, StudyTally(marks.map { state($0, cards) })) })
            var tallies: [String: StudyTally] = [:]
            for door in StudyDoor.allCases {
                for course in families(door).flatMap(\.courses) {
                    switch course.source {
                    case .ready(let list): tallies["\(door.rawValue)/\(course.id)"] = learned[list.id] ?? found[list.id]
                    case .manuals: tallies["\(door.rawValue)/\(course.id)"] = StudyTally(Array(states(manualMarks(course), course, cards).values))
                    }
                }
            }
            self.tallies = tallies
        } catch { self.error = String(localized: "Progression illisible : \(error.localizedDescription)") }
    }

    // MARK: - Une tournure

    /// Le tiret du milieu compte : つ〜つ (tour à tour) n'est pas つつ (tout en).
    private static func naked(_ title: String) -> String {
        title.replacingOccurrences(of: "〜", with: "～").replacingOccurrences(of: "~", with: "～").filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: "～"))
    }

    /// La leçon ou la fiche qui explique une tournure d'une liste : même fiche, même carte, même progression.
    func lesson(_ word: String) -> StudyItem? {
        let shelf = StudyLibrary.shared.shelf
        if lessons?.revision != shelf.revision {
            var byTitle: [String: StudyItem?] = [:]
            for item in GrammarBook.levels.flatMap({ shelf.items[$0] ?? [] }) {
                // « 〜そうだ (ouï-dire) » n'est qu'un des emplois de そうだ : cette tournure n'est reliée à rien.
                let point = item.explained?.title.split(separator: " ") ?? [], parts = { (title: String) in title.split(whereSeparator: { "・/／".contains($0) }).map { Self.naked(String($0)) } }
                let unsure = point.count > 1 ? parts(String(point[0])) : []
                for title in Set(parts(item.title) + (point.first.map { parts(String($0)) } ?? [])) {
                    if unsure.contains(title) { byTitle[title] = .some(nil) } else if let known = byTitle[title] { if known?.cardKey != item.cardKey { byTitle[title] = .some(nil) } } else { byTitle[title] = item }
                }
            }
            lessons = (shelf.revision, byTitle)
        }
        let title = Self.naked(word)
        // Un seul kana (と, が) a plusieurs emplois que son écriture ne distingue pas, et ～本 (compteur) n'est pas 本.
        guard title.count > 1 || word.count == 1 && word.contains(where: Furigana.isKanji) else { return nil }
        return lessons?.byTitle[title] ?? nil
    }

    func place(_ entry: StudyCatalogue.Entry) -> StudyPlace { entry.isGrammar ? lesson(entry.word).map { .item($0.id) } ?? .listed(entry) : .listed(entry) }

    func state(_ mark: StudyCatalogue.Mark, _ cards: StudyCards) -> StudyCards.State {
        let own = cards.state(mark)
        guard mark.isGrammar, own != .learned, let key = lesson(mark.word)?.cardKey else { return own }
        return cards.learned.keys.contains(key) ? .learned : cards.all.keys.contains(key) ? .started : own
    }

    // MARK: - Une liste

    private func manualMarks(_ course: StudyCourse) -> [StudyCatalogue.Mark] {
        guard case .manuals(let level) = course.source, let index = StudyLibrary.shared.shelf.index[level] else { return [] }
        let words = StudyWords.shared
        return course.door == .kanji
            ? index.kanji.enumerated().map { .init(id: $0.offset, word: String($0.element.character), reading: words.kanji[$0.element.character]?.readings ?? "", level: level, isKanji: true) }
            : index.words.enumerated().map { .init(id: $0.offset, word: $0.element.base, reading: words.words[$0.element.base]?.reading ?? $0.element.reading, level: level) }
    }

    func marks(_ course: StudyCourse) async throws -> [StudyCatalogue.Mark] {
        guard case .ready(let list) = course.source else { return manualMarks(course) }
        guard let catalogue else { return [] }
        return try await Task.detached(priority: .userInitiated) { try catalogue.marks(list) }.value
    }

    func states(_ marks: [StudyCatalogue.Mark], _ course: StudyCourse, _ cards: StudyCards) -> [Int: StudyCards.State] {
        Dictionary(uniqueKeysWithValues: marks.map { mark in
            guard case .manuals = course.source, !mark.isKanji else { return (mark.id, state(mark, cards)) }
            // Une carte faite en kana avant l'arrivée d'un livre qui l'écrit en kanjis.
            let key = StudyWords.shared.key(mark.word, in: cards.all.keys)
            return (mark.id, cards.learned.keys.contains(key) ? .learned : cards.all.keys.contains(key) ? .started : .new)
        })
    }

    func entries(_ marks: [StudyCatalogue.Mark], of course: StudyCourse, _ dictionary: DictionaryModel) async throws -> [StudyCatalogue.Entry] {
        let words = StudyWords.shared
        guard case .ready(let list) = course.source else {
            return marks.map { mark in
                let meaning = mark.isKanji ? mark.word.first.flatMap { words.kanji[$0]?.meaning } : words.words[mark.word]?.meaning
                return .init(id: mark.id, word: mark.word, reading: mark.reading, french: meaning ?? "", level: mark.level, isKanji: mark.isKanji, isWord: !mark.isKanji)
            }
        }
        guard let catalogue else { return [] }
        let ids = marks.map(\.id)
        var found = try await Task.detached(priority: .userInitiated) { try catalogue.entries(list, ids) }.value
        let french = try await words.french(found, dictionary)
        for index in found.indices { if let better = french[found[index].id] { found[index].french = better } }
        return found
    }

    /// Les cinq prochains sans carte ; quand il n'y en a plus, cinq au hasard parmi les siens. `nil` : rien à demander.
    func session(_ course: StudyCourse, among shown: [StudyCatalogue.Mark]? = nil, _ dictionary: DictionaryModel, _ review: ReviewModel) async throws -> StudySession? {
        // Un mot dont la fiche n'est pas encore lue n'aurait pas de carte à la fin.
        if case .manuals = course.source, !StudyWords.shared.isReady { throw Failure.stillReading }
        var marks = shown ?? []
        if shown == nil { marks = try await self.marks(course) }
        let states = states(marks, course, try await StudyCards.read(review.store)), new = marks.filter { states[$0.id] == .new }
        for (pool, isFree) in [(new, false), (marks.filter { states[$0.id] != .new }.shuffled(), true)] {
            var batch: [StudyCatalogue.Entry] = [], rest = pool[...]
            // Une tournure sans sens ne peut pas se demander.
            while batch.count < Self.batch, !rest.isEmpty {
                let order = rest.prefix(20).map(\.id), found = try await entries(Array(rest.prefix(20)), of: course, dictionary)
                let byId = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
                batch += order.compactMap { byId[$0] }.filter { !$0.meaning.isEmpty }
                rest = rest.dropFirst(20)
            }
            if !batch.isEmpty { return StudySession(course: course, entries: Array(batch.prefix(Self.batch)), isFree: isFree) }
        }
        return nil
    }

    func add(_ entries: [StudyCatalogue.Entry], of course: StudyCourse, _ app: AppModel, _ review: ReviewModel) async throws {
        if case .manuals = course.source {
            _ = try await StudyWords.shared.addCards(entries.filter { !$0.isKanji }.map(\.word), from: nil, app, review)
            for character in entries.filter(\.isKanji).compactMap(\.word.first) { try await StudyWords.shared.addCard(character, app, review) }
        } else {
            // Une tournure déjà expliquée par l'app prend la carte de sa leçon, avec ses phrases.
            let library = StudyLibrary.shared
            for item in entries.filter(\.isGrammar).compactMap({ lesson($0.word) }) {
                let source = item.book.flatMap(library.book).map { app.source($0, page: library.sentences(item).first?.page ?? item.lesson?.page ?? -1) } ?? ""
                try await GrammarModel.shared.addCard(item, source: source, app.dictionary, review)
            }
            try await StudyWords.shared.addCards(entries.filter { !$0.isGrammar || lesson($0.word) == nil }, app, review)
        }
        cardAdded()
    }

    /// Une carte faite depuis une fiche.
    func cardAdded() { added += 1 }
}

extension StudyCatalogue.Entry {
    var mark: StudyCatalogue.Mark { .init(id: id, word: word, reading: reading, level: level, isKanji: isKanji, isGrammar: isGrammar, ownSense: hasOwnSense ? english : "") }
}
