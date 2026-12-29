// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import ReviewKit
import StudyKit
import SwiftUI

/// L'examen en cours. Chaque réponse est gardée aussitôt ; le minuteur ne compte que le temps passé à l'écran.
struct ExamRunView: View {
    @State var attempt: ExamAttempt
    @ObservedObject private var library = StudyLibrary.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var index = 0
    @State private var leaving = false
    @State private var submitting = false
    @State private var failed = false
    /// Sortie refusée : les réponses n'ont pas pu être gardées.
    @State private var unkept = false
    /// « Quitter » attend que les réponses soient enregistrées.
    @State private var isGoing = false
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var left: Int? { attempt.limit.map { max(0, $0 - attempt.spent) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                NewLayoutRoundButton(icon: "xmark", label: String(localized: "Quitter")) { leaving = true }
                Text(verbatim: attempt.level + " · " + String(localized: "Examen blanc")).font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary)
                Spacer()
                if library.isDraftUnsaved {
                    NewLayoutPillButton(icon: "exclamationmark.triangle", title: String(localized: "Réponses non enregistrées"), selectable: false) { if !library.keep(attempt) { unkept = true } }
                }
                if let left {
                    Label(String(format: "%d:%02d", left / 60, left % 60), systemImage: "timer").font(Atelier.font(18, weight: .semibold).monospacedDigit())
                        .foregroundStyle(left < 60 ? Atelier.Tint.japanese : Atelier.textPrimary)
                }
                Button("Rendre ma copie") { if attempt.answered < attempt.questions.count { submitting = true } else { submit() } }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
            }
            HStack(alignment: .top, spacing: Atelier.gap) {
                question
                sheet.frame(width: 270)
            }
        }
        .onAppear { index = attempt.answers.firstIndex(where: { $0 == nil }) ?? 0 }
        .onReceive(clock) { _ in
            guard scenePhase == .active, !failed else { return }
            attempt.spent += 1
            // L'app peut être arrêtée sans prévenir : au pire, quinze secondes de rab.
            if attempt.spent % 15 == 0 { library.keep(attempt) }
            if left == 0 { submit() }
        }
        .onChange(of: scenePhase) { if $0 != .active { library.keep(attempt) } }
        // Des alertes, pas des menus de confirmation : posés sur tout l'écran d'un iPad, ceux-ci s'ouvrent sous le bord.
        .appAlert("Quitter l'examen ?", isPresented: $leaving) {
            Button("Continuer", role: .cancel) {}
            Button("Garder et reprendre plus tard", action: leave)
            Button("Abandonner cet examen", role: .destructive) { library.keep(nil) }
        }
        .appAlert("Réponses non enregistrées", isPresented: $unkept) {
            Button("Continuer l'examen", role: .cancel) { isGoing = false }
            Button("Réessayer", action: keep)
        } message: { Text("Libère un peu de place sur l'iPad, puis réessaie. Tes réponses sont encore là.") }
        .appAlert("Rendre ta copie ?", isPresented: $submitting) {
            Button("Continuer", role: .cancel) {}
            Button("Rendre ma copie", action: submit)
        } message: { Text("Il reste \(attempt.questions.count - attempt.answered) question(s) sans réponse : elles compteront comme fausses.") }
        .appAlert("Copie non enregistrée", isPresented: $failed) {
            Button("Réessayer") { submit() }
        } message: { Text("Libère un peu de place sur l'iPad, puis réessaie. Tes réponses sont encore là.") }
    }

    private var question: some View {
        VStack(spacing: 0) {
            ScrollView {
                ExamQuestionView(question: attempt.questions[index], chosen: attempt.answers[index]) { choice in
                    attempt.answers[index] = attempt.answers[index] == choice ? nil : choice
                    library.keep(attempt)
                }
                .padding(24)
            }
            .id(index)
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            HStack(spacing: 10) {
                NewLayoutPillButton(icon: "chevron.left", title: String(localized: "Précédente"), selectable: false) { index -= 1 }.disabled(index == 0).opacity(index == 0 ? 0.4 : 1)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Spacer()
                let isFlagged = attempt.flagged.contains(index)
                NewLayoutPillButton(icon: isFlagged ? "flag.fill" : "flag", title: String(localized: "Marquer à revoir"), active: isFlagged) {
                    attempt.flagged.formSymmetricDifference([index])
                    library.keep(attempt)
                }
                Spacer()
                let isLast = index + 1 == attempt.questions.count
                NewLayoutPillButton(icon: "chevron.right", title: String(localized: "Suivante"), selectable: false) { index += 1 }.disabled(isLast).opacity(isLast ? 0.4 : 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .padding(14)
        }
        .atelierPanel()
    }

    /// La feuille de réponses : une bulle par question, à toucher pour y aller.
    private var sheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "解答用紙").font(.custom("HiraMinProN-W6", size: 20)).foregroundStyle(Atelier.textPrimary)
                Spacer()
                Text("\(attempt.answered) sur \(attempt.questions.count)").font(Atelier.font(14).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(attempt.questions.indices, id: \.self) { row in
                        if row == 0 || attempt.questions[row - 1].part != attempt.questions[row].part {
                            Text(verbatim: attempt.questions[row].part.japanese).font(.custom("HiraMinProN-W6", size: 13)).foregroundStyle(Atelier.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        }
                        Button { index = row } label: { line(row) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16).atelierPanel()
    }

    private func line(_ row: Int) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(row + 1)").font(Atelier.font(14, weight: row == index ? .bold : .regular).monospacedDigit()).foregroundStyle(Atelier.textPrimary).frame(width: 26, alignment: .trailing)
            ForEach(0..<4, id: \.self) { choice in
                let isOn = attempt.answers[row] == choice
                Text(verbatim: "\(choice + 1)").font(Atelier.font(12)).foregroundStyle(isOn ? Atelier.onAccentInk.opacity(0.85) : Atelier.textTertiary)
                    .frame(width: 26, height: 26).background { Circle().fill(isOn ? Atelier.Tint.japanese : .clear) }.overlay { Circle().strokeBorder(isOn ? .clear : Atelier.textTertiary, lineWidth: Atelier.border(1)) }
            }
            Spacer(minLength: 0)
            if attempt.flagged.contains(row) { Image(systemName: "flag.fill").font(Atelier.font(12)).foregroundStyle(Atelier.Tint.annotate).accessibilityLabel("À revoir") }
        }
        .padding(.horizontal, 6).frame(minHeight: 40)
        .background(row == index ? Atelier.surfaceHigh : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(8), style: .continuous)).contentShape(Rectangle())
    }

    private func leave() {
        isGoing = true
        keep()
    }

    private func keep() {
        guard library.keep(attempt) else {
            // Une alerte qui se ferme ne peut pas se rouvrir dans le même geste.
            DispatchQueue.main.async { unkept = true }
            return
        }
        if isGoing { library.screen = .study }
    }

    /// Le brouillon ne s'en va qu'une fois la copie enregistrée.
    private func submit() {
        guard attempt.finished == nil || failed else { return }
        var done = attempt
        done.finished = Date()
        guard library.save(done) else {
            library.keep(attempt)
            DispatchQueue.main.async { failed = true }
            return
        }
        attempt = done
        library.shownAttempt = done.id
        library.keep(nil)
    }
}

// MARK: - Résultat

struct ExamResultView: StudyPage {
    let attempt: ExamAttempt
    let onOpenPage: (_ book: String, _ page: Int) -> Void
    let onRedo: ([ExamQuestion]) -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var words = StudyWords.shared
    @State private var busy = false
    @State private var message: String?

    private var wrong: [Int] { attempt.questions.indices.filter { !attempt.isRight($0) } }
    /// Leçons des erreurs, une fois chacune, qui n'ont pas encore leur carte.
    private var toReview: [StudyItem] {
        var seen: Set<String> = []
        return wrong.compactMap { item(attempt.questions[$0]) }.filter { seen.insert($0.cardKey).inserted && !review.keys.contains($0.cardKey) }
    }
    /// Pour les phrases d'un livre de mots, c'est le mot qui se révise.
    private var wordsToReview: [String] {
        var seen: Set<String> = []
        return wrong.compactMap { entry(attempt.questions[$0])?.base }.filter { seen.insert($0).inserted && words.words[$0] != nil && !review.keys.contains(words.key($0, in: review.keys)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                NewLayoutRoundButton(icon: "chevron.left", label: String(localized: "Revenir au choix de l'examen")) { library.shownAttempt = nil }
                Text(verbatim: attempt.level + " · " + String(localized: "Résultat")).font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary)
            }
            HStack(alignment: .top, spacing: Atelier.gap) {
                ScrollView { summary.padding(22) }.frame(width: 330).atelierPanel()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text(wrong.isEmpty ? String(localized: "Tout est juste.") : String(localized: "À revoir · \(wrong.count)")).font(Atelier.display(20)).foregroundStyle(Atelier.textPrimary)
                        ForEach(wrong, id: \.self, content: mistake)
                    }
                    .padding(22).frame(maxWidth: .infinity, alignment: .leading)
                }
                .atelierPanel()
            }
        }
    }

    private var summary: some View {
        let share = Double(attempt.right) / Double(attempt.questions.count)
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "\(attempt.right) / \(attempt.questions.count)").font(Atelier.font(52, weight: .bold).monospacedDigit()).foregroundStyle(Atelier.textPrimary)
            Text(verbatim: share.formatted(.percent.precision(.fractionLength(0)))).font(Atelier.font(19)).foregroundStyle(Atelier.textSecondary)
            if attempt.mode == .exam, attempt.spent > 0 { note(String(localized: "Temps passé : \(max(1, attempt.spent / 60)) min")) }
            ForEach(attempt.byPart, id: \.part) { part in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(verbatim: part.part.japanese).font(.custom("HiraMinProN-W6", size: 16))
                        Spacer()
                        Text(verbatim: "\(part.right) / \(part.total)").font(Atelier.font(14).monospacedDigit())
                    }
                    .foregroundStyle(Atelier.textPrimary)
                    GeometryReader { geo in
                        Capsule().fill(Atelier.surfaceHigh).overlay(alignment: .leading) { Capsule().fill(Atelier.Tint.japanese).frame(width: geo.size.width * CGFloat(part.right) / CGFloat(part.total)) }
                    }
                    .frame(height: 8)
                }
                .padding(.top, 16)
            }
            note(String(localized: "N'est pas une note officielle du JLPT."))
            VStack(alignment: .leading, spacing: 10) {
                let again = wrong.map { attempt.questions[$0] }.filter { !library.isRejected($0.sentence) }
                if !again.isEmpty { Button("Refaire mes erreurs") { library.shownAttempt = nil; onRedo(again) }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)) }
                let lessons = toReview, bases = wordsToReview
                if !lessons.isEmpty || !bases.isEmpty {
                    NewLayoutPillButton(icon: "rectangle.stack.badge.plus", title: String(localized: "Mettre en révision · \(lessons.count + bases.count)"), selectable: false) { add(lessons, bases) }.disabled(busy)
                }
            }
            .padding(.top, 22)
            if let message { note(message) }
        }
    }

    private func item(_ question: ExamQuestion) -> StudyItem? {
        let sentence = question.sentence
        return library.item(sentence.book.map { StudyIndex.key(book: $0, lesson: sentence.lesson) } ?? "fiche/\(sentence.lesson)")
    }

    private func entry(_ question: ExamQuestion) -> StudyEntry? {
        question.sentence.book.flatMap(library.book)?.entries.first { question.sentence.key.hasSuffix("/" + $0.sentence) }
    }

    private func mistake(_ index: Int) -> some View {
        let question = attempt.questions[index], sentence = question.sentence, item = item(question), entry = entry(question)
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "\(index + 1) · \(question.part.japanese)").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
            question.solved(Atelier.Tint.japanese).font(.custom("HiraMinProN-W6", size: 21)).lineSpacing(8).foregroundStyle(Atelier.textPrimary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !sentence.translation.isEmpty { Text(verbatim: sentence.translation).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary) }
            HStack(spacing: 16) {
                Label(question.choices[question.answer], systemImage: "checkmark").foregroundStyle(Atelier.textPrimary)
                if let chosen = attempt.answers[index] { Label(question.choices[chosen], systemImage: "xmark").foregroundStyle(Atelier.Tint.japanese) } else { Text("sans réponse").foregroundStyle(Atelier.textSecondary) }
            }
            .font(.custom("HiraMinProN-W6", size: 17))
            HStack(spacing: 18) {
                if let item { link(String(localized: "Leçon \(item.title)")) { library.go(to: .item(item.id), fresh: true) } }
                else if let entry { link(String(localized: "Mot \(entry.word)")) { library.go(to: .word(entry.base), fresh: true) } }
                else if sentence.book == nil { link(String(localized: "Fiche \(sentence.title)")) { library.go(to: .point(sentence.lesson), fresh: true) } }
                if let book = sentence.book, let page = sentence.page, app.documents.contains(where: { $0.id == book }) {
                    link(String(localized: "Ouvrir la p. \(app.pageLabel(page, of: book))")) { onOpenPage(book, page) }
                }
                if attempt.answers[index] != nil, question.part != .order { link(String(localized: "Ma réponse marchait aussi")) { accept(index) } }
            }
            Rectangle().fill(Atelier.hairline).frame(height: 1)
        }
        .padding(.top, 16)
    }

    /// Compte juste, et cette réponse ne sera plus proposée face à la bonne.
    private func accept(_ index: Int) {
        var changed = attempt
        changed.accepted.insert(index)
        message = library.save(changed) ? nil : String(localized: "Ce choix n'a pas pu être enregistré. Libère un peu de place, puis réessaie.")
    }

    private func add(_ lessons: [StudyItem], _ bases: [String]) {
        busy = true
        message = nil
        Task {
            do {
                for item in lessons {
                    let source = item.book.flatMap(library.book).map { app.source($0, page: library.sentences(item).first?.page ?? item.lesson?.page ?? 0) } ?? ""
                    try await GrammarModel.shared.addCard(item, source: source, dictionary, review)
                }
                if !bases.isEmpty { _ = try await words.addCards(bases, from: nil, app, review) }
                message = String(localized: "Cartes ajoutées à tes révisions.")
            } catch { message = String(localized: "Ajout impossible : \(error.localizedDescription)") }
            busy = false
        }
    }
}
