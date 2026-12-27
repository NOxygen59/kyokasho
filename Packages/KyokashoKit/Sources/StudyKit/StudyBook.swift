// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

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
    public let id: String
    public let lesson: String
    /// Page du document, à partir de 0.
    public let page: Int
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
    public let base: String
    /// Lecture de la forme écrite ici.
    public let reading: String
    /// Le livre et l'analyseur sont d'accord sur cette lecture, ou le livre l'imprime plusieurs fois. Sinon, pas de question dessus.
    public let isSure: Bool
    /// Catégorie et forme conjuguée : deux mots de même `kind` et même `form` se remplacent sans casser la phrase.
    public let kind, form: String
    public var range: Range<Int> { start..<end }
}

/// Une leçon d'un manuel : une tournure, son sens, sa construction et ses phrases.
public struct StudyLesson: Codable, Identifiable, Hashable, Sendable {
    /// Le titre, suivi de « -2 » s'il revient dans le livre. Ne dépend pas de la page.
    public let id: String
    public let number: Int
    public let title: String
    /// Lecture du titre, en kana ; vide s'il n'a pas de kanji.
    public let reading: String
    public let page: Int
    public let meaning: String
    /// Une ligne par construction, ses morceaux dans l'ordre : « Verb (casual) », « 以上（は） ».
    public let forms: [[String]]
    /// Remarques du manuel.
    public let notes: [String]
}

/// Un manuel lu : ce que l'app en a compris. Les choix faits à la main sont à part, dans `StudyChoices`.
public struct StudyBook: Codable, Identifiable, Sendable {
    /// Change quand la lecture des pages change : les livres sont alors relus.
    public static let readerVersion = 1

    public let id: String
    public var title: String
    /// N5 à N1, ou vide.
    public let level: String
    /// Mise en page reconnue ; `nil` : inconnue, aucune leçon n'est devinée.
    public let layout: String?
    public let version: Int
    /// Faux : lu sans l'analyseur japonais, donc sans mots ; à relire quand il sera là.
    public let hasWords: Bool
    /// Empreinte du texte de chaque page lue, pour ne relire que si une page change.
    public let pages: [Int: String]
    public var lessons: [StudyLesson]
    public var sentences: [StudySentence]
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
    public mutating func merge(_ other: StudyChoices) {
        reserved.formUnion(other.reserved)
        approved.formUnion(other.approved.subtracting(rejected))
        rejected.formUnion(other.rejected.subtracting(approved))
        corrected.merge(other.corrected) { mine, _ in mine }
    }

    /// Les mêmes choix après une relecture du livre. Deux exemples de même numéro peuvent échanger leur identifiant : c'est le texte
    /// qui dit quelle phrase avait été choisie. Un texte qui a changé n'a plus été vérifié par personne.
    public func following(_ old: StudyBook, to new: StudyBook) -> StudyChoices {
        let now = Dictionary(new.sentences.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), lessons = Dictionary(grouping: new.sentences, by: \.lesson)
        var renamed: [String: String] = [:], changed: Set<String> = []
        for sentence in old.sentences {
            let text = corrected[sentence.id]?.original ?? sentence.ja
            guard now[sentence.id]?.ja != text else { continue }
            if let twin = lessons[sentence.lesson]?.first(where: { $0.ja == text }) { renamed[sentence.id] = twin.id } else { changed.insert(sentence.id) }
        }
        func moved(_ ids: Set<String>) -> Set<String> { Set(ids.map { renamed[$0] ?? $0 }) }
        var out = StudyChoices()
        out.reserved = moved(reserved)
        out.rejected = moved(rejected)
        out.approved = moved(approved.subtracting(changed))
        out.corrected = Dictionary(corrected.filter { !changed.contains($0.key) }.map { (renamed[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        return out
    }
}

public extension StudyBook {
    /// Faux : une page a changé, l'app lit mieux qu'avant, ou l'analyseur japonais est arrivé depuis.
    func isCurrent(pages now: [Int: String], hasAnalyzer: Bool) -> Bool {
        version == Self.readerVersion && (hasWords || !hasAnalyzer) && pages == now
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
        choices.reserved.subtract(choices.rejected)
        for (_, all) in Dictionary(grouping: sentences, by: \.lesson) {
            let usable = all.filter { isUsable($0, choices) }
            let wanted = usable.count >= 7 ? 2 : usable.count >= 4 ? 1 : 0
            let missing = wanted - all.filter { choices.reserved.contains($0.id) }.count
            guard missing > 0 else { continue }
            // Les deux premières présentent la tournure : elles restent au cours. Celles où elle est retrouvée servent le mieux.
            // Une phrase corrigée à la main ne ressemble plus au texte de sa page : elle ne pourrait pas y être masquée.
            let free = usable.dropFirst(2).filter { !choices.reserved.contains($0.id) && choices.corrected[$0.id] == nil && isExamReady($0, choices) }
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
    /// Phrases du livre, prêtes pour une question : celles de l'examen, ou celles du cours.
    func examSentences(_ choices: StudyChoices, reserved: Bool, lesson: String? = nil) -> [ExamSentence] {
        let lessons = Dictionary(lessons.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return sentences.compactMap { sentence in
            guard choices.reserved.contains(sentence.id) == reserved, reserved ? isExamReady(sentence, choices) : isUsable(sentence, choices),
                  lesson == nil || sentence.lesson == lesson, let owner = lessons[sentence.lesson] else { return nil }
            return ExamSentence(key: "\(id)/\(sentence.id)", book: id, page: sentence.page, lesson: owner.id, title: owner.title, meaning: owner.meaning, level: level,
                                ja: sentence.ja, translation: sentence.translation, rubies: sentence.rubies, mark: sentence.mark, words: sentence.words, cuts: sentence.cuts)
        }
    }
}
