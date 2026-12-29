// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import StudyKit

/// Fabrique les questions hors du fil principal : le découpage des phrases et les dictionnaires prennent une à deux secondes.
@MainActor
enum StudyExams {
    /// Phrases du niveau, et celles qui peuvent être posées.
    struct Pool: Sendable { let known, asked: [ExamSentence] }

    static func questions(_ wanted: [ExamPart: Int], isFilled: Bool = false, from pool: Pool, _ dictionary: DictionaryModel) async -> [ExamQuestion] {
        let journey = DiagnosticJourney(.revision, "etude_examen"), progress = StudyLibrary.shared.progress
        let lookups = await StudyWords.shared.examLookups(dictionary)
        let made = await Task.detached(priority: .userInitiated) { () -> [ExamQuestion] in
            var random = SystemRandomNumberGenerator()
            return ExamBuilder(known: pool.known, lookups: lookups, alsoRight: progress.alsoRight).questions(wanted, isFilled: isFilled, from: pool.asked, asked: progress.asked, using: &random)
        }.value
        if made.isEmpty { _ = journey.refuse("etude_examen", cause: .introuvable) } else { _ = journey.succeed("etude_examen") }
        return made
    }

    /// Sur une leçon : ses phrases de cours, jamais celles gardées pour l'examen.
    static func questions(_ wanted: [ExamPart: Int], lesson item: StudyItem, _ dictionary: DictionaryModel) async -> [ExamQuestion] {
        let sentences = await StudyLibrary.shared.examSentences(item.level, cards: true).known
        return await questions(wanted, from: Pool(known: sentences, asked: sentences.filter { $0.book == item.book && $0.lesson == item.lesson?.id }), dictionary)
    }
}
