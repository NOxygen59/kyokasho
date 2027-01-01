// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import ReviewKit
import StudyKit
import SwiftUI

/// « Listes » (maquette 2.0, variante B, choisie par NOxygen59 le 01/01/2027) : de grandes cartes par famille, puis la liste seule.
struct StudyListsView: View {
    /// Livrées avec le paquet privé seulement : sans elles, l'onglet n'est pas montré.
    static let bundled = Bundle.main.url(forResource: "listes", withExtension: "sqlite")

    private enum Shelf: String, CaseIterable {
        case jlpt, kanji, themes, speech, grammar, lessons

        var title: String {
            switch self {
            case .jlpt: return String(localized: "JLPT")
            case .kanji: return String(localized: "Kanji et nombres")
            case .themes: return String(localized: "Thèmes")
            case .speech: return String(localized: "Façons de parler")
            case .grammar: return String(localized: "Grammaire")
            case .lessons: return String(localized: "Leçons")
            }
        }
        /// Familles de l'atelier, dans l'ordre de l'écran.
        var sections: [String] {
            switch self {
            case .jlpt: return ["jlpt", "kanji", "gram", "prepa"]
            case .kanji: return ["ecole", "signes"]
            case .themes: return ["domaines", "culture"]
            case .speech: return ["registres", "dialectes"]
            case .grammar: return ["themes", "classes"]
            case .lessons: return ["lecons"]
            }
        }
    }

    let url: URL
    @Binding var level: String
    @Binding var query: String

    @AppStorage("study.lists.group") private var group = Shelf.jlpt
    /// `StudyCatalogue.List.key`, une par ligne.
    @AppStorage("study.lists.pinned") private var pinned = ""
    @State private var catalogue: StudyCatalogue?
    @State private var lists: [StudyCatalogue.List] = []
    @State private var opened: StudyCatalogue.List?
    /// Familles montrées en entier.
    @State private var unfolded: Set<String> = []
    @State private var error: String?

    var body: some View {
        Group {
            if let catalogue, let opened {
                if opened.section == Shelf.lessons.sections[0] {
                    StudyReadyLessons(catalogue: catalogue, list: opened, level: $level, onBack: { self.opened = nil }).id(opened.id)
                } else {
                    StudyListView(catalogue: catalogue, list: opened, isPinned: pins.contains(opened.key), onPin: { pin(opened) }, onBack: { self.opened = nil }).id(opened.id)
                }
            } else { wall }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            let url = url
            do {
                (catalogue, lists) = try await Task.detached(priority: .userInitiated) {
                    let catalogue = try StudyCatalogue(url: url)
                    return (catalogue, try catalogue.lists())
                }.value
            } catch { self.error = String(localized: "Listes illisibles : \(error.localizedDescription)") }
        }
        .onChange(of: query) { if !$0.isEmpty { opened = nil } }
    }

    // MARK: - Grandes cartes

    private var wall: some View {
        VStack(alignment: .leading, spacing: 12) {
            if search.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(Shelf.allCases, id: \.self) { value in StudyListPill(title: value.title, isOn: group == value) { group = value } } }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let error { Text(verbatim: error).foregroundStyle(.red) }
                    if !search.isEmpty { found } else {
                        let favorites = lists.filter { pins.contains($0.key) }
                        if !favorites.isEmpty { title(String(localized: "Mes listes épinglées")); tiles(favorites) }
                        if group == .jlpt { HStack(spacing: 8) { ForEach(GrammarBook.levels, id: \.self) { value in StudyListPill(title: value, isOn: level == value) { level = value } } } }
                        ForEach(group.sections, id: \.self) { family($0) }
                    }
                }
                .padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
            // Une autre famille repart du haut.
            .id(group)
        }
    }

    private var search: String { query.trimmingCharacters(in: .whitespaces) }
    private var pins: [String] { pinned.split(separator: "\n").map(String.init) }
    private func pin(_ list: StudyCatalogue.List) { pinned = (pins.contains(list.key) ? pins.filter { $0 != list.key } : pins + [list.key]).joined(separator: "\n") }

    @ViewBuilder private var found: some View {
        let hits = lists.filter { $0.name.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        title(hits.count < 2 ? String(localized: "\(hits.count) liste trouvée") : String(localized: "\(hits.count) listes trouvées"))
        tiles(hits)
    }

    @ViewBuilder private func family(_ section: String) -> some View {
        let all = lists.filter { $0.section == section && ($0.level.isEmpty || $0.level == level) }, isOpen = unfolded.contains(section)
        if let first = all.first {
            title(first.family)
            tiles(isOpen ? all : Array(all.prefix(12)))
            if all.count > 12 {
                Button { if isOpen { unfolded.remove(section) } else { unfolded.insert(section) } } label: {
                    Text(isOpen ? String(localized: "Montrer moins") : String(localized: "Voir les \(all.count - 12) autres")).font(Atelier.font(16, weight: .semibold))
                        .foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func title(_ value: String) -> some View {
        Text(verbatim: value).font(Atelier.display(20)).foregroundStyle(Atelier.textPrimary).padding(.top, 10)
    }

    private func tiles(_ lists: [StudyCatalogue.List]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
            ForEach(lists) { list in
                Button { clearSearchField { query = "" }; opened = list } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: list.name).font(Atelier.font(17, weight: .semibold)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text(verbatim: list.size).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                    }
                    .padding(14).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading).atelierPanel(radius: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private extension StudyCatalogue.List {
    var size: String {
        if section == "kanji" || section == "ecole" { return String(localized: "\(count) kanji") }
        if section == "gram" || section == "themes" { return String(localized: "\(count) points") }
        if section == "lecons" { return String(localized: "\(count) leçons") }
        return section == "signes" ? "\(count.formatted())" : String(localized: "\(count) mots")
    }
}

struct StudyListPill: View {
    let title: String, isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold)).padding(.horizontal, 16).frame(minHeight: 44)
                .foregroundStyle(isOn ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                .background(isOn ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Met un mot dans les révisions, ou dit qu'il y est.
struct StudyAddButton: View {
    let isAdded: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isAdded ? "checkmark" : "plus").font(Atelier.font(17, weight: .semibold)).frame(width: 44, height: 44)
                .foregroundStyle(isAdded ? Atelier.onAccentInk.opacity(0.85) : Atelier.Tint.japanese)
                .background(isAdded ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(isAdded ? String(localized: "Déjà en révision") : String(localized: "Ajouter aux révisions"))
    }
}

/// Une liste seule : ce qu'elle contient, et de quoi en mettre les mots dans les révisions.
private struct StudyListView: View {
    let catalogue: StudyCatalogue, list: StudyCatalogue.List, isPinned: Bool
    let onPin: () -> Void, onBack: () -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @State private var marks: [StudyCatalogue.Mark] = []
    @State private var shown: [StudyCatalogue.Mark] = []
    @State private var entries: [Int: StudyCatalogue.Entry] = [:]
    @State private var asked: Set<Int> = []
    /// Éléments déjà dans les révisions.
    @State private var inReview: Set<Int> = []
    @State private var isByLevel = false
    @State private var isInBooks = false
    @State private var isLoading = true
    @State private var busy = false
    @State private var error: String?
    @State private var looking: StudyLookup.Word?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            head
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, mark in
                        row(mark).task(id: mark.id) { await load(from: index) }
                        Rectangle().fill(Atelier.hairline).frame(height: 1)
                    }
                }
                .padding(.bottom, 20)
            }
            .id("\(isByLevel)\(isInBooks)")
            .overlay { if isLoading { ProgressView() } else if shown.isEmpty, error == nil { Text("Aucun mot de cette liste n'est dans tes livres.").foregroundStyle(Atelier.textSecondary) } }
        }
        .padding(.horizontal, 24).padding(.top, 14)
        .atelierPanel()
        .task { await open() }
        .onChange(of: isByLevel) { _ in arrange() }
        .onChange(of: isInBooks) { _ in arrange() }
        .appSheet(item: $looking, size: .framed) { word in
            StudyLookup(text: word.text, dictionary: dictionary, onAddCard: nil, shelf: nil)
                .environmentObject(dictionary).environmentObject(review).preferredColorScheme(Theme.current.colorScheme)
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudyBackButton(title: String(localized: "Toutes les listes"), action: onBack)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: list.name).font(Atelier.display(28)).foregroundStyle(Atelier.textPrimary)
                Spacer(minLength: 0)
                StudyListPill(title: isPinned ? String(localized: "Épinglée") : String(localized: "Épingler"), isOn: isPinned, action: onPin)
            }
            Text("\(list.size) · \(inReview.count) dans tes révisions").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
            ProgressView(value: Double(inReview.count), total: Double(max(1, marks.count))).tint(Atelier.Tint.japanese)
            FlowLayout {
                Button("Apprendre les 5 suivants") { learn(Array(shown.lazy.filter { !inReview.contains($0.id) }.prefix(5).map(\.id))) }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy || !shown.contains { !inReview.contains($0.id) })
                if list.level.isEmpty, Set(marks.map(\.level)).count > 1 {
                    StudyListPill(title: String(localized: "Ordre conseillé"), isOn: !isByLevel) { isByLevel = false }
                    StudyListPill(title: String(localized: "Par niveau"), isOn: isByLevel) { isByLevel = true }
                }
                StudyListPill(title: String(localized: "Seulement dans mes livres"), isOn: isInBooks) { isInBooks.toggle() }
            }
            if let error { Text(verbatim: error).font(Atelier.font(14)).foregroundStyle(.red) }
        }
    }

    private func row(_ mark: StudyCatalogue.Mark) -> some View {
        HStack(spacing: 14) {
            FuriganaWord(mark.word, mark.isKanji ? "" : mark.reading, size: 24, within: 230, dictionary).frame(width: 240, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                if let entry = entries[mark.id] {
                    if entry.french.isEmpty, !entry.english.isEmpty { Text("en anglais").font(Atelier.font(12)).foregroundStyle(Atelier.textTertiary) }
                    Text(verbatim: entry.meaning).font(Atelier.font(16)).foregroundStyle(Atelier.textPrimary).lineLimit(3)
                    if mark.isKanji { Text(verbatim: mark.reading).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Une liste « N5 » dit déjà son niveau ; celui du vocabulaire (パチンコ, N1) y ferait croire à une erreur.
            if list.level.isEmpty { Text(verbatim: mark.level).font(Atelier.font(13, weight: .bold)).foregroundStyle(Atelier.textSecondary) }
            let isAdded = inReview.contains(mark.id)
            StudyAddButton(isAdded: isAdded) { learn([mark.id]) }.disabled(busy || isAdded)
        }
        .frame(minHeight: 64).contentShape(Rectangle())
        .onTapGesture { if entries[mark.id]?.isWord == true || mark.isKanji { looking = .init(text: mark.word) } }
    }

    // MARK: - Lecture

    private func open() async {
        let catalogue = catalogue, list = list
        do {
            marks = try await Task.detached(priority: .userInitiated) { try catalogue.marks(list) }.value
            try await check()
        } catch { self.error = String(localized: "Liste illisible : \(error.localizedDescription)") }
        arrange()
        isLoading = false
    }

    private func check() async throws {
        inReview = try await StudyWords.inReview(marks.map { ($0.id, $0.word, $0.reading, $0.isKanji, $0.ownSense) }, review.store)
    }

    private func arrange() {
        var list = marks
        if isInBooks {
            let index = StudyLibrary.shared.shelf.index.values, words = Set(index.flatMap { $0.words.map(\.base) }), kanji = Set(index.flatMap { $0.kanji.map { String($0.character) } })
            list = list.filter { ($0.isKanji ? kanji : words).contains($0.word) }
        }
        if isByLevel {
            // Du plus facile au plus difficile, sans niveau à la fin ; l'ordre conseillé départage.
            let ranks = Dictionary(uniqueKeysWithValues: GrammarBook.levels.enumerated().map { ($0.element, $0.offset) })
            list.sort { (ranks[$0.level] ?? 9, $0.id) < (ranks[$1.level] ?? 9, $1.id) }
        }
        shown = list
    }

    /// Les sens arrivent par cinquante, à mesure qu'on descend.
    private func load(from index: Int) async {
        guard index < shown.count, !asked.contains(shown[index].id) else { return }
        let ids = shown[index..<min(index + 50, shown.count)].map(\.id).filter { !asked.contains($0) }
        asked.formUnion(ids)
        do { _ = try await read(ids) } catch {
            asked.subtract(ids)
            self.error = String(localized: "Liste illisible : \(error.localizedDescription)")
        }
    }

    private func read(_ ids: [Int]) async throws -> [StudyCatalogue.Entry] {
        let catalogue = catalogue, list = list
        var found = try await Task.detached(priority: .userInitiated) { try catalogue.entries(list, ids) }.value
        let french = try await StudyWords.shared.french(found, dictionary)
        for index in found.indices { if let better = french[found[index].id] { found[index].french = better } }
        for entry in found { entries[entry.id] = entry }
        return found
    }

    private func learn(_ ids: [Int]) {
        busy = true
        error = nil
        Task {
            do {
                try await StudyWords.shared.addCards(try await read(ids), app, review)
                try await check()
            } catch { self.error = String(localized: "Ajout impossible : \(error.localizedDescription)") }
            busy = false
        }
    }
}
