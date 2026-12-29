// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import ReviewKit
import StudyKit
import SwiftUI

/// Un mot des leçons, ou un kanji : ce qu'il veut dire, et tout ce qui y mène.
struct StudyWordView: StudyPage {
    enum Subject: Hashable { case word(String), kanji(Character) }
    let subject: Subject
    let onOpenPage: (_ book: String, _ page: Int) -> Void
    let onAddCard: ((TermResult) -> String?)?

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var words = StudyWords.shared
    @State private var looking: StudyLookup.Word?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch subject {
            case .word(let base): word(base)
            case .kanji(let character): kanji(character)
            }
            if let error { note(error) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet(item: $looking, size: .framed) { word in
            StudyLookup(text: word.text, dictionary: dictionary, onAddCard: onAddCard, shelf: BookShelf(app: app, open: onOpenPage))
                .environmentObject(dictionary).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme)
        }
    }

    // MARK: - Mot

    @ViewBuilder private func word(_ base: String) -> some View {
        let place = library.word(base), known = words.words[base], reading = known?.reading ?? place?.reading ?? ""
        let meaning = known?.meaning ?? place?.meaning ?? "", accents = dictionary.downsteps(base, reading)
        if accents.isEmpty { head(base, size: 54, reading == base ? "" : reading, meaning) } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 28) { intonation(base, reading, meaning, accents, isBeside: true) }
                VStack(alignment: .leading, spacing: 14) { intonation(base, reading, meaning, accents, isBeside: false) }
            }
        }
        let characters = StudyLibrary.characters([base])
        if !characters.isEmpty {
            section(String(localized: "Ses kanjis")) {
                FlowLayout { ForEach(characters, id: \.self) { character in chip(String(character), words.kanji[character]?.meaning ?? "") { library.go(to: .kanji(character)) } } }
            }
        }
        let sentences = library.sentences(with: base, limit: 3)
        if !sentences.isEmpty {
            section(String(localized: "Dans tes manuels")) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(sentences.enumerated()), id: \.offset) { _, found in
                        VStack(alignment: .leading, spacing: 0) {
                            StudySentenceText(text: found.sentence.ja, mark: found.mark, readings: found.sentence.rubies) { looking = .init(text: $0) }
                            Text(verbatim: found.book.inFrench(found.sentence.translation)).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).textSelection(.enabled)
                            if app.documents.contains(where: { $0.id == found.book.id }) {
                                link(app.source(found.book, page: found.sentence.page)) { onOpenPage(found.book.id, found.sentence.page) }
                            } else { note(app.source(found.book, page: found.sentence.page)) }
                        }
                    }
                }
            }
        }
        lessons(place?.lessons ?? [])
        HStack(spacing: 14) {
            add(words.key(base, in: review.keys), isPossible: known != nil) { _ = try await words.addCards([base], from: nil, app, review) }
            link(String(localized: "Fiche complète du dictionnaire")) { looking = .init(text: base) }
        }
        .padding(.top, 22)
    }

    // MARK: - Kanji

    @ViewBuilder private func kanji(_ character: Character) -> some View {
        let place = library.kanji(character), known = words.kanji[character]
        head(String(character), size: 78, [known?.on, known?.kun].compactMap { $0?.joined(separator: "・") }.filter { !$0.isEmpty }.joined(separator: "　／　"), known?.meaning ?? "")
        section(String(localized: "Dans les mots de tes manuels")) {
            FlowLayout { ForEach((place?.words ?? []).prefix(40), id: \.self) { base in chip(base, words.short(base)) { library.go(to: .word(base)) } } }
        }
        lessons(place?.lessons ?? [])
        HStack(spacing: 14) {
            add(words.key(character), isPossible: known != nil) { try await words.addCard(character, app, review) }
            link(String(localized: "Fiche complète du dictionnaire")) { looking = .init(text: String(character)) }
        }
        .padding(.top, 22)
    }

    // MARK: - Morceaux

    /// Le mot, sa courbe, puis son sens et la courbe en mots.
    @ViewBuilder private func intonation(_ base: String, _ reading: String, _ meaning: String, _ accents: [Int], isBeside: Bool) -> some View {
        Text(verbatim: base).font(.custom("HiraMinProN-W6", size: 48)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled).fixedSize(horizontal: isBeside, vertical: true)
        PitchView(reading: reading, downsteps: accents, step: 34)
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: meaning).font(Atelier.font(20)).foregroundStyle(Atelier.textPrimary)
            Text(verbatim: PitchView.explanation(reading, accents)).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
        }
        .frame(idealWidth: 260, maxWidth: .infinity, alignment: .leading) // sans largeur idéale, la phrase entière ne tiendrait jamais à côté
    }

    private func head(_ title: String, size: CGFloat, _ reading: String, _ meaning: String) -> some View {
        VStack(spacing: 6) {
            Text(verbatim: reading).font(.custom("HiraMinProN-W3", size: 19)).foregroundStyle(Atelier.textSecondary)
            Text(verbatim: title).font(.custom("HiraMinProN-W6", size: size)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled)
            Text(verbatim: meaning).font(Atelier.font(20)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func lessons(_ items: [StudyItem]) -> some View {
        if !items.isEmpty {
            section(String(localized: "Leçons où tu le croises")) {
                FlowLayout { ForEach(items.prefix(24)) { item in chip(item.title, item.level) { library.go(to: .item(item.id)) } } }
            }
            if items.count > 24 { note(String(localized: "et \(items.count - 24) autres leçons")) }
        }
    }

    @ViewBuilder private func add(_ key: String, isPossible: Bool, _ action: @escaping () async throws -> Void) -> some View {
        if review.keys.contains(key) {
            Label("Déjà en révision", systemImage: "checkmark").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44)
        } else if isPossible {
            Button("À réviser") {
                busy = true
                error = nil
                Task {
                    do { try await action() } catch { self.error = String(localized: "Ajout impossible : \(error.localizedDescription)") }
                    busy = false
                }
            }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
        } else { note(String(localized: "Absent de tes dictionnaires.")) }
    }
}
