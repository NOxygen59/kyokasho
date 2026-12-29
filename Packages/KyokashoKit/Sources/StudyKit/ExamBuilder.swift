// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Ce que les dictionnaires de l'iPad savent des kanjis. Sans eux, 漢字読み et 表記 manquent : l'écran le dit.
public struct ExamLookups: Sendable {
    /// Lectures connues d'un mot sous sa forme de dictionnaire, en hiragana. Vide : mot inconnu.
    public let readings: @Sendable (String) -> Set<String>
    /// Lectures on d'un kanji, en hiragana.
    public let sounds: @Sendable (Character) -> [String]
    /// Kanjis qui se confondent avec celui-ci, le plus proche d'abord.
    public let lookalikes: @Sendable (Character) -> [Character]
    public init(readings: @escaping @Sendable (String) -> Set<String>, sounds: @escaping @Sendable (Character) -> [String],
                lookalikes: @escaping @Sendable (Character) -> [Character]) {
        (self.readings, self.sounds, self.lookalikes) = (readings, sounds, lookalikes)
    }
}

/// Compose les questions. Aucune phrase n'est écrite : une vraie phrase, dont une partie est soulignée, retirée ou mélangée. Les
/// mauvaises réponses sont des mots, des lectures ou des tournures, jamais des phrases. Une question dont une autre réponse
/// connue irait aussi n'est pas posée.
public struct ExamBuilder {
    /// La tournure d'une leçon, et toutes les façons dont ses phrases l'écrivent.
    private struct Form { let lesson: String, meaning: Set<String>, spots: [Spot], isCard: Bool }
    /// Une façon de l'écrire, avec ce qui la précède et ce qui la suit dans sa phrase.
    private struct Spot: Hashable { let text: String, before: Character, after: Character }

    private let lookups: ExamLookups?
    private let alsoRight: [String: Set<String>]
    private let forms: [Form]
    private let words: [String: [(sentence: ExamSentence, word: StudyWord)]]
    private let uses: [String: Int]
    /// Mots lus dans le cours entre les mêmes caractères : « 水を飲みます » et « 水を買います » sont justes tous les deux.
    private let contexts: [String: Set<String>]

    /// `known` : toutes les phrases du cours du même niveau. Elles ne sont jamais posées : elles fournissent les mauvaises réponses.
    public init(known: [ExamSentence], lookups: ExamLookups?, alsoRight: [String: Set<String>] = [:]) {
        self.lookups = lookups
        self.alsoRight = alsoRight
        var words: [String: [(ExamSentence, StudyWord)]] = [:], uses: [String: Int] = [:], contexts: [String: Set<String>] = [:]
        for sentence in known {
            let text = Array(sentence.ja)
            for word in sentence.words {
                contexts[Self.context(word, in: text), default: []].insert(word.base)
                uses[word.base, default: 0] += 1
                words[Self.slot(word), default: []].append((sentence, word))
            }
        }
        self.words = words
        self.uses = uses
        self.contexts = contexts
        forms = Dictionary(grouping: known.filter { $0.mark != nil }, by: { "\($0.book ?? "")/\($0.lesson)" }).values.flatMap { sentences -> [Form] in
            guard let first = sentences.first else { return [] }
            let spots = Set(sentences.compactMap { sentence in sentence.mark.map { Self.spot(sentence.ja, $0) } })
            return [Form(lesson: first.title, meaning: first.keywords, spots: spots.sorted { ($0.text, $0.before, $0.after) < ($1.text, $1.before, $1.after) }, isCard: first.book == nil)]
        }.sorted { ($0.lesson, $0.spots.first?.text ?? "") < ($1.lesson, $1.spots.first?.text ?? "") }
    }

    /// Autant de questions que demandé, ou moins si la base n'en a pas assez. Chaque phrase sert une fois ; les jamais posées
    /// d'abord, puis les plus anciennes. `isFilled` : une partie sans phrase laisse ses questions aux autres.
    public func questions(_ wanted: [ExamPart: Int], isFilled: Bool = false, from pool: [ExamSentence], asked: [String: Date] = [:], using random: inout some RandomNumberGenerator) -> [ExamQuestion] {
        var left = pool.shuffled(using: &random).sorted { asked[$0.key] ?? .distantPast < asked[$1.key] ?? .distantPast }
        var out: [ExamPart: [ExamQuestion]] = [:], able = ExamPart.allCases.filter { wanted[$0, default: 0] > 0 }, open = able
        var missing = wanted.values.reduce(0, +)
        // Une question par partie, à tour de rôle : une base trop petite donne un examen plus court, pas une partie vide.
        while !open.isEmpty, missing > 0 {
            for part in open where missing > 0 {
                var made: ExamQuestion?
                for index in left.indices {
                    if let question = question(part, left[index], using: &random) {
                        made = question
                        left.remove(at: index)
                        break
                    }
                }
                if let made {
                    out[part, default: []].append(made)
                    missing -= 1
                } else { able.removeAll { $0 == part } }
            }
            open = able.filter { out[$0, default: []].count < wanted[$0, default: 0] }
            if open.isEmpty, isFilled { open = able }
        }
        return ExamPart.allCases.flatMap { out[$0] ?? [] }
    }

    /// Combien de phrases ont de quoi servir à chaque partie, sans ouvrir le dictionnaire : dit à l'avance ce qui manquera.
    public func capacity(of pool: [ExamSentence]) -> [ExamPart: Int] {
        var random = SeededRandom(1)
        let words = lookups == nil ? 0 : pool.filter { !kanji($0).isEmpty }.count
        return [.reading: words, .writing: words, .word: pool.filter { !$0.translation.isEmpty && !targets($0).isEmpty }.count,
                .form: pool.filter { !$0.translation.isEmpty && $0.mark != nil }.count,
                .order: pool.filter { order($0, using: &random) != nil }.count]
    }

    /// Combien d'examens de suite avant de revoir une phrase : la partie la plus pauvre décide. Lire et écrire les kanjis
    /// puisent dans les mêmes phrases.
    public static func fresh(_ planned: [ExamPart: Int], capacity: [ExamPart: Int], sentences: Int) -> Int {
        let total = planned.values.reduce(0, +)
        guard total > 0 else { return 0 }
        let kanji = (planned[.reading] ?? 0) + (planned[.writing] ?? 0)
        return planned.filter { $0.value > 0 }.map { (capacity[$0.key] ?? 0) / ($0.key == .reading || $0.key == .writing ? kanji : $0.value) }.reduce(sentences / total, min)
    }

    public func question(_ part: ExamPart, _ sentence: ExamSentence, using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        switch part {
        case .reading: return reading(sentence, using: &random)
        case .writing: return writing(sentence, using: &random)
        case .word: return word(sentence, using: &random)
        case .form: return form(sentence, using: &random)
        case .order: return order(sentence, using: &random)
        }
    }

    // MARK: - 漢字読み, 表記

    /// Un mot écrit en kanjis, puis éventuellement en kana : « 払 » + « って ».
    private struct Kanji { let word: StudyWord, kanji: String, kana: String, sound: String, ending: String }

    private func kanji(_ sentence: ExamSentence) -> [Kanji] {
        let text = Array(sentence.ja)
        return sentence.words.filter { $0.isSure && Self.stands($0, in: text) }.compactMap { word in
            let surface = text[word.range], kanji = surface.prefix(while: ReadingCheck.isKanji), kana = String(surface.dropFirst(kanji.count))
            guard !kanji.isEmpty, kanji.count <= 4, !kana.contains(where: ReadingCheck.isKanji), word.reading.hasSuffix(ReadingCheck.hiragana(kana)), word.reading.count > kana.count else { return nil }
            return Kanji(word: word, kanji: String(kanji), kana: kana, sound: String(word.reading.dropLast(kana.count)), ending: kana + String(text[word.end..<max(word.end, word.tail)]))
        }
    }

    /// Un mot entier : 刑務 dans 刑務所 n'en est que la moitié.
    private static func stands(_ word: StudyWord, in text: [Character]) -> Bool {
        let end = max(word.end, word.tail)
        return (word.start == 0 || !ReadingCheck.isKanji(text[word.start - 1])) && (end >= text.count || !ReadingCheck.isKanji(text[end - 1]) || !ReadingCheck.isKanji(text[end]))
    }

    /// Lectures possibles des seuls kanjis du mot, d'après le dictionnaire ; `nil` : mot inconnu, donc pas de question dessus.
    private func sounds(_ item: Kanji) -> Set<String>? {
        guard let lookups else { return nil }
        let base = Array(item.word.base), okurigana = String(base.drop(while: ReadingCheck.isKanji))
        let known = lookups.readings(item.word.base).filter { $0.hasSuffix(okurigana) }.map { String($0.dropLast(okurigana.count)) }
        // Pas la lecture du dictionnaire : le mot est mal découpé, ou lu autrement ici.
        return Set(known).contains(item.sound) ? Set(known) : nil
    }

    private func reading(_ sentence: ExamSentence, using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        for item in rarest(kanji(sentence), using: &random) {
            guard let known = sounds(item) else { continue }
            var wrong: [String] = []
            func offer(_ sounds: [String]) { for sound in sounds where wrong.count < 3 && !known.contains(sound) && !wrong.contains(sound) && !sound.isEmpty { wrong.append(sound) } }
            if let mixed = mixedSounds(item) {
                let twins = Self.nearSounds(item.sound).shuffled(using: &random)
                offer(Array(twins.prefix(1)))
                offer(Array(mixed.shuffled(using: &random).prefix(2)))
                offer(twins)
            } else {
                // 話, 払う, 大人 : une lecture japonaise ne se déforme pas de façon crédible. Celles d'autres mots qui finissent pareil.
                let others = (words[Self.slot(item.word)] ?? []).shuffled(using: &random).lazy.flatMap { other, _ in kanji(other) }
                    .filter { $0.kanji.count == item.kanji.count && $0.kana == item.kana && $0.word.kind == item.word.kind && $0.word.base != item.word.base && abs($0.sound.count - item.sound.count) <= 1 }
                offer(Array(others.prefix(12).map(\.sound)))
            }
            guard wrong.count == 3 else { continue }
            let choices = wrong.map { $0 + item.ending }
            return question(.reading, sentence, item.word.start..<max(item.word.end, item.word.tail), right: item.sound + item.ending, wrong: choices, using: &random)
        }
        return nil
    }

    /// Les autres lectures on de chaque kanji, mises bout à bout : une au moins reste juste. `nil` : le mot ne se lit pas ainsi.
    private func mixedSounds(_ item: Kanji) -> [String]? {
        guard let lookups, item.kanji.count > 1 else { return nil }
        let each = item.kanji.map { Array(lookups.sounds($0).prefix(4)) }
        guard let first = each.first, let last = each.last else { return nil }
        // « けつ » + « か » se dit « けっか », « さん » + « かい » se dit « さんがい ».
        let starts = first.filter { item.sound.hasPrefix($0) || item.sound.hasPrefix($0.dropLast() + "っ") }
        let ends = last.filter { sound in item.sound.hasSuffix(sound) || sound.first.flatMap { Self.voicing[$0] }.map { item.sound.hasSuffix(String($0) + sound.dropFirst()) } ?? false }
        guard !starts.isEmpty, !ends.isEmpty else { return nil }
        let all = each.reduce([""]) { starts, sounds in starts.flatMap { start in sounds.map { start + $0 } } }
        return all.filter { sound in starts.contains(where: sound.hasPrefix) || ends.contains(where: sound.hasSuffix) }
    }

    /// Les confusions que fait vraiment une oreille française : voyelle longue, son voisé, petit っ.
    static func nearSounds(_ sound: String) -> [String] {
        let kana = Array(sound)
        var out: [String] = []
        func add(_ change: (inout [Character]) -> Void) {
            var copy = kana
            change(&copy)
            out.append(String(copy))
        }
        for index in kana.indices {
            let next = index + 1 < kana.count ? kana[index + 1] : nil
            if longing.contains(kana[index]) {
                if next == "う" { add { $0.remove(at: index + 1) } } else if next != "っ" { add { $0.insert("う", at: index + 1) } }
            }
            if index > 0, let voiced = voicing[kana[index]] { add { $0[index] = voiced } }
            if kana[index] == "っ" { add { $0.remove(at: index) } } else if let next, stops.contains(next), !"いうん".contains(kana[index]), !small.contains(next) { add { $0.insert("っ", at: index + 1) } }
        }
        return out.filter { $0 != sound }
    }
    private static let longing = Set("おこそとのほもよろごぞどぼぽょゅゆ"), stops = Set("かきくけこさしすせそたちつてとぱぴぷぺぽ"), small = Set("ゃゅょっん")
    private static let voicing: [Character: Character] = {
        let pairs = zip("かきくけこさしすせそたちつてとはひふへほ", "がぎぐげござじずぜぞだぢづでどばびぶべぼ")
        // ぢ et づ ne s'écrivent presque jamais : la réponse se verrait.
        return pairs.filter { !"ぢづ".contains($0.1) }.reduce(into: [:]) { $0[$1.0] = $1.1; $0[$1.1] = $1.0 }
    }()

    private func writing(_ sentence: ExamSentence, using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        guard let lookups else { return nil }
        for item in rarest(kanji(sentence), using: &random) where sounds(item) != nil {
            let base = String(Array(item.word.base).drop(while: ReadingCheck.isKanji)), letters = Array(item.kanji), known = lookups.readings(item.word.base)
            var wrong: [String] = []
            // Un kanji changé à la fois, au plus proche ; jamais une autre façon d'écrire le même mot.
            for rank in 0..<8 where wrong.count < 3 {
                for index in letters.indices.shuffled(using: &random) where wrong.count < 3 {
                    let near = lookups.lookalikes(letters[index])
                    guard rank < near.count else { continue }
                    var copy = letters
                    copy[index] = near[rank]
                    let text = String(copy)
                    if !wrong.contains(text), lookups.readings(text + base).isDisjoint(with: known) { wrong.append(text) }
                }
            }
            guard wrong.count == 3 else { continue }
            var made = question(.writing, sentence, item.word.start..<max(item.word.end, item.word.tail), right: item.kanji + item.ending, wrong: wrong.map { $0 + item.ending }, using: &random)
            made?.kana = item.sound + item.ending
            return made
        }
        return nil
    }

    // MARK: - 文脈規定

    /// Même place dans une phrase : même catégorie, même conjugaison, même longueur à peu près.
    private static func slot(_ word: StudyWord) -> String { "\(word.kind)|\(word.form)" }

    /// Les deux caractères d'avant et celui d'après.
    private static func context(_ word: StudyWord, in text: [Character]) -> String {
        "\(String(text[max(0, word.start - 2)..<word.start]))|\(word.end < text.count ? String(text[word.end]) : "")"
    }

    /// Posée avec la traduction de la phrase : elle seule dit lequel des mots possibles est le bon.
    private func word(_ sentence: ExamSentence, using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        guard !sentence.translation.isEmpty else { return nil }
        let text = Array(sentence.ja), banned = alsoRight["word:\(sentence.key)"] ?? []
        // Un verbe ou un nom d'action n'accepte que peu de sujets et de compléments ; un nom simple se remplace trop facilement.
        let ranked = targets(sentence).shuffled(using: &random).sorted { (Self.isPlainNoun($0) ? 1 : 0, uses[$0.base, default: 0]) < (Self.isPlainNoun($1) ? 1 : 0, uses[$1.base, default: 0]) }
        for target in ranked {
            let tail = target.tail > target.end ? String(text[target.end..<target.tail]) : ""
            var bases = Set(sentence.words.map(\.base)).union(contexts[Self.context(target, in: text)] ?? []), wrong: [String] = []
            for (other, word) in (words[Self.slot(target)] ?? []).shuffled(using: &random) where wrong.count < 3 {
                let source = Array(other.ja), surface = String(source[word.range])
                let ending = word.tail > word.end ? source[word.end] : nil
                // « 食べ » et « 書き » n'acceptent pas la même suite : la suite de l'autre phrase doit commencer pareil.
                guard ending == tail.first, word.range.count >= 2, abs(word.range.count - target.range.count) <= 2, surface.contains(where: { ReadingCheck.isKanji($0) || ("ァ"..."ヶ").contains($0) }),
                      !banned.contains(surface + tail), bases.insert(word.base).inserted, !Self.share(target.base, word.base) else { continue }
                wrong.append(surface + tail)
            }
            guard wrong.count == 3 else { continue }
            return question(.word, sentence, target.start..<max(target.end, target.tail), right: String(text[target.range]) + tail, wrong: wrong, using: &random)
        }
        return nil
    }

    /// Mots qui portent du sens, entiers, hors de la tournure de la leçon.
    private func targets(_ sentence: ExamSentence) -> [StudyWord] {
        let text = Array(sentence.ja)
        return sentence.words.filter { word in
            word.range.count >= 2 && Self.stands(word, in: text) && text[word.range].contains { ReadingCheck.isKanji($0) || ("ァ"..."ヶ").contains($0) } && !(sentence.mark?.overlaps(word.range) ?? false)
        }
    }
    private static func isPlainNoun(_ word: StudyWord) -> Bool { word.kind.hasPrefix("名詞") && !word.kind.contains("サ変") }

    /// Deux mots qui ont un kanji en commun se remplacent trop souvent.
    private static func share(_ a: String, _ b: String) -> Bool { !Set(a.filter(ReadingCheck.isKanji)).isDisjoint(with: b) }

    // MARK: - 文法形式

    /// Posée avec la traduction, comme un mot : entre deux tournures qui s'accrochent là, elle seule dit laquelle est la bonne.
    private func form(_ sentence: ExamSentence, using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        guard !sentence.translation.isEmpty, let mark = sentence.mark, mark.count < sentence.ja.count else { return nil }
        let here = Self.spot(sentence.ja, mark), right = here.text, meaning = sentence.keywords
        let banned = alsoRight["form:\(sentence.key)"] ?? []
        // Ni la même tournure, ni un sens voisin, ni une déjà jugée juste ici, sous aucune de ses écritures : elles iraient aussi.
        // Une fiche est en français, un manuel en anglais : leurs sens ne se comparent pas, donc ils ne se mélangent pas.
        let others = forms.filter { $0.isCard == (sentence.book == nil) && $0.lesson != sentence.title && meaning.isDisjoint(with: $0.meaning) && !$0.spots.contains { banned.contains($0.text) } }.shuffled(using: &random)
        // D'abord celles que leurs phrases placent entre les mêmes lettres, puis après la même : les autres se voient tout de suite.
        let ranks: [(Spot) -> Bool] = [{ $0.before == here.before && $0.after == here.after }, { $0.before == here.before }, { _ in true }]
        var wrong: [String] = [], used: Set<String> = []
        for isFit in ranks {
            for form in others where wrong.count < 3 && !used.contains(form.lesson) {
                // Ni une écriture plus courte ou plus longue de la bonne réponse, ou d'une autre.
                let fits = form.spots.filter { spot in isFit(spot) && !(wrong + [right]).contains { $0.contains(spot.text) || spot.text.contains($0) } }
                guard let spot = fits.randomElement(using: &random) else { continue }
                wrong.append(spot.text)
                used.insert(form.lesson)
            }
        }
        guard wrong.count == 3 else { return nil }
        return question(.form, sentence, mark, right: right, wrong: wrong, using: &random)
    }

    private static func spot(_ sentence: String, _ mark: Range<Int>) -> Spot {
        let text = Array(sentence)
        return Spot(text: String(text[mark]), before: before(text, mark.lowerBound), after: after(text, mark.upperBound))
    }

    /// Ce qui précède la tournure : « N » après un nom, « る » après un verbe ou « り » après son radical, quelle que soit sa dernière
    /// lettre ; sinon cette lettre.
    private static func before(_ text: [Character], _ index: Int) -> Character {
        guard index > 0 else { return "^" }
        let last = text[index - 1]
        if "うくぐすつぬぶむる".contains(last) { return "る" }
        if "きぎしちびみりえけげせべめれ".contains(last) { return "り" }
        return isHiragana(last) ? last : "N"
    }

    /// Ce qui la suit : la fin de la phrase, un nom, ou la lettre.
    private static func after(_ text: [Character], _ index: Int) -> Character {
        guard index < text.count, !"。！？!?」".contains(text[index]) else { return "。" }
        return isHiragana(text[index]) || text[index] == "、" ? text[index] : "N"
    }
    private static func isHiragana(_ letter: Character) -> Bool { letter.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) } }

    /// Mots porteurs d'un sens écrit en anglais ou en français : deux tournures qui en partagent un sont trop proches.
    static func keywords(_ meaning: String) -> Set<String> {
        let plain = meaning.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        return Set(plain.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 && !common.contains($0) }.map { group[$0] ?? $0 })
    }
    /// « since » et « because » se remplacent : un seul mot pour chaque famille de sens.
    private static let group: [String: String] = Dictionary([
        "because since due reason cause owing thanks parce puisque raison grace", "but although though however despite spite even nevertheless yet mais malgre pourtant quoique cependant",
        "must should need ought supposed faut doit devoir falloir", "seem seems look looks appear appears apparently heard semble parait",
        "might may maybe perhaps possible possibility possibly probably chance peut probablement", "only just merely nothing seulement juste seul", "when while during whenever quand lorsque pendant",
        "unless provided supposing case condition cas", "cannot unable impossible incapable", "soon immediately moment instant aussitot", "extremely completely totally tres extremement",
        "regardless matter whether irrespective",
    ].flatMap { family in let words = family.components(separatedBy: " "); return words.map { ($0, words[0]) } }, uniquingKeysWith: { first, _ in first })
    private static let common: Set<String> = ["the", "and", "for", "with", "that", "this", "one", "from", "into", "are", "was", "has", "have", "can", "will", "would", "etc", "something", "someone",
                                              "used", "very", "les", "des", "une", "que", "qui", "pas", "pour", "dans", "par", "est", "sur", "quelque", "chose", "faire", "etre", "avec", "plus"]

    // MARK: - 文の組み立て

    /// La tournure avec le verbe où elle s'accroche : « ならなそうだった » ou « 食べながら » est un seul morceau, jamais « なら | なそうだった ».
    /// Après un nom ou un verbe complet (« 買い物の | たびに »), elle reste seule.
    static func whole(_ sentence: ExamSentence) -> Range<Int>? {
        guard let mark = sentence.mark else { return nil }
        let text = Array(sentence.ja)
        let isAttached = "てたばずっ".contains(text[mark.lowerBound]) || sentence.words.contains { word in
            word.start < mark.lowerBound && (word.tail > mark.lowerBound || word.end == mark.lowerBound && ["未然形", "連用形", "仮定形", "命令形", "語幹", "意志推量形"].contains { word.form.hasPrefix($0) })
        } || !sentence.words.contains { $0.start < mark.lowerBound && $0.tail == mark.lowerBound } && endsLikeAStem(text[..<mark.lowerBound], before: text[mark.lowerBound])
        let start = isAttached ? sentence.cuts.last { $0 <= mark.lowerBound } ?? 0 : mark.lowerBound
        return start..<(sentence.words.first { $0.start < mark.upperBound && $0.tail > mark.upperBound }?.tail ?? mark.upperBound)
    }

    /// できる, する, みる ou いる ne sont pas dans les mots d'une phrase : « 聞いてみ | ないことには » se voit à la dernière lettre.
    private static func endsLikeAStem(_ text: ArraySlice<Character>, before next: Character) -> Bool {
        guard let last = text.last else { return false }
        return "きしちにひみりぎじびぴけせてねめれげぜでべえ".contains(last) || last == "い" && "てで".contains(text.dropLast().last ?? " ") || ReadingCheck.isKanji(last) && "なよやずま".contains(next)
    }

    private func order(_ sentence: ExamSentence, using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        guard let mark = Self.whole(sentence), alsoRight["order:\(sentence.key)"] == nil,
              // Un adverbe (« あえて ») se met presque partout.
              !sentence.words.contains(where: { $0.kind.hasPrefix("副詞") && $0.range.overlaps(mark) }) else { return nil }
        let text = Array(sentence.ja)
        /// Un complément ne reste à sa place que juste devant son verbe ; « 彼女は » et un adverbe n'en ont pas.
        func isLoose(_ index: Int, _ pieces: [Range<Int>]) -> Bool {
            let piece = pieces[index]
            guard piece != mark, let last = text[piece].last else { return false }
            if sentence.words.contains(where: { $0.kind.hasPrefix("副詞") && $0.range.overlaps(piece) }) || "はも".contains(last) { return true }
            guard "がをにでとへ".contains(last) else { return false }
            guard index + 1 < pieces.count else { return true }
            return !sentence.words.contains { ($0.kind.hasPrefix("動詞") || $0.kind.hasPrefix("形")) && $0.start == pieces[index + 1].lowerBound }
        }
        // La tournure est un morceau entier, comme dans l'examen.
        let cuts = Set(sentence.cuts.filter { $0 <= mark.lowerBound || $0 >= mark.upperBound } + [mark.lowerBound, mark.upperBound, text.count]).sorted()
        var best: [[Range<Int>]] = []
        for start in cuts.indices where start + 4 < cuts.count {
            let pieces = (start..<(start + 4)).map { cuts[$0]..<cuts[$0 + 1] }
            guard pieces.contains(mark), pieces.allSatisfy({ (1...12).contains($0.count) && ($0.count > 1 || ReadingCheck.isKanji(text[$0.lowerBound])) }),
                  !pieces.contains(where: { text[$0].contains { "、。！？!?「」『』・…".contains($0) } }), Set(pieces.map { String(text[$0]) }).count == 4,
                  !pieces.indices.contains(where: { isLoose($0, pieces) }) else { continue }
            best.append(pieces)
        }
        guard let pieces = best.randomElement(using: &random) else { return nil }
        let shuffled = Array(0..<4).shuffled(using: &random)
        let order = (0..<4).map { place in shuffled.firstIndex(of: place)! }
        return ExamQuestion(part: .order, sentence: slim(sentence), zone: pieces[0].lowerBound..<pieces[3].upperBound, choices: shuffled.map { String(text[pieces[$0]]) },
                            answer: order[ExamQuestion.star], order: order)
    }

    // MARK: - Commun

    /// Les mots les moins vus d'abord : 人 ou 今日 n'apprennent rien.
    private func rarest(_ items: [Kanji], using random: inout some RandomNumberGenerator) -> [Kanji] {
        items.shuffled(using: &random).sorted { uses[$0.word.base, default: 0] < uses[$1.word.base, default: 0] }
    }

    private func question(_ part: ExamPart, _ sentence: ExamSentence, _ zone: Range<Int>, right: String, wrong: [String], using random: inout some RandomNumberGenerator) -> ExamQuestion? {
        // « Ma réponse marchait aussi » : cette réponse n'est plus proposée ici.
        guard alsoRight["\(part.rawValue):\(sentence.key)"]?.isDisjoint(with: wrong) ?? true, Set(wrong + [right]).count == 4 else { return nil }
        let choices = (wrong + [right]).shuffled(using: &random)
        return ExamQuestion(part: part, sentence: slim(sentence), zone: zone, choices: choices, answer: choices.firstIndex(of: right)!, order: [])
    }

    /// Une question rangée dans un examen n'a plus besoin du découpage.
    private func slim(_ sentence: ExamSentence) -> ExamSentence {
        var sentence = sentence
        (sentence.words, sentence.cuts) = ([], [])
        return sentence
    }
}

/// Hasard qui se rejoue (SplitMix64) : tests, et comptes qui ne doivent pas changer d'un affichage à l'autre.
public struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    public init(_ seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
