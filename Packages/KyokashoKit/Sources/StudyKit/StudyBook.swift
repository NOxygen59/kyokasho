// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Une phrase d'exemple d'un manuel, telle qu'imprimée. Jamais écrite ni complétée par l'app.
public struct StudySentence: Codable, Identifiable, Hashable, Sendable {
    public enum State: String, Codable, Sendable {
        /// La ligne de lecture du livre confirme la phrase.
        case sure
        /// La ligne de lecture s'accorde, mais une lecture est inhabituelle : bonne pour le cours, jamais pour l'examen.
        case plausible
        /// Les deux lignes se contredisent : à regarder dans « Ma base ».
        case doubtful
        /// Il manque la lecture ou la traduction.
        case incomplete
    }

    /// `<leçon>#<numéro dans la leçon>` : stable quand la page est relue ou corrigée.
    public internal(set) var id: String
    public internal(set) var lesson: String
    /// Page du document, à partir de 0 ; négative : elle en a été retirée.
    public var page: Int
    public var ja: String
    /// Ligne de lecture du livre, en kana ou en lettres latines.
    public var reading: String
    /// Dans la langue du manuel.
    public let translation: String
    public var state: State
    public var rubies: [ReadingCheck.Ruby] = []
    /// La tournure de la leçon dans la phrase ; `nil` : pas retrouvée de façon sûre.
    public var mark: Range<Int>?
    /// Mots de la phrase, si l'analyseur japonais était là pendant la lecture.
    public var words: [StudyWord] = []
    /// Où la phrase peut se couper : début de chaque groupe de mots.
    public var cuts: [Int] = []

    /// Faux : une place tombe hors de la phrase. Un kit écrit ailleurs n'est pas cru sur parole.
    var isWellFormed: Bool {
        let count = ja.count
        return rubies.allSatisfy { $0.start >= 0 && $0.start < $0.end && $0.end <= count } && mark.map { $0.lowerBound >= 0 && !$0.isEmpty && $0.upperBound <= count } ?? true
            && words.allSatisfy { $0.start >= 0 && $0.start < $0.end && $0.end <= $0.tail && $0.tail <= count } && cuts.allSatisfy { (0..<count).contains($0) }
    }
}

/// Un mot d'une phrase : sa place, sa forme de dictionnaire et sa lecture, confirmée par la ligne de lecture du livre.
public struct StudyWord: Codable, Hashable, Sendable {
    public let start, end: Int
    /// Fin de la conjugaison : « 払っ » puis « て ». Égal à `end` pour un nom.
    public let tail: Int
    /// Forme de dictionnaire.
    public internal(set) var base: String
    /// Rangement de l'analyseur, s'il diffère de `base` : le même pour « わかる » et « 分かる ». Voir `StudySpelling`.
    public internal(set) var lemma: String?
    /// Le mot est écrit en kana ici, et `base` en kanjis : sa forme de dictionnaire en kana.
    public internal(set) var kana: String?
    /// Lecture de la forme écrite ici.
    public let reading: String
    /// Le livre et l'analyseur sont d'accord sur cette lecture, ou le livre l'imprime plusieurs fois. Sinon, pas de question dessus.
    public let isSure: Bool
    /// Catégorie et forme conjuguée : deux mots de même `kind` et même `form` se remplacent sans casser la phrase.
    public let kind, form: String
    public var range: Range<Int> { start..<end }
    /// Le même mot, sans question sur sa lecture.
    var unsure: StudyWord { StudyWord(start: start, end: end, tail: tail, base: base, lemma: lemma, kana: kana, reading: reading, isSure: false, kind: kind, form: form) }
}

/// Un mot d'un livre de mots, tel qu'imprimé, avec son numéro.
public struct StudyEntry: Codable, Identifiable, Hashable, Sendable {
    /// Numéro imprimé ; « 51-1 » pour un mot voisin donné sous le mot 51.
    public let id: String
    public var page: Int
    /// Partie du livre, dans `StudyBook.lessons`.
    public internal(set) var lesson: String
    /// « 勉強〈する〉 », « [お]見合い ».
    public let word: String
    /// Forme à chercher : « 勉強 », « 見合い ».
    public internal(set) var base: String
    /// En hiragana.
    public let reading: String
    /// 名, 動, イ形… ; vide si le livre n'en dit rien.
    public let kind: String
    /// Dans la langue du manuel.
    public let meaning: String
    /// La lecture imprimée et celle de l'analyseur sont d'accord, et le mot vient d'un tableau. Sinon : à regarder.
    public let isSure: Bool
    /// Identifiant de sa phrase, s'il en a une.
    public var sentence: String { "mot#\(id)" }

    init(_ draft: VocabularyPages.Draft, lesson: String, _ tokens: ((String) -> [MeCab.Token])?) {
        (id, page, self.lesson, kind, meaning) = (draft.rank == 0 ? "\(draft.number)" : "\(draft.number)-\(draft.rank)", draft.page, lesson, draft.kind, draft.meaning)
        let (word, glued) = PrintedReading.unglued(draft.word, tokens)
        self.word = word
        let bare = Self.base(word), last = tokens?(bare).last
        // « 純粋な » se cherche à « 純粋 », comme dans les phrases et les dictionnaires ; « みんな » et « 大きな » restent entiers.
        let isNa = bare.count > 1 && last?.surface == "な" && last?.pos.first == "助動詞"
        let base = isNa ? String(bare.dropLast()) : bare, printed = PrintedReading.build(base, furigana: glued + draft.furigana, tokens: tokens.map { $0(base) } ?? [])
        self.base = base
        let given = ReadingCheck.hiragana(draft.reading)
        reading = given.isEmpty ? ReadingCheck.hiragana(printed?.reading ?? "") : isNa && given.count > 1 && given.hasSuffix("な") ? String(given.dropLast()) : given
        isSure = !draft.isLoose && !draft.meaning.isEmpty && (!draft.reading.isEmpty || printed.map { $0.missing.isEmpty && $0.different == 0 } ?? false)
    }

    /// Sans les signes du livre : 〈する〉, 〈な〉, [お], 〔と〕, ～.
    static func base(_ word: String) -> String {
        let bare = word.replacingOccurrences(of: "[〈<＜（(\\[［【〔][^〉>＞）)\\]］】〕]*[〉>＞）)\\]］】〕]|[～〜~\\s]", with: "", options: .regularExpression)
        return bare.isEmpty ? word : bare
    }
}

/// Une leçon d'un manuel : une tournure, son sens, sa construction et ses phrases.
public struct StudyLesson: Codable, Identifiable, Hashable, Sendable {
    /// Le titre, suivi de « -2 » s'il revient dans le livre. Ne dépend pas de la page.
    public internal(set) var id: String
    public let number: Int
    public let title: String
    /// Lecture du titre, en kana ; vide s'il n'a pas de kanji.
    public let reading: String
    public var page: Int
    public let meaning: String
    /// Une ligne par construction, ses morceaux dans l'ordre : « Verb (casual) », « 以上（は） ».
    public let forms: [[String]]
    /// Remarques du manuel.
    public let notes: [String]
    /// La fiche de l'app qui a le même sens, choisie à la relecture : « そうだ » est « on dirait » ou « on dit que ». Vide : aucune. `nil` : pas relu.
    public internal(set) var card: String?
    /// Vrai : découverte à côté d'une leçon partie, et rien ne dit laquelle venait d'abord. L'ordre du livre n'est plus certain.
    public internal(set) var isLoose: Bool?
}

/// Un manuel lu : ce que l'app en a compris. Les choix faits à la main sont à part, dans `StudyChoices`.
public struct StudyBook: Codable, Identifiable, Sendable {
    /// Change quand la lecture des pages change : les livres sont alors relus.
    public static let readerVersion = 1

    public internal(set) var id: String
    public var title: String
    /// N5 à N1, ou vide.
    public let level: String
    /// Mise en page reconnue ; `nil` : inconnue, aucune leçon n'est devinée.
    public var layout: String?
    public internal(set) var version: Int
    /// Faux : lu sans l'analyseur japonais, donc sans mots ; à relire quand il sera là.
    public internal(set) var hasWords: Bool
    /// Empreinte du texte de chaque page lue, pour ne relire que si une page change.
    public var pages: [Int: String]
    /// Pages du document à la dernière lecture, lues ou non ; `nil` : pas noté.
    public var count: Int?
    /// État des pages du document que suivent les numéros de page (`AppDatabase.PageMoves`) ; `nil` : pas noté, ou celui d'un autre appareil.
    public var pageState: String?
    /// Identifiant de chaque page retirée, sous son numéro négatif : remise, elle ne se confond pas avec une autre au même texte.
    public internal(set) var removedIds: [Int: String]?
    /// Vrai : la dernière relecture n'avait pas toutes les pages du livre ; il sera relu en entier dès qu'elles y seront toutes.
    public internal(set) var isPartial: Bool?
    public var lessons: [StudyLesson]
    public var sentences: [StudySentence]
    /// Mots numérotés d'un livre de mots ; vide pour un manuel de grammaire.
    public var entries: [StudyEntry] = []
    /// Sens et traductions du manuel rendus en français, d'après leur texte d'origine. Rangés à part : une relecture ne les perd pas.
    public var french: [String: String] = [:]
    /// 0 : lu par l'app. Sinon, le numéro d'un contrôle fait à la main sur le Mac : l'app ne le relit plus, elle ferait moins bien.
    public var control = 0

    /// Un livre de mots : ses parties ne sont pas des leçons à suivre.
    public var isWordList: Bool { layout == VocabularyPages.name }
    /// Le texte du manuel en français s'il est traduit, sinon tel quel.
    public func inFrench(_ text: String) -> String { french[text] ?? text }
    /// Sens français d'un mot de liste. Un même mot anglais sert à plusieurs mots (« park » : un parc, se garer) : le sien, rangé sous
    /// « mot, tabulation, sens », passe avant celui du texte seul.
    public func french(_ entry: StudyEntry) -> String? { french["\(entry.word)\t\(entry.meaning)"] ?? french[entry.meaning] }
}

/// Les choix de NOxygen59 et les phrases gardées pour l'examen. Une relecture du livre n'y touche pas.
public struct StudyChoices: Codable, Equatable, Sendable {
    public struct Correction: Codable, Equatable, Sendable {
        /// Phrase telle que lue par l'IA : la correction ne vaut que pour elle.
        public let original, ja, reading: String
        public init(original: String, ja: String, reading: String) { (self.original, self.ja, self.reading) = (original, ja, reading) }
    }
    /// Gardées hors du cours, pour l'examen seulement.
    public var reserved: Set<String> = []
    /// Vérifiées à la main.
    public var approved: Set<String> = []
    /// Écartées de partout.
    public var rejected: Set<String> = []
    public var corrected: [String: Correction] = [:]
    public init() {}

    /// Union de deux séries de choix (import d'une base) : ce qui est réservé ou écarté d'un côté le reste. `self` l'emporte.
    /// `isChecked` : l'autre vient d'un livre mieux contrôlé ; ce qu'il écarte est fautif, même validé ici. Une phrase réparée ici ne l'est
    /// plus : elle reste.
    public mutating func merge(_ other: StudyChoices, isChecked: Bool = false) {
        reserved.formUnion(other.reserved)
        let repaired = corrected.filter { other.corrected[$0.key] != $0.value }.keys
        rejected.formUnion(other.rejected.subtracting(isChecked ? Set(repaired) : approved))
        approved = approved.union(other.approved).subtracting(rejected)
        corrected.merge(other.corrected) { mine, _ in mine }
    }

    /// Les choix dont la phrase n'est pas dans le livre : sa liste a été coupée entre deux lignes, et le reste se lit comme si de rien n'était.
    func missing(in book: StudyBook) -> Set<String> { reserved.union(approved).union(rejected).union(corrected.keys).subtracting(book.sentences.map(\.id)) }

    /// Une phrase corrigée à la main que `next` n'a plus : personne d'autre ne sait ce qui avait été écrit.
    func losesCorrection(in next: StudyChoices) -> Bool { !Set(corrected.values.map(\.original)).isSubset(of: next.corrected.values.map(\.original)) }

    /// Sans ceux dont la phrase manque.
    public func known(in book: StudyBook) -> StudyChoices {
        let missing = missing(in: book)
        var out = self
        (out.reserved, out.approved, out.rejected) = (reserved.subtracting(missing), approved.subtracting(missing), rejected.subtracting(missing))
        out.corrected = corrected.filter { !missing.contains($0.key) }
        return out
    }

    /// Les mêmes choix après une relecture du livre. Deux exemples de même numéro peuvent échanger leur identifiant : c'est le texte
    /// qui dit quelle phrase avait été choisie. Un texte qui a changé n'a plus été vérifié par personne.
    public func following(_ old: StudyBook, to new: StudyBook) -> StudyChoices {
        let now = Dictionary(new.sentences.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), texts = Dictionary(grouping: new.sentences, by: \.ja)
        var renamed: [String: String] = [:], changed: Set<String> = []
        for sentence in old.sentences {
            // Corrigée ici, elle peut être telle que lue, ou déjà corrigée dans l'autre livre.
            let known = [corrected[sentence.id]?.original, sentence.ja, corrected[sentence.id]?.ja].compactMap { $0 }
            if let text = now[sentence.id]?.ja, known.contains(text) { continue }
            // Dans sa leçon d'abord ; ailleurs, seulement si aucune autre phrase ne porte ce texte.
            let twins = known.lazy.compactMap { texts[$0] }.first ?? []
            if let twin = twins.first(where: { $0.lesson == sentence.lesson }) ?? (twins.count == 1 ? twins[0] : nil) { renamed[sentence.id] = twin.id } else { changed.insert(sentence.id) }
        }
        // La liste de l'ancien livre a été coupée : le texte d'une correction dit encore laquelle c'était. Sinon le numéro ne vaut que pour la
        // même lecture, ou tant qu'aucune autre phrase ne le porte.
        let lost = missing(in: old)
        var numbered: Set<String> = []
        for id in lost {
            let known = [corrected[id]?.original, corrected[id]?.ja].compactMap { $0 }, text = now[id]?.ja
            if let text, known.contains(text) { continue }
            if let twins = known.lazy.compactMap({ texts[$0] }).first, twins.count == 1 { renamed[id] = twins[0].id } else if text != nil { numbered.insert(id) }
        }
        // Une seule phrase retrouvée sous un autre numéro : les numéros ont bougé, ils ne disent plus rien des autres.
        let isSameReading = old.version == new.version && old.control == new.control && old.pages == new.pages && renamed.isEmpty
        if !isSameReading { changed.formUnion(numbered) }
        // Un choix dont le texte n'est plus là s'en va : son numéro peut désigner une autre phrase, déjà montrée.
        let kept = Set(old.sentences.map(\.id)).union(lost).subtracting(changed)
        func moved(_ ids: Set<String>) -> Set<String> { Set(ids.intersection(kept).map { renamed[$0] ?? $0 }) }
        var out = StudyChoices()
        out.reserved = moved(reserved)
        out.rejected = moved(rejected)
        out.approved = moved(approved)
        out.corrected = Dictionary(corrected.filter { kept.contains($0.key) }.map { (renamed[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        return out
    }
}

public extension StudyBook {
    /// Faux : une page a changé, l'app lit mieux qu'avant, ou l'analyseur japonais est arrivé depuis.
    func isCurrent(pages now: [Int: String], hasAnalyzer: Bool) -> Bool {
        matches(now) && (control > 0 || version == Self.readerVersion && (hasWords || !hasAnalyzer) && !(isPartial == true && contentPages.allSatisfy { now[$0] != nil }))
    }

    /// Une page sans texte n'a pas changé : tournée pour être relue, elle attend sa lecture et garde son ancienne empreinte.
    func matches(_ now: [Int: String]) -> Bool { now.allSatisfy { pages[$0.key] == $0.value } }

    /// Pages du document. Dans `pages`, une page retirée garde son empreinte sous un numéro négatif : si elle revient, elle est reconnue.
    var present: [Int: String] { pages.filter { $0.key >= 0 } }

    /// Le livre quand ses pages ont changé : ses leçons, ses phrases et ses mots suivent celles qui ont bougé. Ceux d'une page
    /// retirée restent : la base ne perd rien quand un document change.
    /// `ids` : les identifiants que l'app donne aux pages, avant et maintenant, dans l'ordre. Sans eux (PDF remplacé, base venue
    /// d'ailleurs), le texte des pages dit au mieux où elles sont passées.
    /// `count` : pages du document ; sans lui, une page pas encore lue n'est pas une page retirée.
    func following(pages now: [Int: String], count: Int? = nil, ids: (before: [String], now: [String])? = nil) -> StudyBook {
        func id(_ page: Int) -> String? { ids.flatMap { $0.before.indices.contains(page) ? $0.before[page] : removedIds?[page] } }
        var known: [Int: Int] = [:], settled: Set<Int> = []
        if let ids {
            let places = Dictionary(zip(ids.now, 0...), uniquingKeysWith: { first, _ in first })
            for page in Set(pages.keys).union(contentPages) { known[page] = id(page).flatMap { places[$0] } }
            // Déjà là la dernière fois, même jamais lue : ce n'est pas une page qui revient.
            settled = Set(ids.before.compactMap { places[$0] })
        } else { known = alignment(with: now) }
        // Puis celles qui reviennent, ou qui ont changé de place ; une page dont l'identifiant est connu ne se retrouve que par lui.
        let kept = settled.union(known.values), lost = pages.keys.filter { known[$0] == nil && id($0) == nil }.sorted()
        var found = known, free = Dictionary(grouping: now.keys.filter { !kept.contains($0) }.sorted()) { now[$0] ?? "" }
        for page in lost {
            // Avec les identifiants, la place d'une page partie avant eux ne se devine que sans hésitation.
            if let text = pages[page], let place = free[text]?.first, ids == nil || free[text]?.count == 1 && lost.filter({ pages[$0] == text }).count == 1 {
                found[page] = place
                free[text]?.removeFirst()
            }
        }
        let taken = Set(found.values)
        // Les deux bouts du document encadrent aussi une page.
        var marks: [Int: Int] = [:], ends = known.merging([-1: -1]) { page, _ in page }
        if let old = self.count, let count { ends[old] = count }
        var gone = pages.filter { $0.key < 0 && found[$0.key] == nil }
        var waiting: [Int: String] = [:]
        for (page, new) in known where now[new] == nil { waiting[new] = pages[page] }
        var goneIds = ids == nil ? nil : removedIds?.filter { gone[$0.key] != nil }
        func place(_ page: Int) -> Int {
            if let new = found[page] ?? marks[page] { return new }
            if page < 0 { return page }
            // Retirée, si les pages connues qui l'entourent se sont rapprochées. Sinon elle a été relue : à la même distance de la plus proche.
            let before = ends.filter { $0.key < page }.max { $0.key < $1.key }, after = ends.filter { $0.key > page }.min { $0.key < $1.key }
            let isCut = before.map { before in after.map { $0.value - $0.key < before.value - before.key } ?? false } ?? false
            let near = known.min { (abs($0.key - page), $0.key) < (abs($1.key - page), $1.key) }, new = near.map { page + $0.value - $0.key } ?? page
            guard ids != nil || isCut || new < 0 || new >= count ?? .max || taken.contains(new) else { return new }
            let mark = (gone.keys.min() ?? 0) - 1
            (gone[mark], marks[page]) = (pages[page] ?? "", mark)
            if let id = id(page) { goneIds = (goneIds ?? [:]).merging([mark: id]) { id, _ in id } }
            return mark
        }
        var book = self
        book.lessons = lessons.map { var lesson = $0; lesson.page = place(lesson.page); return lesson }
        book.sentences = sentences.map { var sentence = $0; sentence.page = place(sentence.page); return sentence }
        book.entries = entries.map { var entry = $0; entry.page = place(entry.page); return entry }
        book.pages = now.merging(gone) { page, _ in page }.merging(waiting) { page, _ in page }
        (book.count, book.removedIds) = (count ?? self.count, goneIds)
        return book
    }

    private var contentPages: Set<Int> { Set(lessons.map(\.page) + sentences.map(\.page) + entries.map(\.page)) }

    /// Les pages restées dans le même ordre, même quand plusieurs ont le même texte ; elles servent de repère aux autres.
    private func alignment(with now: [Int: String]) -> [Int: Int] {
        let old = present.keys.sorted(), new = now.keys.sorted()
        var removed: Set<Int> = [], added: Set<Int> = []
        for change in new.map({ now[$0] ?? "" }).difference(from: old.map { pages[$0] ?? "" }) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(old.indices.filter { !removed.contains($0) }.map { old[$0] }, new.indices.filter { !added.contains($0) }.map { new[$0] }))
    }

    /// Le livre après une relecture. Toutes ses pages sont là : la relecture le remplace. Sinon il reste tel quel, car le lecteur ne voit
    /// plus le titre d'une leçon dont la page est partie ; ce que donnent les pages jamais lues s'y ajoute.
    /// shortcut: une page corrigée après un retrait ne change plus ce qu'elle avait donné ; « Ma base » le corrige.
    func renewed(by reading: StudyBook, ids: (before: [String], now: [String])? = nil) -> StudyBook {
        let now = reading.present
        var book = following(pages: now, count: reading.count, ids: ids)
        let read = reading.named(after: book), places = book.contentPages
        guard places.contains(where: { now[$0] == nil }) || read.lessons.isEmpty && !lessons.isEmpty else { return read }
        let known = Set(pages.values), fresh = Set(now.filter { !known.contains($0.value) && !places.contains($0.key) }.keys)
        book.isPartial = true
        (book.title, book.version) = (read.title, read.version)
        guard read.layout == layout else {
            // Trop peu de pages pour reconnaître le livre : les nouvelles restent à lire.
            for page in fresh { book.pages[page] = nil }
            return book
        }
        if !hasWords, read.hasWords {
            // L'analyseur japonais est arrivé depuis : ses mots viennent de la relecture, phrase par phrase.
            let twins = Dictionary(read.sentences.map { ("\($0.page) \($0.ja)", $0) }, uniquingKeysWith: { first, _ in first })
            book.sentences = book.sentences.map { sentence in
                // Lue sous une autre leçon, sa tournure serait celle de l'autre.
                guard var twin = twins["\(sentence.page) \(sentence.ja)"], twin.lesson == sentence.lesson else { return sentence }
                twin.id = sentence.id
                return twin
            }
            // Faux tant qu'une phrase attend ses mots : `ManualReader.applying` les lui donne.
            book.hasWords = !book.sentences.contains { $0.words.isEmpty }
        }
        let words = Set(entries.map(\.id))
        let added = read.entries.filter { fresh.contains($0.page) && !words.contains($0.id) }, examples = Set(added.map(\.sentence)), parts = Set(added.map(\.lesson))
        book.entries += added
        let seen = Set(read.lessons.map(\.id))
        var next = 0
        for var lesson in read.lessons {
            if let index = book.lessons.firstIndex(where: { $0.id == lesson.id }) { next = index + 1; continue }
            guard isWordList ? parts.contains(lesson.id) : fresh.contains(lesson.page) else { continue }
            // À sa place dans le livre : après la leçon qui la précède, et après celles qui sont parties de là.
            let place = book.lessons[next...].firstIndex { seen.contains($0.id) } ?? book.lessons.count
            if place > next { lesson.isLoose = true }
            book.lessons.insert(lesson, at: place)
            next = place + 1
        }
        let count = book.sentences.count
        if isWordList { book.sentences += read.sentences.filter { examples.contains($0.id) } } else {
            // Une page sans titre est la suite de la leçon lue avant elle, sauf si la suivante du livre est partie : elle peut être la
            // sienne. Quand l'ordre du livre n'est plus certain, une telle page n'est donnée à personne.
            let nexts = book.lessons.dropFirst().map { seen.contains($0.id) } + [true]
            let sure = book.lessons.contains { $0.isLoose == true } ? [] : Set(zip(book.lessons, nexts).filter(\.1).map(\.0.id))
            let titles = Dictionary(book.lessons.map { ($0.id, $0.page) }, uniquingKeysWith: { first, _ in first })
            var numbers = Set(sentences.map(\.id)), texts = Set(sentences.map { "\($0.lesson) \($0.ja)" })
            for var sentence in read.sentences where fresh.contains(sentence.page) && (sure.contains(sentence.lesson) || titles[sentence.lesson] == sentence.page) {
                guard texts.insert("\(sentence.lesson) \(sentence.ja)").inserted else { continue }
                // Même règle que le lecteur pour un numéro déjà pris.
                var number = Int(sentence.id.dropFirst(sentence.lesson.count + 1)) ?? 0
                while !numbers.insert("\(sentence.lesson)#\(number)").inserted { number += 100 }
                sentence.id = "\(sentence.lesson)#\(number)"
                book.sentences.append(sentence)
            }
        }
        if !read.hasWords, book.sentences.count > count { book.hasWords = false }
        return book
    }

    /// Une relecture où chaque leçon garde le nom qu'elle avait dans `old`, passé par `following` : son suivi y est rangé. Une leçon
    /// nouvelle prend un nom que personne n'a eu.
    private func named(after old: StudyBook) -> StudyBook {
        // Le titre d'une partie d'un livre de mots ne revient pas ; celui d'une leçon de grammaire, si.
        func place(_ lesson: StudyLesson) -> String { isWordList ? lesson.title : "\(lesson.page) \(lesson.title)" }
        let before = Dictionary(grouping: old.lessons, by: place)
        var names: [String: String] = [:], taken: Set<String> = []
        for lesson in lessons {
            if let same = before[place(lesson)], same.count == 1, taken.insert(same[0].id).inserted { names[lesson.id] = same[0].id }
        }
        let here = Set(old.lessons.filter { pages[$0.page] != nil }.map(\.id)).subtracting(taken)
        taken.formUnion(old.lessons.map(\.id))
        for lesson in lessons where names[lesson.id] == nil {
            let id = here.contains(lesson.id) || !taken.contains(lesson.id) ? lesson.id : (2...).lazy.map { "\(lesson.id)-\($0)" }.first { !taken.contains($0) }!
            taken.insert(id)
            names[lesson.id] = id
        }
        var book = self
        for index in lessons.indices { book.lessons[index].id = names[lessons[index].id]! }
        for index in entries.indices { book.entries[index].lesson = names[entries[index].lesson] ?? entries[index].lesson }
        for index in sentences.indices {
            let old = sentences[index].lesson, name = names[old] ?? old
            book.sentences[index].lesson = name
            if !isWordList { book.sentences[index].id = name + sentences[index].id.dropFirst(old.count) }
        }
        return book
    }

    /// Confirmée par le livre, ou validée à la main, et pas écartée : le cours ne montre que ces phrases.
    func isUsable(_ sentence: StudySentence, _ choices: StudyChoices) -> Bool {
        !choices.rejected.contains(sentence.id) && (sentence.state == .sure || sentence.state == .plausible || choices.approved.contains(sentence.id))
    }

    /// L'examen demande plus que le cours : aucune lecture inhabituelle, sauf validée à la main.
    func isExamReady(_ sentence: StudySentence, _ choices: StudyChoices) -> Bool {
        isUsable(sentence, choices) && (sentence.state != .plausible || choices.approved.contains(sentence.id))
    }

    /// Phrases à garder pour l'examen : une par leçon à partir de quatre phrases, deux à partir de sept. Un choix déjà fait
    /// reste, même si la leçon perd des phrases ; une phrase écartée est remplacée.
    func reserving(_ choices: StudyChoices) -> StudyChoices {
        var choices = choices
        // La même phrase imprimée deux fois resterait visible à son autre place ; une phrase corrigée à la main a été vue.
        let copies = Dictionary(grouping: sentences, by: \.ja).mapValues(\.count)
        choices.reserved.subtract(choices.rejected.union(choices.corrected.keys).union(sentences.filter { copies[$0.ja] != 1 }.map(\.id)))
        for (_, all) in Dictionary(grouping: sentences, by: \.lesson) {
            let usable = all.filter { isUsable($0, choices) }
            let wanted = usable.count >= 7 ? 2 : usable.count >= 4 ? 1 : 0
            let missing = wanted - all.filter { choices.reserved.contains($0.id) && isExamReady($0, choices) }.count
            guard missing > 0 else { continue }
            // Les deux premières présentent la tournure : elles restent au cours. Celles où elle est retrouvée servent le mieux.
            // Une phrase corrigée à la main ne ressemble plus au texte de sa page : elle ne pourrait pas y être masquée.
            let free = usable.dropFirst(2).filter { !choices.reserved.contains($0.id) && choices.corrected[$0.id] == nil && copies[$0.ja] == 1 && isExamReady($0, choices) }
            let best = free.sorted { ($0.mark == nil ? 1 : 0, Self.fingerprint($0.id)) < ($1.mark == nil ? 1 : 0, Self.fingerprint($1.id)) }
            choices.reserved.formUnion(best.prefix(missing).map(\.id))
        }
        return choices
    }

    /// Empreinte stable d'un lancement à l'autre, contrairement à `hashValue` (FNV-1a, 64 bits).
    static func fingerprint(_ text: String) -> String {
        let hash = text.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }
}

public extension StudyBook {
    /// Textes montrés au cours, tous livres : une phrase gardée dans l'un et montrée dans l'autre n'est pas posée à l'examen.
    static func shown(_ books: [(StudyBook, StudyChoices)]) -> Set<String> {
        Set(books.flatMap { book, choices in book.sentences.filter { !choices.reserved.contains($0.id) }.map(\.ja) })
    }

    /// Phrases du livre, prêtes pour une question : celles de l'examen, ou celles du cours.
    func examSentences(_ choices: StudyChoices, reserved: Bool, lesson: String? = nil) -> [ExamSentence] {
        let lessons = Dictionary(lessons.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), entries = Dictionary(entries.map { ($0.sentence, $0) }, uniquingKeysWith: { first, _ in first })
        return sentences.compactMap { sentence in
            guard choices.reserved.contains(sentence.id) == reserved, reserved ? isExamReady(sentence, choices) : isUsable(sentence, choices),
                  lesson == nil || sentence.lesson == lesson, let owner = lessons[sentence.lesson] else { return nil }
            // Dans un livre de mots, la correction rappelle le mot, pas la partie du livre.
            let entry = entries[sentence.id]
            return ExamSentence(key: "\(id)/\(sentence.id)", book: id, page: sentence.page < 0 ? nil : sentence.page, lesson: owner.id, title: entry?.word ?? owner.title, meaning: entry.map { french($0) ?? $0.meaning } ?? inFrench(owner.meaning), origin: owner.meaning, level: level,
                                ja: sentence.ja, translation: inFrench(sentence.translation), rubies: sentence.rubies, mark: sentence.mark, words: sentence.words, cuts: sentence.cuts)
        }
    }
}
