// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Les parties du JLPT que la base sait remplir sans rien inventer.
public enum ExamPart: String, Codable, CaseIterable, Sendable {
    /// 漢字読み : lire un mot souligné.
    case reading
    /// 表記 : écrire en kanji un mot donné en kana.
    case writing
    /// 文脈規定 : le mot qui va dans la phrase.
    case word
    /// 文法形式 : la tournure qui va dans la phrase.
    case form
    /// 文の組み立て : remettre quatre morceaux dans l'ordre, dire lequel va sur l'étoile.
    case order

    public var japanese: String {
        switch self {
        case .reading: return "漢字読み"
        case .writing: return "表記"
        case .word: return "文脈規定"
        case .form: return "文法形式"
        case .order: return "文の組み立て"
        }
    }
    /// Nombre de questions d'un examen blanc.
    public var count: Int {
        switch self {
        case .reading, .writing, .order: return 5
        case .word: return 7
        case .form: return 12
        }
    }
}

/// Une phrase prête pour une question, avec de quoi revenir à sa leçon et à sa page.
public struct ExamSentence: Codable, Hashable, Sendable {
    /// `<livre>/<phrase>`, ou `fiche/<fiche>` : unique dans toute la base.
    public let key: String
    /// `nil` : phrase d'une fiche de l'app.
    public let book: String?
    public let page: Int?
    /// Identifiant de la leçon (dans son livre) ou de la fiche.
    public let lesson: String
    public let title, meaning, level: String
    /// Sens de la leçon tel que le manuel l'écrit : deux leçons se comparent dans la même langue, même si l'une n'est pas traduite.
    public let origin: String?
    public let ja, translation: String
    public let rubies: [ReadingCheck.Ruby]
    public let mark: Range<Int>?
    public var words: [StudyWord]
    public var cuts: [Int]

    /// Tous les mots porteurs de sens de la leçon, dans les deux langues.
    var keywords: Set<String> { ExamBuilder.keywords(meaning + " " + (origin ?? "")) }

    public init(key: String, book: String?, page: Int?, lesson: String, title: String, meaning: String, origin: String? = nil, level: String, ja: String, translation: String,
                rubies: [ReadingCheck.Ruby], mark: Range<Int>?, words: [StudyWord], cuts: [Int]) {
        (self.key, self.book, self.page, self.lesson) = (key, book, page, lesson)
        (self.title, self.meaning, self.origin, self.level, self.ja, self.translation) = (title, meaning, origin, level, ja, translation)
        (self.rubies, self.mark, self.words, self.cuts) = (rubies, mark, words, cuts)
    }
}

/// Une question : une vraie phrase dont une partie est soulignée, retirée ou mélangée.
public struct ExamQuestion: Codable, Identifiable, Hashable, Sendable {
    public var id: String { "\(part.rawValue):\(sentence.key)" }
    public let part: ExamPart
    public let sentence: ExamSentence
    /// Partie soulignée ou retirée, en caractères.
    public let zone: Range<Int>
    public let choices: [String]
    public let answer: Int
    /// 文の組み立て : place de chaque morceau (indices de `choices` dans le bon ordre). Vide pour les autres parties.
    public let order: [Int]
    /// 表記 : le mot en kana, montré à la place de celui en kanji.
    public var kana: String? = nil
    /// La traduction se lit avec la question : elle seule dit laquelle des réponses possibles est la bonne.
    public var isTranslated: Bool { part == .word || part == .form }
    /// Place de l'étoile dans `order`.
    public static let star = 2

    /// Faux : un fichier abîmé ou écrit ailleurs, qui ferait sortir l'écran de la phrase ou des réponses.
    var isWellFormed: Bool {
        zone.lowerBound >= 0 && !zone.isEmpty && zone.upperBound <= sentence.ja.count && choices.count == 4 && choices.indices.contains(answer)
            && (part == .order ? order.sorted() == Array(choices.indices) : order.isEmpty)
    }
}

/// Un examen, en cours ou rendu. Les questions y sont copiées : il reste lisible si le livre s'en va.
public struct ExamAttempt: Codable, Identifiable, Sendable {
    public enum Mode: String, Codable, Sendable { case exam, training, mistakes }
    public let id: UUID
    public let started: Date
    public let level: String
    public let mode: Mode
    /// Secondes accordées ; `nil` : sans minuteur.
    public let limit: Int?
    public let questions: [ExamQuestion]
    /// Réponse choisie, par question.
    public var answers: [Int?]
    /// Questions marquées à revoir avant de rendre.
    public var flagged: Set<Int> = []
    /// Questions dont l'autre réponse marchait aussi, d'après NOxygen59 : elles comptent juste.
    public var accepted: Set<Int> = []
    /// Temps passé, en secondes ; le minuteur s'arrête quand l'app est fermée.
    public var spent = 0
    public var finished: Date?

    public init(level: String, mode: Mode, limit: Int?, questions: [ExamQuestion], started: Date = Date()) {
        (id, self.started, self.level, self.mode, self.limit, self.questions) = (UUID(), started, level, mode, limit, questions)
        answers = Array(repeating: nil, count: questions.count)
    }

    var isWellFormed: Bool {
        !questions.isEmpty && answers.count == questions.count && questions.allSatisfy(\.isWellFormed) && answers.allSatisfy { $0.map((0..<4).contains) ?? true }
            && flagged.union(accepted).allSatisfy(questions.indices.contains)
    }

    public func isRight(_ index: Int) -> Bool { answers[index] == questions[index].answer || accepted.contains(index) }
    public var right: Int { questions.indices.filter(isRight).count }
    public var answered: Int { answers.compactMap { $0 }.count }
    /// Bonnes réponses et total par partie, dans l'ordre du JLPT.
    public var byPart: [(part: ExamPart, right: Int, total: Int)] {
        ExamPart.allCases.compactMap { part in
            let all = questions.indices.filter { questions[$0].part == part }
            return all.isEmpty ? nil : (part, all.filter(isRight).count, all.count)
        }
    }
}

/// Où NOxygen59 en est à un niveau, d'après sa dernière réponse à chaque question : refaite juste, elle ne compte plus comme ratée.
public struct ExamBalance: Sendable {
    public struct Part: Sendable {
        public let part: ExamPart
        public fileprivate(set) var right = 0, total = 0
        /// `nil` : trop peu de réponses pour en dire quelque chose.
        public var share: Double? { total < 5 ? nil : Double(right) / Double(total) }
    }
    public struct Lesson: Sendable {
        /// `nil` : fiche de l'app.
        public let book: String?
        public let id, title: String
        public fileprivate(set) var missed: Int
    }
    /// Toutes les parties, la plus faible d'abord ; celles sans assez de réponses à la fin.
    public let parts: [Part]
    /// À refaire, les plus récentes d'abord, questions laissées blanches comprises.
    public let missed: [ExamQuestion]
    /// Leçons dont la tournure est ratée, les plus ratées d'abord. Un kanji ou un mot raté ne dit rien de la leçon de sa phrase.
    public let lessons: [Lesson]
    public var answered: Int { parts.reduce(0) { $0 + $1.total } }

    /// `attempts` : le plus récent d'abord. `isRejected` : phrase écartée depuis, elle ne compte plus.
    public init(_ attempts: [ExamAttempt], level: String, isRejected: (ExamSentence) -> Bool) {
        var graded: Set<String> = [], given: Set<String> = [], missed: [ExamQuestion] = [], lessons: [Lesson] = []
        var parts = Dictionary(uniqueKeysWithValues: ExamPart.allCases.map { ($0, Part(part: $0)) })
        for attempt in attempts where attempt.level == level {
            for (index, question) in attempt.questions.enumerated() where !isRejected(question.sentence) {
                if graded.insert(question.id).inserted, !attempt.isRight(index) { missed.append(question) }
                // Laissée blanche dans un examen, elle compte fausse sur la copie mais n'est pas une réponse. Ailleurs, c'est « Je ne sais pas ».
                guard attempt.answers[index] != nil || attempt.mode != .exam, given.insert(question.id).inserted else { continue }
                parts[question.part]?.total += 1
                if attempt.isRight(index) { parts[question.part]?.right += 1; continue }
                guard question.part == .form || question.part == .order else { continue }
                let sentence = question.sentence
                if let place = lessons.firstIndex(where: { $0.book == sentence.book && $0.id == sentence.lesson }) { lessons[place].missed += 1 } else {
                    lessons.append(Lesson(book: sentence.book, id: sentence.lesson, title: sentence.title, missed: 1))
                }
            }
        }
        self.missed = missed
        self.lessons = lessons.sorted { $0.missed > $1.missed }
        self.parts = ExamPart.allCases.compactMap { parts[$0] }.sorted { ($0.share ?? 2) < ($1.share ?? 2) }
    }
}

/// Ce que NOxygen59 a déjà vu et fait, tous livres réunis.
public struct StudyProgress: Codable, Equatable, Sendable {
    public struct Lesson: Codable, Equatable, Sendable {
        /// Leçon ouverte.
        public var opened: Date?
        /// Meilleur entraînement, sur `outOf`.
        public var best = 0, outOf = 0
        /// « Je connais déjà ».
        public var known = false
        public init() {}
        public var isDone: Bool { known || (outOf > 0 && Double(best) >= 0.8 * Double(outOf)) }

        func merging(_ other: Lesson) -> Lesson {
            var lesson = self
            lesson.opened = [opened, other.opened].compactMap { $0 }.min()
            lesson.known = known || other.known
            if Double(other.best) / Double(max(1, other.outOf)) > Double(best) / Double(max(1, outOf)) { (lesson.best, lesson.outOf) = (other.best, other.outOf) }
            return lesson
        }
    }
    /// Par `<livre>/<leçon>`, ou `fiche/<fiche>`.
    public var lessons: [String: Lesson] = [:]
    /// Dernière fois où une phrase réservée a été posée : les jamais vues passent d'abord.
    public var asked: [String: Date] = [:]
    /// Réponses refusées qui marchaient aussi, par question : plus jamais proposées ensemble.
    public var alsoRight: [String: Set<String>] = [:]
    public init() {}

    /// Le livre `old` s'appelle désormais `new` : ce qui a été vu et posé le suit.
    public func renaming(_ old: String, to new: String) -> StudyProgress {
        func renamed<Value>(_ values: [String: Value], _ marker: String = "", _ both: (Value, Value) -> Value) -> [String: Value] {
            Dictionary(values.map { key, value in
                guard let range = key.range(of: marker + old + "/"), marker.isEmpty ? range.lowerBound == key.startIndex : true else { return (key, value) }
                return (key.replacingCharacters(in: range, with: marker + new + "/"), value)
            }, uniquingKeysWith: both)
        }
        var out = self
        (out.lessons, out.asked, out.alsoRight) = (renamed(lessons) { $0.merging($1) }, renamed(asked, "", max), renamed(alsoRight, ":") { $0.union($1) })
        return out
    }

    public func merging(_ other: StudyProgress) -> StudyProgress {
        var out = self
        out.lessons.merge(other.lessons) { $0.merging($1) }
        out.asked.merge(other.asked, uniquingKeysWith: max)
        out.alsoRight.merge(other.alsoRight) { $0.union($1) }
        return out
    }
}
