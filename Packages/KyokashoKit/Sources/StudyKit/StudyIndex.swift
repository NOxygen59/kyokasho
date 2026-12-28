// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// « わかる » et « 分かる » sont un seul mot : les livres faciles l'écrivent en kana, les autres en kanjis. Sans ça, il aurait deux fiches et deux cartes.
public enum StudySpelling {
    /// Dans « という », « ものだ » ou « 食べたほうがいい », ces mots sont de la grammaire : ils restent en kana, et ces phrases n'illustrent pas le mot
    /// d'une liste (« ため », même âge).
    public static let tools: Set<String> = ["いう", "もの", "もん", "こと", "とき", "ほう", "ふう", "よう", "ところ", "わけ", "ため", "まま", "うち"]

    /// Place d'un mot que l'analyseur n'a pas reconnu dans la phrase de son livre : tel quel, ou sans sa dernière lettre, celle qui se conjugue.
    public static func place(of base: String, reading: String, in text: String) -> Range<Int>? {
        for form in [base, reading].flatMap({ [$0, String($0.dropLast())] }) where form.count > 1 {
            let parts = text.components(separatedBy: form)
            if parts.count == 2 { return parts[0].count..<(parts[0].count + form.count) }
        }
        return nil
    }

    /// Un mot écrit en kana prend la forme en kanjis des livres, si c'est presque le seul mot lu ainsi (« しごと », 仕事) et s'il s'y écrit souvent
    /// en kanjis. « すむ », habiter ou finir, reste en kana : l'analyseur s'y trompe.
    public static func unified(_ books: [StudyBook]) -> [StudyBook] {
        /// Par écriture en kanjis, son rangement et ses lectures ; par écriture en kana, ses rangements.
        var lemmas: [String: String] = [:], readings: [String: [String: Int]] = [:], kana: [String: [String: Int]] = [:]
        for sentence in books.lazy.flatMap(\.sentences) {
            let text = Array(sentence.ja)
            for word in sentence.words where word.kana == nil {
                if word.base.contains(where: ReadingCheck.isKanji) {
                    lemmas[word.base] = word.lemma ?? word.base
                    readings[word.base, default: [:]][StudyIndex.reading(of: word, in: text), default: 0] += 1
                } else if !tools.contains(word.base), word.base.allSatisfy({ ("ぁ"..."ゖ").contains($0) || $0 == "ー" }) {
                    kana[word.base, default: [:]][word.lemma ?? word.base, default: 0] += 1
                }
            }
        }
        let entries = books.flatMap(\.entries), listed = Set(entries.map(\.base))
        for entry in entries where entry.base.contains(where: ReadingCheck.isKanji) { readings[entry.base, default: [:]][entry.reading, default: 0] += 1 }
        func most(_ counts: [String: Int]) -> (key: String, value: Int)? { counts.max { ($0.value, $1.key) < ($1.value, $0.key) } }
        /// Lecture habituelle, puis rangement, puis écriture.
        var sounds: [String: [String: [String: Int]]] = [:]
        for (base, found) in readings { sounds[most(found)!.key, default: [:]][lemmas[base] ?? base, default: [:]][base] = found.values.reduce(0, +) }
        var targets: [String: (lemma: String, kanji: String)] = [:]
        for (form, found) in kana {
            let words = (sounds[form] ?? [:]).mapValues { $0.values.reduce(0, +) }
            guard let word = most(words), word.value * 10 >= words.values.reduce(0, +) * 9, let count = found[word.key], let kanji = most(sounds[form]![word.key]!),
                  kanji.value * 3 >= count || listed.contains(kanji.key) && !listed.contains(form) else { continue }
            targets[form] = (word.key, kanji.key)
        }
        guard !targets.isEmpty else { return books }
        return books.map { book in
            var book = book, read: [String: Set<String>] = [:]
            for i in book.sentences.indices {
                for j in book.sentences[i].words.indices {
                    let word = book.sentences[i].words[j]
                    guard let target = targets[word.base], target.lemma == word.lemma ?? word.base else { continue }
                    read[book.sentences[i].id, default: []].insert(word.base)
                    (book.sentences[i].words[j].base, book.sentences[i].words[j].kana) = (target.kanji, word.base)
                }
            }
            // Un mot de liste suit sa phrase : seul, « はる » ne dit pas s'il est le printemps.
            for i in book.entries.indices where read[book.entries[i].sentence]?.contains(book.entries[i].base) == true { book.entries[i].base = targets[book.entries[i].base]!.kanji }
            return book
        }
    }
}

/// Mots et kanjis des leçons et des livres de mots, et les leçons où chacun revient : ce qui relie les trois. Construit sur les phrases du cours
/// seulement : une phrase gardée pour l'examen n'y laisse pas de trace.
public struct StudyIndex: Sendable {
    public struct Word: Identifiable, Hashable, Sendable {
        public var id: String { base }
        /// Forme de dictionnaire.
        public let base: String
        /// Lecture déduite de la forme écrite dans le livre. Un verbe irrégulier s'y trompe : le dictionnaire a le dernier mot.
        public fileprivate(set) var reading: String
        struct Sense: Hashable, Sendable {
            let text, reading: String
        }

        /// Sens donnés par les livres de mots, dans leur ordre (« bleu », puis « immature ») ; vide pour un mot croisé seulement dans des phrases.
        private(set) var senses: [Sense] = []
        /// Vrai si ces sens sont en français ; sinon, ils sont dans la langue du manuel.
        public private(set) var isFrench = false
        /// Ses écritures en kana dans les livres (« わかる » pour 分かる) : une carte faite avant la réunion des deux écritures est à ce nom.
        public fileprivate(set) var kana: Set<String> = []
        /// Clés `<livre>/<leçon>`, dans l'ordre des livres.
        public fileprivate(set) var lessons: [String]
        /// Un sens d'une autre lecture la montre : « 人気 », にんき, « popularité ; ひとけ : présence humaine ».
        public var meaning: String { senses.map { $0.reading == reading ? $0.text : "\($0.reading) : \($0.text)" }.joined(separator: " ; ") }

        fileprivate init(base: String, reading: String, lessons: [String]) { (self.base, self.reading, self.lessons) = (base, reading, lessons) }

        /// Un sens de plus, s'il apprend quelque chose : « voir » n'ajoute rien à « rencontrer, voir (quelqu'un) ». Le français remplace l'anglais.
        fileprivate mutating func learn(_ sense: Sense, isFrench: Bool) {
            guard !sense.text.isEmpty, isFrench || !self.isFrench else { return }
            if isFrench && !self.isFrench { (senses, self.isFrench) = ([], true) }
            guard !senses.isEmpty else { return senses = [sense] }
            func covers(_ parts: [Part], _ part: Part) -> Bool { parts.contains { $0.bare == part.bare && ($0.full == part.full || part.full == part.bare) } }
            let parts = Self.parts(sense)
            let known = senses.filter { $0.reading == sense.reading }.flatMap(Self.parts)
            if parts.allSatisfy({ covers(known, $0) }) { return }
            func isPlain(_ sense: Sense) -> Bool { sense.text.rangeOfCharacter(from: CharacterSet(charactersIn: ";；①②③④⑤⑥⑦⑧⑨")) == nil }
            if let shorter = senses.firstIndex(where: { $0.reading == sense.reading && Self.parts($0).allSatisfy { covers(parts, $0) } }) {
                // « derrière », puis « fond, arrière, derrière » : le mot du livre le plus facile reste devant.
                let first = Self.parts(senses[shorter]), isSame = isPlain(sense) && isPlain(senses[shorter]) && first.allSatisfy { old in parts.contains { $0.full == old.full } }
                let rest = parts.filter { part in !first.contains { $0.full == part.full } }
                return senses[shorter] = isSame ? Sense(text: (first + rest).map(\.text).joined(separator: ", "), reading: sense.reading) : sense
            }
            // « visite guidée, guider », puis « guider, renseignements » : seul « renseignements » est nouveau.
            senses.append(isPlain(sense) ? Sense(text: parts.filter { !covers(known, $0) }.map(\.text).joined(separator: ", "), reading: sense.reading) : sense)
        }

        /// Un morceau de sens : « mettre (des lunettes) », et « mettre » sans sa précision.
        private struct Part { let text, full, bare: String }
        private static func parts(_ sense: Sense) -> [Part] {
            var pieces = [""], depth = 0
            for character in sense.text {
                if "(（".contains(character) { depth += 1 } else if ")）".contains(character) { depth -= 1 }
                if depth <= 0, ",;，；①②③④⑤⑥⑦⑧⑨".contains(character) { pieces.append("") } else { pieces[pieces.count - 1].append(character) }
            }
            return pieces.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { piece in
                let bare = piece.replacingOccurrences(of: "\\s*[(（][^)）]*[)）]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces).lowercased()
                return Part(text: piece, full: piece.lowercased(), bare: bare.isEmpty ? piece.lowercased() : bare)
            }
        }

        /// Le même mot dans les listes de plusieurs niveaux, la plus facile d'abord.
        public static func merged(_ words: [Word]) -> Word? {
            guard var word = words.first else { return nil }
            for other in words.dropFirst() {
                for sense in other.senses { word.learn(sense, isFrench: other.isFrench) }
                word.lessons += other.lessons
                word.kana.formUnion(other.kana)
            }
            return word
        }
    }
    /// Écritures en kana de chaque mot, sans celles que deux mots partagent : « かみ » est 紙 et 髪, une carte à ce nom ne dit pas lequel.
    public static func kanaSpellings(_ words: [Word]) -> [String: [String]] {
        var owners: [String: Set<String>] = [:]
        for word in words { for kana in word.kana.union([word.base]) { owners[kana, default: []].insert(word.base) } }
        return Dictionary(grouping: owners.filter { $0.value.count == 1 }.flatMap { kana, bases in bases.filter { $0 != kana }.map { (base: $0, kana: kana) } }, by: \.base)
            .mapValues { $0.map(\.kana).sorted() }
    }

    public struct Kanji: Identifiable, Hashable, Sendable {
        public var id: Character { character }
        public let character: Character
        public fileprivate(set) var words: [String], lessons: [String]
    }

    /// Les plus croisés d'abord.
    public private(set) var words: [Word] = []
    public private(set) var kanji: [Kanji] = []
    private var byLesson: [String: [String]] = [:]
    private var places: [String: Int] = [:]
    private var kanjiPlaces: [Character: Int] = [:]

    public init() {}

    public init(_ books: [(book: StudyBook, choices: StudyChoices)]) {
        var words: [Word] = [], places: [String: Int] = [:]
        func place(_ base: String, _ reading: @autoclosure () -> String, _ lesson: String) -> Int {
            let place = places[base] ?? words.count
            if place == words.count {
                places[base] = place
                words.append(Word(base: base, reading: reading(), lessons: []))
            }
            if words[place].lessons.last != lesson { words[place].lessons.append(lesson) }
            if byLesson[lesson]?.contains(base) != true { byLesson[lesson, default: []].append(base) }
            return place
        }
        let listed = Set(books.flatMap { $0.book.entries.map(\.base) })
        for (book, choices) in books {
            for entry in book.entries {
                let place = place(entry.base, entry.reading, Self.key(book: book.id, lesson: entry.lesson))
                if entry.isSure && words[place].senses.isEmpty { words[place].reading = entry.reading }
                if entry.base.contains(where: ReadingCheck.isKanji), !entry.word.contains(where: ReadingCheck.isKanji) { words[place].kana.insert(StudyEntry.base(entry.word)) }
                let french = book.french(entry)
                words[place].learn(StudyIndex.Word.Sense(text: french ?? entry.meaning, reading: entry.reading.isEmpty ? words[place].reading : entry.reading), isFrench: french != nil)
            }
            for sentence in book.sentences where book.isUsable(sentence, choices) && !choices.reserved.contains(sentence.id) {
                let text = Array(sentence.ja), lesson = Self.key(book: book.id, lesson: sentence.lesson)
                for word in sentence.words where Self.isWorthLearning(word, listed) {
                    let place = place(word.base, word.kana ?? Self.reading(of: word, in: text), lesson)
                    if let kana = word.kana { words[place].kana.insert(kana) }
                }
            }
        }
        self.words = words.enumerated().sorted { ($1.element.lessons.count, $0.offset) < ($0.element.lessons.count, $1.offset) }.map(\.element)
        var found: [Character: Kanji] = [:], order: [Character: Int] = [:]
        for word in self.words {
            for character in Set(word.base) where ReadingCheck.isKanji(character) && character != "々" {
                order[character] = order[character] ?? order.count
                var kanji = found[character] ?? Kanji(character: character, words: [], lessons: [])
                kanji.words.append(word.base)
                for lesson in word.lessons where !kanji.lessons.contains(lesson) { kanji.lessons.append(lesson) }
                found[character] = kanji
            }
        }
        kanji = found.values.sorted { ($1.lessons.count, order[$0.character] ?? 0) < ($0.lessons.count, order[$1.character] ?? 0) }
        self.places = Dictionary(uniqueKeysWithValues: self.words.enumerated().map { ($1.base, $0) })
        kanjiPlaces = Dictionary(uniqueKeysWithValues: kanji.enumerated().map { ($1.character, $0) })
    }

    public static func key(book: String, lesson: String) -> String { "\(book)/\(lesson)" }

    public func word(_ base: String) -> Word? { places[base].map { words[$0] } }
    public func kanji(_ character: Character) -> Kanji? { kanjiPlaces[character].map { kanji[$0] } }
    /// Dans l'ordre des phrases de la leçon.
    public func words(ofLesson key: String) -> [Word] { (byLesson[key] ?? []).compactMap(word) }

    /// Un mot de sens, écrit avec un kanji ou en katakana, ou en hiragana s'il est dans un livre de mots (おいしい). Ni nombre, ni nom propre, ni mot dont
    /// la lecture n'est pas sûre, ni verbe d'appui en hiragana (« 食べて **いる** »).
    private static func isWorthLearning(_ word: StudyWord, _ listed: Set<String>) -> Bool {
        guard word.isSure, ["名詞", "動詞", "形容詞", "形状詞", "副詞"].contains(where: word.kind.hasPrefix), !word.kind.contains("数詞"), !word.kind.contains("固有名詞") else { return false }
        return word.base.contains(where: ReadingCheck.isKanji) || word.base.count > 1 && word.base.allSatisfy { ("ァ"..."ヶ").contains($0) || $0 == "ー" }
            || word.base.count > 1 && listed.contains(word.base) && !word.kind.contains("非自立") && !StudySpelling.tools.contains(word.base)
    }

    /// « 払っ » lu « はらっ » donne « はらう » pour 払う : la fin en kana change, le début reste.
    static func reading(of word: StudyWord, in text: [Character]) -> String {
        let surface = Array(text[word.range]), base = Array(word.base)
        let stem = surface.reversed().drop { !ReadingCheck.isKanji($0) }.count
        let tail = surface.count - stem
        guard stem > 0, base.count >= stem, base.prefix(stem) == surface.prefix(stem), word.reading.count > tail else { return word.reading }
        return String(word.reading.dropLast(tail)) + String(base.dropFirst(stem))
    }
}

/// Vocabulaire anglais des constructions d'un manuel, montré en français. Un mot inconnu reste tel quel.
public enum FormTerms {
    private static let terms: [(String, String)] = [
        ("dictionary form|dicationary|dictionary|dict\\. form|standard form", "forme du dictionnaire"), ("casual form|casual|plain form|plain", "forme neutre"), ("polite form|polite", "forme polie"),
        ("non-past", "non passé"), ("past", "passé"), ("(?:~~)?ま[すず](?:~~)? \\((?:stem form|sterm form|stem)\\)", "(radical ます)"), ("ます stem|stem form|stem", "radical ます"), ("ない root|ない radical ます", "radical ない"),
        ("(て|た|ない|ば|ても|う|よう) (?:conditional form|conditional|form)", "forme en $1"), ("volitional form|volitional", "forme en う／よう"), ("potential form|potential", "forme potentielle"),
        ("time unit", "durée"), ("adjective|adj\\.?", "adjectif"), ("adverb", "adverbe"), ("particle", "particule"), ("phrase|clause", "proposition"), ("sentence", "phrase"),
        ("verb", "verbe"), ("noun", "nom"), ("number", "nombre"), ("exception", "exception"), ("same", "même"), ("spoken", "à l'oral"), ("or", "ou"), ("and", "et"),
    ]
    private static let rules = terms.compactMap { term in
        (try? NSRegularExpression(pattern: "(?<![A-Za-z])(?:\(term.0))(?![A-Za-z])", options: .caseInsensitive)).map { ($0, term.1) }
    }
    public static func french(_ text: String) -> String {
        rules.reduce(text) { $1.0.stringByReplacingMatches(in: $0, range: NSRange($0.startIndex..., in: $0), withTemplate: $1.1) }
    }
}
