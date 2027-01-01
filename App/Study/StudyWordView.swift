// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import ReviewKit
import StudyKit
import SwiftUI
import YomitanKit

/// Un mot des leçons, ou un kanji : ce qu'il veut dire, et tout ce qui y mène.
struct StudyWordView: StudyPage {
    /// `listed` : l'élément d'une liste toute faite, avec le sens de cette liste.
    enum Subject: Hashable { case word(String), kanji(Character), listed(StudyCatalogue.Entry) }
    let subject: Subject
    let onOpenPage: (_ book: String, _ page: Int) -> Void
    let onAddCard: ((TermResult) -> String?)?

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var words = StudyWords.shared
    @AppStorage("study.writing") private var writing = WritingPlace.folded
    @State private var looking: StudyLookup.Word?
    @State private var busy = false
    /// L'élément d'une liste a déjà sa carte.
    @State private var isAdded = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch subject {
            case .word(let base): word(base)
            case .kanji(let character): kanji(character)
            case .listed(let entry): if entry.isKanji, let character = entry.word.first { kanji(character, entry) } else { word(entry.word, entry) }
            }
            if let error { note(error) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Une liste amène des kanjis que ses manuels n'ont pas.
        .task(id: words.loaded) {
            switch subject {
            case .word(let base): await words.complete(StudyLibrary.characters([base]), dictionary)
            case .kanji(let character): await words.complete([character], dictionary); review.loadKeys([words.key(character)])
            case .listed(let entry): await words.complete(StudyLibrary.characters([entry.word]), dictionary); await check(entry)
            }
        }
        .appSheet(item: $looking, size: .framed) { word in
            StudyLookup(text: word.text, dictionary: dictionary, onAddCard: onAddCard, shelf: BookShelf(app: app, open: onOpenPage))
                .environmentObject(dictionary).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme)
        }
    }

    // MARK: - Mot

    @ViewBuilder private func word(_ base: String, _ entry: StudyCatalogue.Entry? = nil) -> some View {
        let place = library.word(base), known = words.words[base], reading = entry?.reading ?? known?.reading ?? place?.reading ?? ""
        let meaning = entry?.meaning ?? known?.meaning ?? place?.meaning ?? "", accents = dictionary.downsteps(base, reading)
        writable {
            FuriganaWord(base, reading, size: 54, within: writing == .corner ? 340 : 480, dictionary, showsParticle: true)
                .appContextMenu { Button { UIPasteboard.general.string = base } label: { Label("Copier", systemImage: "doc.on.doc") } }
            inEnglish(entry)
            Text(verbatim: meaning).font(Atelier.font(20)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center)
            if !accents.isEmpty { Text(verbatim: intonation(reading.isEmpty ? base : reading, accents[0])).font(Atelier.font(13)).foregroundStyle(Atelier.textTertiary).multilineTextAlignment(.center) }
            if accents.count > 1 {
                HStack(alignment: .lastTextBaseline, spacing: 16) {
                    Text("Se dit aussi").font(Atelier.font(13)).foregroundStyle(Atelier.textTertiary)
                    ForEach(accents.dropFirst(), id: \.self) { FuriganaWord(expression: base, segments: JapaneseText.distributeFurigana(base, reading), size: 19, font: "HiraMinProN-W6", accent: $0, showsParticle: true) }
                }
            }
        }
        let characters = StudyLibrary.characters([base])
        if !characters.isEmpty {
            section(String(localized: "Ses kanjis")) {
                FlowLayout { ForEach(characters, id: \.self) { character in chip(String(character), words.kanji[character]?.meaning ?? "") { library.go(to: .kanji(character)) } } }
            }
        }
        // Une phrase du manuel montrerait le sens courant, pas celui de la liste.
        let sentences = entry?.hasOwnSense == true ? [] : library.sentences(with: base, limit: 3)
        if !sentences.isEmpty {
            section(String(localized: "Dans tes manuels")) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(sentences.enumerated()), id: \.offset) { _, found in
                        VStack(alignment: .leading, spacing: 0) {
                            StudySentenceText(text: found.sentence.ja, mark: found.mark, readings: found.sentence.rubies) { looking = .init(text: $0) }
                            Text(verbatim: found.book.inFrench(found.sentence.translation)).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).textSelection(.enabled)
                            if app.canOpen(found.sentence.page, of: found.book.id) {
                                link(app.source(found.book, page: found.sentence.page)) { onOpenPage(found.book.id, found.sentence.page) }
                            } else { note(app.source(found.book, page: found.sentence.page)) }
                        }
                    }
                }
            }
        }
        lessons(place?.lessons ?? [])
        HStack(spacing: 14) {
            if let entry { add(entry) } else {
                add(review.keys.contains(words.key(base, in: review.keys)), isPossible: known != nil) { _ = try await words.addCards([base], from: nil, app, review) }
            }
            if entry?.isWord != false { link(String(localized: "Fiche complète du dictionnaire")) { looking = .init(text: base) } }
            else if let point = GrammarBook.shared.named(in: base).first { link(String(localized: "Fiche de grammaire")) { library.go(to: .point(point.id)) } }
        }
        .padding(.top, 22)
    }

    // MARK: - Kanji

    @ViewBuilder private func kanji(_ character: Character, _ entry: StudyCatalogue.Entry? = nil) -> some View {
        let place = library.kanji(character), known = words.kanji[character]
        head(String(character), size: 78, [known?.on, known?.kun].compactMap { $0?.joined(separator: "・") }.filter { !$0.isEmpty }.joined(separator: "　／　"), entry?.meaning ?? known?.meaning ?? "")
        if let place, !place.words.isEmpty {
            section(String(localized: "Dans les mots de tes manuels")) {
                FlowLayout { ForEach(place.words.prefix(40), id: \.self) { base in chip(base, words.brief(base).meaning, reading: words.reading(base)) { library.go(to: .word(base)) } } }
            }
        }
        lessons(place?.lessons ?? [])
        HStack(spacing: 14) {
            if let entry { add(entry) } else {
                add(review.keys.contains(words.key(character)), isPossible: known != nil) { try await words.addCard(character, app, review) }
            }
            link(String(localized: "Fiche complète du dictionnaire")) { looking = .init(text: String(character)) }
        }
        .padding(.top, 22)
    }

    // MARK: - Morceaux

    /// L'accent en mots, puis comment le lire.
    private func intonation(_ reading: String, _ downstep: Int) -> String {
        let morae = JapaneseText.morae(reading), shape: String
        guard let start = morae.first, downstep <= morae.count else { return "" }
        switch downstep {
        case 0: shape = String(localized: "Commence bas, monte et reste haut, même sur la particule.")
        case 1: shape = String(localized: "« \(start) » haut, puis ça descend.")
        case morae.count: shape = String(localized: "Monte après « \(start) », puis redescend sur la particule.")
        default: shape = String(localized: "Monte après « \(start) », puis redescend après « \(morae[downstep - 1]) ».")
        }
        return shape + " " + String(localized: "Accent de Tokyo. Le petit が montre la voix juste après le mot.")
    }

    private func head(_ title: String, size: CGFloat, _ reading: String, _ meaning: String) -> some View {
        writable {
            Text(verbatim: reading).font(.custom("HiraMinProN-W3", size: 19)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center)
            Text(verbatim: title).font(.custom("HiraMinProN-W6", size: size)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled)
            Text(verbatim: meaning).font(Atelier.font(20)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center)
        }
    }

    /// Le haut de la page et la zone pour écrire, côte à côte : elle ne cache rien.
    @ViewBuilder private func writable<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let head = VStack(spacing: 6, content: content).frame(maxWidth: .infinity), corner = WritingCorner(place: $writing, page: "\(subject)", fingerDraws: app.drawWithFinger)
        if writing == .corner { HStack(alignment: .top, spacing: 12) { corner; head } } else {
            head.padding(.horizontal, WritingPlace.buttonSize + 12).overlay(alignment: .topLeading) { corner }
        }
    }

    @ViewBuilder private func lessons(_ items: [StudyItem]) -> some View {
        if !items.isEmpty {
            section(String(localized: "Leçons où tu le croises")) {
                FlowLayout { ForEach(items.prefix(24)) { item in chip(item.title, item.level, reading: item.lesson?.reading ?? "") { library.go(to: .item(item.id)) } } }
            }
            if items.count > 24 { note(String(localized: "et \(items.count - 24) autres leçons")) }
        }
    }

    /// Une liste n'a parfois que l'anglais.
    @ViewBuilder private func inEnglish(_ entry: StudyCatalogue.Entry?) -> some View {
        if let entry, entry.french.isEmpty, !entry.english.isEmpty { Text("en anglais").font(Atelier.font(13)).foregroundStyle(Atelier.textTertiary) }
    }

    private func check(_ entry: StudyCatalogue.Entry) async {
        do { isAdded = try await StudyKeys.all(review.store).contains(entry.mark) } catch { self.error = String(localized: "Liste illisible : \(error.localizedDescription)") }
    }

    private func add(_ entry: StudyCatalogue.Entry) -> some View {
        add(isAdded, isPossible: true) {
            try await words.addCards([entry], app, review)
            await check(entry)
        }
    }

    @ViewBuilder private func add(_ isAdded: Bool, isPossible: Bool, _ action: @escaping () async throws -> Void) -> some View {
        if isAdded {
            Label("Déjà en révision", systemImage: "checkmark").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44)
        } else if isPossible {
            Button("À réviser") {
                busy = true
                error = nil
                Task {
                    do {
                        try await action()
                        StudyCourses.shared.cardAdded()
                    } catch { self.error = String(localized: "Ajout impossible : \(error.localizedDescription)") }
                    busy = false
                }
            }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
        } else { note(String(localized: "Absent de tes dictionnaires.")) }
    }
}
