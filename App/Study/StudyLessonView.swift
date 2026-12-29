// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import ReviewKit
import StudyKit
import SwiftUI
import YomitanKit

/// Une leçon d'un manuel : la comprendre avec ses vraies phrases, voir ses mots et ses kanjis, puis s'entraîner.
struct StudyLessonView: StudyPage {
    let item: StudyItem
    let lesson: StudyLesson
    let onOpenPage: (_ book: String, _ page: Int) -> Void
    let onAddCard: ((TermResult) -> String?)?

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var grammar = GrammarModel.shared
    @ObservedObject private var words = StudyWords.shared
    @State private var looking: StudyLookup.Word?
    @State private var busy = false
    @State private var message: String?
    @State private var questions: [ExamQuestion] = []
    @State private var score: Int?

    private var tab: LessonTab { library.tabs[item.id] ?? .understand }
    private var book: String { item.book ?? "" }
    /// Le manuel traduit, s'il l'est.
    private func french(_ text: String) -> String? { library.book(book)?.french[text] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: item.title).font(.custom("HiraMinProN-W6", size: 32)).foregroundStyle(Atelier.textPrimary)
                Spacer()
                tag(String(localized: "\(item.level) · leçon \(lesson.number)"))
            }
            Text(verbatim: item.meaning).font(Atelier.font(19)).foregroundStyle(Atelier.textPrimary).padding(.top, 2)
            if item.explained == nil, !item.meaning.isEmpty, french(lesson.meaning) == nil { OnDeviceTranslation(source: item.meaning, from: "en", label: String(localized: "En français")) }
            NewLayoutTabs(items: [(LessonTab.understand, String(localized: "Comprendre")), (.words, String(localized: "Mots et kanjis")), (.practice, String(localized: "S'entraîner"))],
                          selection: Binding(get: { tab }, set: { library.tabs[item.id] = $0; message = nil }))
                .frame(maxWidth: 520).padding(.top, 14)
            switch tab {
            case .understand: understand
            case .words: vocabulary
            case .practice: practice
            }
            if let message { note(message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet(item: $looking, size: .framed) { word in
            StudyLookup(text: word.text, dictionary: dictionary, onAddCard: onAddCard, shelf: BookShelf(app: app, open: onOpenPage))
                .environmentObject(dictionary).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme)
        }
        .onDisappear { grammar.stopTranslation() }
    }

    // MARK: - Comprendre

    @ViewBuilder private var understand: some View {
        let sentences = library.sentences(item), isUnfolded = library.unfolded.contains(item.id), hidden = library.reservedCount(item)
        if !lesson.forms.isEmpty {
            section(String(localized: "Construction")) {
                FlowLayout { ForEach(lesson.forms, id: \.self) { tag(FormTerms.french($0.joined(separator: " + "))) } }
            }
        } else if let point = item.explained { section(String(localized: "Construction")) { tag(point.construction) } }
        if let point = item.explained {
            section(String(localized: "Explication")) { text(point.explanation) }
            if !point.trap.isEmpty { section(String(localized: "Piège")) { text(point.trap) } }
        }
        if !lesson.notes.isEmpty {
            section(String(localized: "Remarques du manuel")) {
                ForEach(Array(lesson.notes.enumerated()), id: \.offset) { text(french($1) ?? $1) }
                // Un exemple en japonais reste en japonais.
                let foreign = lesson.notes.filter { french($0) == nil && $0.range(of: "[A-Za-z]{2}", options: .regularExpression) != nil }
                if !foreign.isEmpty { OnDeviceTranslation(source: foreign.joined(separator: "\n"), from: "en", label: String(localized: "En français")) }
            }
        }
        section(String(localized: "Dans ton manuel · p. \(app.pageLabel(lesson.page, of: book))")) {
            if sentences.isEmpty { note(String(localized: "Aucune phrase sûre pour cette leçon : regarde sa page, ou vérifie ses phrases dans « Ma base ».")) }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(isUnfolded ? sentences : Array(sentences.prefix(2))) { sentence in
                    VStack(alignment: .leading, spacing: 0) {
                        StudySentenceText(text: sentence.ja, mark: sentence.mark, readings: sentence.rubies, size: 22) { looking = .init(text: $0) }
                        if !sentence.translation.isEmpty { Text(verbatim: french(sentence.translation) ?? sentence.translation).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).textSelection(.enabled) }
                        if french(sentence.translation) == nil {
                            OnDeviceTranslation(source: sentence.translation.isEmpty ? sentence.ja : sentence.translation, from: sentence.translation.isEmpty ? "ja" : "en", label: String(localized: "En français"))
                        }
                    }
                }
            }
            HStack(spacing: 18) {
                if sentences.count > 2 {
                    link(isUnfolded ? String(localized: "Voir moins") : String(localized: "Voir les \(sentences.count) phrases")) { library.unfolded.formSymmetricDifference([item.id]) }
                }
                if app.documents.contains(where: { $0.id == book }) {
                    link(String(localized: "Ouvrir la p. \(app.pageLabel(lesson.page, of: book))")) { onOpenPage(book, lesson.page) }
                }
            }
        }
        if hidden > 0 {
            Text(hidden == 1 ? String(localized: "1 phrase de cette leçon est gardée pour l'examen. Elle n'apparaît nulle part dans le cours.")
                             : String(localized: "\(hidden) phrases de cette leçon sont gardées pour l'examen. Elles n'apparaissent nulle part dans le cours."))
                .font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .overlay { RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous).strokeBorder(Atelier.textTertiary, style: StrokeStyle(lineWidth: Atelier.border(1), dash: [4, 4])) }
                .padding(.top, 14)
        }
        if !item.points.isEmpty {
            section(String(localized: "Fiches de l'app")) {
                FlowLayout {
                    ForEach(item.points) { point in chip(point.title, detail(point)) { library.go(to: .point(point.id), from: .item(item.id)) } }
                }
            }
        }
        HStack(spacing: 10) {
            if review.keys.contains(item.cardKey) {
                Label("Déjà en révision", systemImage: "checkmark").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).padding(.trailing, 6)
            } else {
                Button("À réviser") { 
                    let source = library.book(book).map { app.source($0, page: library.sentences(item).first?.page ?? lesson.page) } ?? ""
                    run { try await grammar.addCard(item, source: source, dictionary, review); return nil }
                 }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
            }
            let isKnown = library.isKnown(item, grammar)
            NewLayoutPillButton(icon: isKnown ? "checkmark" : nil, title: String(localized: "Je connais déjà"), active: isKnown) { library.toggleKnown(item, grammar) }
        }
        .padding(.top, 22)
    }

    private func detail(_ point: GrammarPoint) -> String {
        let pages = grammar.pageCounts[point.id] ?? 0
        return [GrammarModel.official[point.id].isEmpty ? "" : String(localized: "explication officielle"), pages > 0 ? String(localized: "\(pages) p. dans tes livres") : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: - Mots et kanjis

    /// Un mot, sa courbe (sa lecture si l'accent est inconnu) et son sens.
    private func line(_ base: String) -> some View {
        let word = words.brief(base), accents = dictionary.downsteps(base, word.reading)
        return Button { library.go(to: .word(base), from: .item(item.id)) } label: {
            HStack(spacing: 16) {
                Text(verbatim: (review.keys.contains(words.key(base, in: review.keys)) ? "✓ " : "") + base).font(.custom("HiraMinProN-W6", size: 22)).foregroundStyle(Atelier.textPrimary)
                    .frame(width: 150, alignment: .leading)
                Group {
                    if accents.isEmpty { Text(verbatim: word.reading == base ? "" : word.reading).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary) } else {
                        PitchView(reading: word.reading, downsteps: accents, step: min(22, 200 / CGFloat(JapaneseText.moraCount(word.reading) + 1)))
                    }
                }
                .frame(width: 200, alignment: .leading)
                Text(verbatim: word.meaning).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6).frame(minHeight: 54).contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(Atelier.hairline).frame(height: 1) }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var vocabulary: some View {
        let list = library.shelf.index[item.level]?.words(ofLesson: item.id) ?? []
        let fresh = list.map(\.base).filter { words.words[$0] != nil && !review.keys.contains(words.key($0, in: review.keys)) }
        let characters = StudyLibrary.characters(list.map(\.base))
        if list.isEmpty {
            note(MorphologyService.shared.mecab == nil ? String(localized: "Pour trouver les mots des leçons, installe l'analyseur japonais (Réglages → IA et texte des pages → Comprendre le japonais → MeCab + UniDic).")
                 : String(localized: "Aucun mot sûr dans cette leçon."))
        } else {
            section(String(localized: "Mots de cette leçon")) {
                VStack(spacing: 0) { ForEach(list) { line($0.base) } }
            }
            section(String(localized: "Kanjis de cette leçon")) {
                FlowLayout { ForEach(characters, id: \.self) { character in chip(String(character), words.kanji[character]?.meaning ?? "") { library.go(to: .kanji(character), from: .item(item.id)) } } }
            }
            HStack(spacing: 14) {
                if !fresh.isEmpty {
                    Button(fresh.count == 1 ? String(localized: "Ajouter le mot nouveau aux révisions") : String(localized: "Ajouter les \(fresh.count) mots nouveaux aux révisions")) {
                        run {
                            let added = try await words.addCards(fresh, from: item.id, app, review)
                            return added == 1 ? String(localized: "1 carte ajoutée.") : String(localized: "\(added) cartes ajoutées.")
                        }
                    }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
                }
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(.top, 22)
            note(String(localized: "✓ : tu l'as déjà en révision."))
        }
    }

    // MARK: - S'entraîner

    @ViewBuilder private var practice: some View {
        if let score {
            section(String(localized: "Résultat")) {
                Text(verbatim: "\(score) / \(questions.count)").font(Atelier.display(44)).foregroundStyle(Atelier.textPrimary)
                text(Double(score) >= 0.8 * Double(questions.count) ? String(localized: "Leçon faite. Tu peux passer à la suivante.") : String(localized: "Relis la leçon, puis recommence : il faut 80 % pour la marquer comme faite."))
            }
            HStack(spacing: 10) {
                Button("Recommencer") { start() }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
                if let next = library.next(item.level, after: item.id, grammar) {
                    NewLayoutPillButton(icon: "arrow.right", title: String(localized: "Leçon suivante : \(next.title)"), selectable: false) { library.go(to: .item(next.id), fresh: true) }
                }
            }
            .padding(.top, 22)
        } else if !questions.isEmpty {
            DrillView(questions: questions) { answers in
                let right = zip(questions, answers).filter { $0.answer == $1 }.count
                score = right
                library.finishPractice(item, right: right, of: questions.count)
            }
            .id(questions.first?.id).padding(.top, 22)
        } else {
            section(String(localized: "Questions rapides")) {
                text(String(localized: "Quelques questions sur cette leçon, corrigées tout de suite. Les phrases gardées pour l'examen n'y sont pas."))
            }
            HStack(spacing: 14) {
                Button("Commencer") { start() }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(.top, 22)
        }
    }

    private func start() {
        run {
            let made = await StudyExams.questions([.form: 2, .order: 1, .word: 1, .reading: 1], lesson: item, dictionary)
            guard !made.isEmpty else { return String(localized: "Pas assez de phrases sûres dans cette leçon pour en faire des questions.") }
            questions = made
            score = nil
            return nil
        }
    }

    /// Une action à la fois ; ce qu'elle renvoie, ou son erreur, s'affiche en bas.
    private func run(_ action: @escaping () async throws -> String?) {
        busy = true
        message = nil
        Task {
            do { message = try await action() } catch { message = String(localized: "Ajout impossible : \(error.localizedDescription)") }
            busy = false
        }
    }
}
