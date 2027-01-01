// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import Foundation
import ReviewKit
import StudyKit

/// Ce que les dictionnaires de l'iPad disent des mots et des kanjis des leçons, lu en une fois : une liste de mille mots ne les rouvre pas
/// ligne par ligne. Rien n'est gardé sur le disque.
@MainActor
final class StudyWords: ObservableObject {
    static let shared = StudyWords()

    struct Word: Sendable {
        let reading: String, meaning: String
    }
    struct Kanji: Sendable {
        let meaning: String, on: [String], kun: [String]
        /// « シ・ため » : une carte de kanji s'y reconnaît.
        var readings: String { (on.prefix(2) + kun.prefix(2)).joined(separator: "・") }
    }

    @Published private(set) var words: [String: Word] = [:]
    @Published private(set) var kanji: [Character: Kanji] = [:]
    /// Place de chaque mot dans l'ordre des kana.
    private(set) var ranks: [String: Int] = [:]
    /// Clés d'une carte faite quand ce mot n'était connu qu'en kana.
    private var kanaKeys: [String: [String]] = [:]
    /// Change avec ce qui est chargé.
    private(set) var loaded = ""
    private var lookups: (key: String, value: ExamLookups)?

    /// Les dictionnaires consultés : change quand l'un d'eux arrive, part ou est mis à jour.
    static func key(_ dictionary: DictionaryModel) -> String {
        dictionary.dictionaries.filter { $0.enabled && !dictionary.lookupOptions.excludedDictionaryIds.contains($0.id ?? -1) }.map { "\($0.id ?? 0):\($0.termCount):\($0.kanjiCount)" }.joined(separator: ",")
    }

    private static func kanjiDictionaries(_ dictionary: DictionaryModel) -> [Int64] {
        dictionary.dictionaries.filter { $0.enabled && $0.kanjiCount > 0 && !dictionary.lookupOptions.excludedDictionaryIds.contains($0.id ?? -1) }
            .sorted { (EnglishSenses.isFrench(title: $0.title) ? 0 : 1, $0.priority) < (EnglishSenses.isFrench(title: $1.title) ? 0 : 1, $1.priority) }.compactMap(\.id)
    }

    /// `indexes` : du niveau le plus facile au plus difficile, comme les sens d'un mot.
    func load(_ indexes: [StudyIndex], _ dictionary: DictionaryModel) async {
        let listed = indexes.flatMap(\.words)
        var content = Hasher()
        for word in listed { content.combine([word.base, word.reading, word.meaning]); content.combine(word.kana) }
        let key = Self.key(dictionary) + "|\(content.finalize())"
        guard key != loaded, let database = dictionary.database else { return }
        let journey = DiagnosticJourney(.dictionnaire, "etude_mots")
        let ids = dictionary.activeTermDictionaryIds, kanjiIds = Self.kanjiDictionaries(dictionary)
        let wanted = listed.map { (expression: $0.base, readingHint: $0.reading) }, characters = Set(indexes.flatMap(\.kanji).map(\.character))
        // Le mot français choisi par NOxygen59 passe avant celui des dictionnaires.
        let kept = Dictionary(FrenchWords.shared.words.values.map { ($0.sense.expression, $0.text) }, uniquingKeysWith: { first, _ in first })
        let work = Task.detached(priority: .userInitiated) { () throws -> ([String: Word], [Character: Kanji], [String: Int]) in
            let own = Dictionary(grouping: listed, by: \.base).compactMapValues(StudyIndex.Word.merged).filter { !$0.value.meaning.isEmpty }
            var words = try database.lexiconWords(dictionaryIds: ids, expressions: wanted).mapValues { term in
                // Le sens du livre de mots d'abord : c'est celui qu'il apprend.
                let book = own[term.expression]
                return Word(reading: term.sortReading, meaning: kept[term.expression] ?? (book?.isFrench == true ? book?.meaning : nil) ?? term.summary(.french) ?? book?.meaning ?? term.summary(.english) ?? "")
            }
            // Un mot que les dictionnaires n'ont pas s'apprend aussi : lecture et sens viennent du livre.
            for (base, word) in own where words[base] == nil { words[base] = Word(reading: word.reading, meaning: word.meaning) }
            var kanji: [Character: Kanji] = [:]
            for character in characters {
                try Task.checkCancellation()
                kanji[character] = try Self.kanji(character, in: database, kanjiIds)
            }
            let locale = Locale(identifier: "ja_JP"), kana = listed.map { (base: $0.base, kana: words[$0.base]?.reading ?? $0.reading) }.sorted { $0.kana.compare($1.kana, locale: locale) == .orderedAscending }
            return (words, kanji, Dictionary(kana.enumerated().map { ($0.element.base, $0.offset) }, uniquingKeysWith: { first, _ in first }))
        }
        do {
            let found = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            // Un calcul abandonné ne remplace pas celui qui l'a suivi.
            guard !Task.isCancelled else { journey.cancel("etude_mots"); return }
            (ranks, words, kanji) = (found.2, found.0, found.1)
            kanaKeys = StudyIndex.kanaSpellings(listed).mapValues { $0.flatMap { kana in [kana, ""].map { StudyCard.key(expression: kana, reading: $0) } } }
            loaded = key
            journey.succeed("etude_mots", counts: [DiagnosticCount("resultats", words.count)])
        } catch is CancellationError { journey.cancel("etude_mots") } catch { journey.fail("etude_mots", error) }
    }

    private nonisolated static func kanji(_ character: Character, in database: DictionaryDatabase, _ ids: [Int64]) throws -> Kanji? {
        let rows = try database.kanji(String(character), dictionaryIds: Set(ids)).sorted { (ids.firstIndex(of: $0.dictionaryId) ?? 0) < (ids.firstIndex(of: $1.dictionaryId) ?? 0) }
        guard let first = rows.first else { return nil }
        func list(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }
        return Kanji(meaning: (rows.first { !$0.meanings.isEmpty }?.meanings.prefix(3) ?? []).joined(separator: ", "), on: list(first.onyomi), kun: list(first.kunyomi))
    }

    /// Ce qu'il faut aux questions sur les kanjis ; `nil` sans dictionnaire de kanji.
    func examLookups(_ dictionary: DictionaryModel) async -> ExamLookups? {
        let key = Self.key(dictionary)
        if let lookups, lookups.key == key { return lookups.value }
        guard let database = dictionary.database else { return nil }
        let ids = dictionary.activeTermDictionaryIds, kanjiIds = Set(Self.kanjiDictionaries(dictionary))
        do {
            let near = try await Task.detached(priority: .userInitiated) { try KanjiNeighbours(database: database, dictionaryIds: kanjiIds, drawings: LookupSession.drawings) }.value
            guard !near.isEmpty else { return nil }
            let value = ExamLookups(readings: { word in
                do {
                    return Set(try database.terms(matching: [word], dictionaryIds: ids, withGlossary: false).filter { $0.expression == word }.map { ReadingCheck.hiragana($0.reading.isEmpty ? $0.expression : $0.reading) })
                } catch {
                    // Mot tenu pour inconnu : aucune question n'est posée dessus.
                    Diagnostics.failure("etude_mots", zone: .dictionnaire, error: error, documentId: nil, once: true)
                    return []
                }
            }, sounds: { near.sounds($0) }, lookalikes: { near.lookalikes($0) })
            lookups = (key, value)
            return value
        } catch {
            Diagnostics.failure("etude_mots", zone: .dictionnaire, error: error, documentId: nil, once: true)
            return nil
        }
    }

    func reading(_ base: String) -> String { words[base]?.reading ?? StudyLibrary.shared.word(base)?.reading ?? "" }

    /// Lecture et premier sens ; d'après le livre si les dictionnaires n'ont pas ce mot.
    func brief(_ base: String) -> Word {
        guard let word = words[base] ?? StudyLibrary.shared.word(base).map({ Word(reading: $0.reading, meaning: $0.meaning) }) else { return Word(reading: "", meaning: "") }
        // Une précision entre parenthèses ne tient pas dans une pilule ; un sens qui n'est que cela reste entier.
        let bare = word.meaning.replacingOccurrences(of: "\\s*[(（][^)）]*[)）]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let meaning = (bare.isEmpty ? word.meaning : bare).split(whereSeparator: { ",;，；".contains($0) }).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        return Word(reading: word.reading, meaning: meaning.count > 28 ? meaning.prefix(27) + "…" : meaning)
    }

    // MARK: - Cartes

    private struct Place: Hashable {
        let book: String, page: Int
        /// Mot sans phrase, ou phrase dont la page a été retirée : une carte sans livre.
        init(_ book: StudyBook?, _ sentence: StudySentence?) {
            let page = sentence?.page ?? -1
            (self.book, self.page) = page < 0 ? ("", 0) : (book?.id ?? "", page)
        }
    }

    func key(_ word: String) -> String { StudyCard.key(expression: word, reading: words[word]?.reading ?? "") }
    /// La carte qui existe déjà pour ce mot, faite en kana avant l'arrivée d'un livre qui l'écrit en kanjis ; sinon celle à créer.
    func key(_ word: String, in keys: Set<String>) -> String {
        let key = key(word)
        return keys.contains(key) ? key : kanaKeys[word]?.first(where: keys.contains) ?? key
    }
    /// Toutes les clés à chercher dans les révisions.
    var cardKeys: [String] { words.keys.map { key($0) } + kanaKeys.values.joined() + kanji.keys.map { key($0) } }
    func key(_ character: Character) -> String { StudyCard.key(expression: String(character), reading: kanji[character]?.readings ?? "") }

    /// Une carte par mot, avec sa phrase du manuel. Renvoie le nombre de cartes créées ; un mot absent des dictionnaires prend le sens du livre, un mot sans phrase n'en montre pas.
    func addCards(_ bases: [String], from lesson: String?, _ app: AppModel, _ review: ReviewModel) async throws -> Int {
        let journey = DiagnosticJourney(.cartes, "etude_cartes")
        do {
            var byPage: [Place: [[String: String]]] = [:]
            for base in bases {
                guard let known = words[base] else { continue }
                let (place, fields) = await card(base, known, from: lesson, app)
                byPage[place, default: []].append(fields)
            }
            var added = 0
            for (place, fields) in byPage { added += try await review.addPageCards(fields, documentId: place.book, page: place.page) }
            _ = journey.succeed("etude_cartes")
            return added
        } catch {
            _ = journey.fail("etude_cartes", error)
            throw error
        }
    }

    /// `isOwnSense` : le sens donné est le bon, pas celui du dictionnaire (白, un plat).
    private func card(_ base: String, _ known: Word, isOwnSense: Bool = false, from lesson: String? = nil, _ app: AppModel) async -> (Place, [String: String]) {
        let term = isOwnSense ? nil : await app.dictionary.lookup(base).first { $0.expression == base && Self.isSame($0.reading, known.reading, base) }
        // Une phrase du manuel montrerait le sens courant.
        let example = isOwnSense ? nil : StudyLibrary.shared.sentences(with: base, in: lesson, limit: 1).first
        let sentence = example?.sentence.ja ?? "", source = example.map { app.source($0.book, page: $0.sentence.page) } ?? ""
        return (Place(example?.book, example?.sentence),
                term.map { CardFields.make(term: EnglishSenses.term($0, withFrench: FrenchWords.shared.french(for: $0)), sentence: sentence, source: source) }
                    ?? CardFields.lexicon(expression: base, reading: known.reading, meaning: known.meaning, sentence: sentence, source: source))
    }

    /// Un mot en kana a sa lecture vide ou répétée, selon la source.
    nonisolated static func isSame(_ a: String, _ b: String, _ base: String) -> Bool { (a.isEmpty ? base : a) == (b.isEmpty ? base : b) }

    /// Une carte par élément d'une liste toute faite. `addMissing` passe celles qui existent.
    func addCards(_ entries: [StudyCatalogue.Entry], _ app: AppModel, _ review: ReviewModel) async throws {
        let journey = DiagnosticJourney(.cartes, "etude_cartes")
        do {
            var byPage: [Place: [[String: String]]] = [:], own: [StudyCard] = []
            let kanjiIds = Self.kanjiDictionaries(app.dictionary), database = app.dictionary.database
            for entry in entries {
                if entry.isKanji, let character = entry.word.first {
                    // Mêmes lectures que la fiche du kanji : une seule carte, d'où qu'elle vienne.
                    let known = try await Task.detached(priority: .userInitiated) { try database.flatMap { try Self.kanji(character, in: $0, kanjiIds) } }.value
                    byPage[Place(nil, nil), default: []].append(CardFields.lexicon(expression: entry.word, reading: known?.readings ?? entry.reading,
                                                                                  meaning: entry.meaning, sentence: "", source: ""))
                } else {
                    let (place, fields) = await card(entry.word, Word(reading: entry.reading, meaning: entry.meaning), isOwnSense: entry.hasOwnSense || !entry.isWord, app)
                    guard entry.hasOwnSense else { byPage[place, default: []].append(fields); continue }
                    guard let deckId = review.defaultDeckId, let templateId = review.defaultTemplate?.id else {
                        throw NSError(domain: "Kyokasho.Cartes", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: String(localized: "Choisis un paquet et un modèle dans les réglages des cartes.")])
                    }
                    own.append(StudyCard(deckId: deckId, templateId: templateId, key: Self.key(entry.word, entry.reading, ownSense: entry.english), fields: fields,
                                         tags: ["kyokasho", "lexique"], sourceDocumentId: place.book, sourcePage: place.page))
                }
            }
            if !own.isEmpty {
                let cards = own, store = review.store
                _ = try await Task.detached(priority: .userInitiated) { try store.addMissing(cards) }.value
                review.refresh()
            }
            for (place, fields) in byPage { _ = try await review.addPageCards(fields, documentId: place.book, page: place.page) }
            _ = journey.succeed("etude_cartes")
        } catch {
            _ = journey.fail("etude_cartes", error)
            throw error
        }
    }

    /// Un sens propre à une liste a sa carte : 白 « intestin de porc grillé » n'est pas la carte de « blanc ».
    nonisolated private static func key(_ word: String, _ reading: String, ownSense: String) -> String { StudyCard.key(expression: word, reading: reading) + "|" + ownSense }

    /// Ceux qui ont déjà leur carte.
    nonisolated static func inReview(_ words: [(id: Int, word: String, reading: String, isKanji: Bool, ownSense: String)], _ store: ReviewStore) async throws -> Set<Int> {
        try await Task.detached(priority: .userInitiated) {
            let keys = try store.allKeys()
            // Les lectures d'un kanji changent d'un dictionnaire à l'autre : sa carte se reconnaît à ses katakana ou à ses points, qu'un mot n'a pas.
            let kanji = Set(keys.compactMap { key -> String? in
                let parts = key.split(separator: "|", omittingEmptySubsequences: false)
                guard parts.count == 2, parts[0].count == 1, parts[1].unicodeScalars.contains(where: { (0x30A1...0x30FB).contains($0.value) || $0 == "." }) else { return nil }
                return String(parts[0])
            })
            return Set(words.filter { item in
                if !item.ownSense.isEmpty { return keys.contains(Self.key(item.word, item.reading, ownSense: item.ownSense)) }
                if item.isKanji {
                    // 峠 n'a que « とうげ » : sa carte ressemble à celle du mot.
                    return kanji.contains(item.word) || keys.contains(StudyCard.key(expression: item.word, reading: item.reading))
                }
                let isKana = item.reading.isEmpty || item.reading == item.word
                return (isKana ? ["", item.word] : [item.reading]).contains { keys.contains(StudyCard.key(expression: item.word, reading: $0)) }
            }.map(\.id))
        }.value
    }

    /// Le français des dictionnaires de l'iPad pour les mots que la liste n'a qu'en anglais.
    func french(_ entries: [StudyCatalogue.Entry], _ dictionary: DictionaryModel) async throws -> [Int: String] {
        let missing = entries.filter { $0.isWord && $0.french.isEmpty && !$0.hasOwnSense }, ids = dictionary.activeTermDictionaryIds
        guard !missing.isEmpty, let database = dictionary.database else { return [:] }
        return try await Task.detached(priority: .userInitiated) {
            let found = try database.lexiconWords(dictionaryIds: ids, expressions: missing.map { (expression: $0.word, readingHint: $0.reading) })
            return Dictionary(uniqueKeysWithValues: missing.compactMap { entry in
                found[entry.word].flatMap { Self.isSame($0.sortReading, entry.reading, entry.word) ? $0.summary(.french) : nil }.map { (entry.id, $0) }
            })
        }.value
    }

    func addCard(_ character: Character, _ app: AppModel, _ review: ReviewModel) async throws {
        guard let known = kanji[character] else { return }
        let journey = DiagnosticJourney(.cartes, "etude_cartes")
        do {
            let word = StudyLibrary.shared.kanji(character)?.words.first, example = word.flatMap { StudyLibrary.shared.sentences(with: $0, limit: 1).first }
            let fields = CardFields.lexicon(expression: String(character), reading: known.readings, meaning: known.meaning, sentence: example?.sentence.ja ?? "",
                                            source: example.map { app.source($0.book, page: $0.sentence.page) } ?? "")
            let place = Place(example?.book, example?.sentence)
            _ = try await review.addPageCards([fields], documentId: place.book, page: place.page)
            _ = journey.succeed("etude_cartes")
        } catch {
            _ = journey.fail("etude_cartes", error)
            throw error
        }
    }
}

extension AppModel {
    /// « JLPT N2 · p. 74 » ; un livre retiré de la bibliothèque garde son titre et le numéro de sa page, une page retirée le titre seul.
    func source(_ book: StudyBook, page: Int) -> String { page < 0 ? book.title : "\(book.title) · p. \(pageLabel(page, of: book.id))" }
    /// Le livre est dans la bibliothèque, et il a encore cette page.
    func canOpen(_ page: Int, of book: String) -> Bool { page >= 0 && documents.contains { $0.id == book } }
    func pageLabel(_ page: Int, of book: String) -> String { documents.first { $0.id == book }?.pageLabel(page) ?? "\(page + 1)" }
}
