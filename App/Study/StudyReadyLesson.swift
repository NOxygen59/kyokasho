// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GrammarKit
import OCRKit
import ReaderCore
import StudyKit
import SwiftUI
import YomitanKit

/// Une liste de leçons toutes faites, puis la leçon touchée.
struct StudyReadyLessons: View {
    let catalogue: StudyCatalogue, list: StudyCatalogue.List
    @Binding var level: String
    let onBack: () -> Void

    @State private var entries: [StudyCatalogue.Entry] = []
    @State private var opened: StudyCatalogue.Lesson?
    @State private var error: String?

    var body: some View {
        ZStack {
            // Gardée sous la leçon : au retour, elle n'a pas bougé.
            rows.opacity(opened == nil ? 1 : 0).allowsHitTesting(opened == nil).accessibilityHidden(opened != nil)
            if let opened { StudyReadyLesson(lesson: opened, kind: list.name) { self.opened = nil } }
        }
        .padding(.horizontal, 24).padding(.top, 14)
        .atelierPanel()
        .task {
            let catalogue = catalogue, list = list
            do {
                entries = try await Task.detached(priority: .userInitiated) { try catalogue.entries(list, try catalogue.marks(list).map(\.id)) }.value
            } catch { self.error = String(localized: "Liste illisible : \(error.localizedDescription)") }
        }
    }

    private var hasLevels: Bool { entries.contains { !$0.level.isEmpty } }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudyBackButton(title: String(localized: "Toutes les listes"), action: onBack)
            Text(verbatim: list.name).font(Atelier.display(28)).foregroundStyle(Atelier.textPrimary)
            if hasLevels { HStack(spacing: 8) { ForEach(GrammarBook.levels, id: \.self) { value in StudyListPill(title: value, isOn: level == value) { level = value } } } }
            if let error { Text(verbatim: error).font(Atelier.font(14)).foregroundStyle(.red) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(hasLevels ? entries.filter { $0.level == level } : entries) { entry in
                        Button { open(entry.id) } label: {
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    StudyRubyText(entry.word, size: 20, font: .custom("HiraMinProN-W6", size: 20))
                                    Text(verbatim: entry.meaning).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).lineLimit(2).multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").foregroundStyle(Atelier.textTertiary)
                            }
                            .padding(.vertical, 12).frame(minHeight: 64).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Rectangle().fill(Atelier.hairline).frame(height: 1)
                    }
                }
                .padding(.bottom, 20)
            }
            .id(level)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func open(_ id: Int) {
        error = nil
        do { opened = try catalogue.lesson(list, id) } catch { self.error = String(localized: "Leçon illisible : \(error.localizedDescription)") }
    }
}

struct StudyBackButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "chevron.left").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Une leçon sur une seule page (maquette 2.0, variante A, choisie par NOxygen59 le 01/01/2027) : le texte, ses mots, ses questions.
private struct StudyReadyLesson: StudyPage {
    let lesson: StudyCatalogue.Lesson, kind: String
    let onBack: () -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @AppStorage("study.lesson.furigana") private var hasFurigana = true
    /// Phrases dont le français est montré.
    @State private var translated: Set<Int> = []
    @State private var answers: [Int: Int] = [:]
    @State private var inReview: Set<Int> = []
    @State private var busy = false
    @State private var error: String?
    @State private var looking: StudyLookup.Word?

    private var hasLineFrench: Bool { lesson.lines.contains { !$0.french.isEmpty } }
    private var isAllTranslated: Bool { translated.count == lesson.lines.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StudyBackButton(title: kind, action: onBack)
                Spacer(minLength: 0)
                if !lesson.lines.isEmpty {
                    StudyListPill(title: String(localized: "Furigana"), isOn: hasFurigana) { hasFurigana.toggle() }
                    if hasLineFrench || !lesson.french.isEmpty {
                        StudyListPill(title: String(localized: "Français"), isOn: isAllTranslated) { translated = isAllTranslated ? [] : Set(lesson.lines.indices) }
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ruby(lesson.title, size: 28, weight: "W6")
                    Text(verbatim: hasLineFrench ? kind + " · " + String(localized: "touche une phrase pour son français") : kind).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
                        .padding(.top, 4)
                    if !lesson.lines.isEmpty { reading.padding(.top, 14) }
                    if !lesson.models.isEmpty { section(String(localized: "Phrases modèles")) { ForEach(lesson.models.indices, id: \.self) { model(lesson.models[$0]) } } }
                    if !lesson.words.isEmpty { section(String(localized: "Mots")) { words } }
                    if !lesson.questions.isEmpty { section(String(localized: "Questions")) { questions } }
                    // Une traduction contient souvent les réponses : pas avant la dernière.
                    if answers.count == lesson.questions.count {
                        if !lesson.lines.isEmpty, !hasLineFrench, lesson.french.isEmpty {
                            section(String(localized: "Le texte en français")) { AnswerTranslation(texts: lesson.lines.map(\.japanese.text).filter { $0.contains(where: JapaneseText.isJapanese) }) }
                        }
                        if !lesson.english.isEmpty { section(String(localized: "Le texte en anglais")) { text(lesson.english) } }
                    }
                }
                .padding(.bottom, 32).frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
        .task { await check() }
        .appSheet(item: $looking, size: .framed) { word in
            StudyLookup(text: word.text, dictionary: dictionary, onAddCard: nil, shelf: nil)
                .environmentObject(dictionary).environmentObject(review).preferredColorScheme(Theme.current.colorScheme)
        }
    }

    /// Les lectures de la leçon ; celles de l'app quand elle n'en donne pas.
    private func ruby(_ value: StudyCatalogue.RubyText, size: CGFloat, weight: String = "W3") -> some View {
        StudyRubyText(value.text, given: !hasFurigana ? [] : value.rubies.isEmpty ? nil : value.rubies, size: size, font: .custom("HiraMinProN-\(weight)", size: size))
    }

    // MARK: - Le texte

    @ViewBuilder private var reading: some View {
        if hasLineFrench {
            VStack(alignment: .leading, spacing: 4) { ForEach(lesson.lines.indices, id: \.self, content: line) }
        } else {
            if lesson.french.isEmpty { note(String(localized: "Touche un mot pour son sens. La traduction du texte arrive après les questions.")).padding(.bottom, 10) }
            FuriganaTextView(page: OCRPage(engine: "", lines: lesson.lines.map { line in
                OCRLine(text: line.japanese.text, box: NormBox(x: 0, y: 0, w: 1, h: 1), charBoxes: [], measuredCharBoxes: false, vertical: false, confidence: 1)
            }, durationMs: 0), formatted: false, fontSize: 22, readings: !hasFurigana ? lesson.lines.map { _ in [] } : lesson.lines.contains { !$0.japanese.rubies.isEmpty } ? lesson.lines.map(\.japanese.rubies) : nil) { event in
                if case .open(let word, _, false) = event { looking = .init(text: word) }
            }
            if isAllTranslated, !lesson.french.isEmpty { text(lesson.french).padding(.top, 6) }
        }
    }

    private func line(_ index: Int) -> some View {
        let line = lesson.lines[index], isOpen = translated.contains(index)
        return Button { if isOpen { translated.remove(index) } else { translated.insert(index) } } label: {
            VStack(alignment: .leading, spacing: 4) {
                ruby(line.japanese, size: 22)
                if isOpen { Text(verbatim: line.french).font(Atelier.font(16)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            .background(isOpen ? Atelier.surfaceHigh : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint(Text("Français"))
    }

    private func model(_ model: StudyCatalogue.Lesson.Model) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            StudyRubyText(model.pattern, given: hasFurigana ? nil : [], size: 20, font: .custom("HiraMinProN-W6", size: 20))
            Text(verbatim: model.english).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
            ForEach(model.examples, id: \.self) { StudyRubyText($0, given: hasFurigana ? nil : [], size: 19, font: .custom("HiraMinProN-W3", size: 19)) }
        }
        .padding(.vertical, 6)
    }

    // MARK: - Les mots

    private var words: some View {
        let missing = lesson.words.filter { !inReview.contains($0.id) }
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 8)], spacing: 8) {
                ForEach(lesson.words) { word in
                    let isAdded = inReview.contains(word.id)
                    HStack(spacing: 12) {
                        Button { looking = .init(text: word.word) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                StudyRubyText(word.word, reading: word.reading, size: 20, font: .custom("HiraMinProN-W6", size: 20))
                                Text(verbatim: word.french).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        StudyAddButton(isAdded: isAdded) { learn([word]) }.disabled(busy || isAdded)
                    }
                    .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10)
                    .background(Atelier.surfaceHigh.opacity(0.5), in: RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous))
                }
            }
            if missing.count > 1 {
                Button("Apprendre les \(missing.count) mots") { learn(missing) }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
            }
            if let error { Text(verbatim: error).font(Atelier.font(14)).foregroundStyle(.red) }
        }
    }

    private func check() async {
        do { inReview = try await StudyWords.inReview(lesson.words.map { ($0.id, $0.word, $0.reading, false, "") }, review.store) } catch {
            self.error = String(localized: "Liste illisible : \(error.localizedDescription)")
        }
    }

    private func learn(_ words: [StudyCatalogue.Entry]) {
        busy = true
        error = nil
        Task {
            do { try await StudyWords.shared.addCards(words, app, review) } catch { self.error = String(localized: "Ajout impossible : \(error.localizedDescription)") }
            await check()
            busy = false
        }
    }

    // MARK: - Les questions

    private var questions: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(lesson.questions.indices, id: \.self, content: question)
            if answers.count == lesson.questions.count {
                HStack(spacing: 16) {
                    Text("\(answers.filter { lesson.questions[$0.key].answer == $0.value }.count) sur \(lesson.questions.count)").font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary)
                    Button("Recommencer") { answers = [:] }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
                }
            }
        }
        .padding(.top, 6)
    }

    private func question(_ index: Int) -> some View {
        let question = lesson.questions[index], isRevealed = answers[index] != nil
        // « 読み方 » : la lecture de l'app serait la réponse.
        let isAboutReading = question.asked.rubies.isEmpty && question.asked.text.contains("読み方")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "\(index + 1).").font(Atelier.font(17, weight: .bold)).foregroundStyle(Atelier.textSecondary)
                if isAboutReading, !isRevealed { Text(verbatim: question.asked.text).font(.custom("HiraMinProN-W6", size: 20)).foregroundStyle(Atelier.textPrimary) } else { ruby(question.asked, size: 20, weight: "W6") }
            }
            ForEach(question.choices.indices, id: \.self) { choice in
                StudyChoice(index: choice, answer: question.answer, chosen: answers[index], isRevealed: isRevealed) { answers[index] = choice } label: { ruby(question.choices[choice], size: 19) }
            }
            if isRevealed {
                if !question.explanation.isEmpty { note(question.explanation) }
                let texts = toTranslate(question)
                if !texts.isEmpty { AnswerTranslation(texts: texts) }
            }
        }
    }

    /// Une phrase à trou se traduit remplie ; sinon, la question et ses réponses. « [___]に入る言葉は » : le trou est dans le texte, pas dans la question.
    private func toTranslate(_ question: StudyCatalogue.Lesson.Question) -> [String] {
        let asked = question.asked.text, isInText = lesson.lines.contains { $0.japanese.text.range(of: "[_＿]{2,}", options: .regularExpression) != nil }
        let filled = isInText ? asked : asked.replacingOccurrences(of: "[_＿]{2,}", with: question.choices[question.answer].text, options: .regularExpression)
        return (filled == asked ? [asked] + question.choices.map(\.text) : [filled]).filter { $0.contains(where: JapaneseText.isJapanese) }
    }
}
