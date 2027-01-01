// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import StudyKit
import SwiftUI

/// « Voir toute la liste » : ses mots, où il en est dans chacun, et le bouton pour apprendre les suivants. La fiche s'ouvre à droite.
struct StudyCourseList: View {
    private enum Order: Hashable { case list, level, kana }

    let course: StudyCourse
    /// Ceux que la liste montre, dans leur ordre.
    let onLearn: ([StudyCatalogue.Mark]) -> Void

    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var words = StudyWords.shared
    @ObservedObject private var courses = StudyCourses.shared
    @State private var marks: [StudyCatalogue.Mark] = []
    @State private var shown: [StudyCatalogue.Mark] = []
    @State private var states: [Int: StudyCards.State] = [:]
    @State private var entries: [Int: StudyCatalogue.Entry] = [:]
    @State private var asked: Set<Int> = []
    /// Ce que `marks` et `entries` ont lu : les mots de ses manuels arrivent après l'ouverture.
    @State private var read = ""
    /// `nil` : tous.
    @State private var only: StudyCards.State?
    @State private var order = Order.list
    @State private var isInBooks = false
    @State private var isLoading = true
    @State private var error: String?

    private var isManual: Bool { if case .manuals = course.source { return true } else { return false } }
    private var isFiltered: Bool { only != nil || order != .list || isInBooks }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: course.door.counted(shown.count)).font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                Spacer(minLength: 6)
                filters
            }
            .padding(.leading, 18).padding(.trailing, 10).padding(.top, 6)
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            if let error { Text(verbatim: error).font(Atelier.font(14)).foregroundStyle(.red).padding(12) }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, mark in row(mark).task(id: "\(mark.id)|\(read)") { await load(from: index) } }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
                .overlay { if isLoading { ProgressView() } else if shown.isEmpty, error == nil { Text("Aucune fiche ne correspond.").foregroundStyle(Atelier.textSecondary) } }
                .task(id: "\(courses.added)|\(review.keys.count)|\(words.loaded)|\(library.shelf.revision)") {
                    await open()
                    await begin(scroll)
                }
                // Un autre choix repart du haut de la liste.
                .onChange(of: [AnyHashable(only), AnyHashable(order), AnyHashable(isInBooks)]) { _ in
                    arrange()
                    if let first = shown.first { scroll.scrollTo(first.id, anchor: .top) }
                }
            }
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            Button { onLearn(shown) } label: {
                Text(verbatim: course.door.learn(min(StudyCourses.batch, shown.filter { states[$0.id] == .new }.count))).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(shown.isEmpty).opacity(shown.isEmpty ? 0.5 : 1).padding(12)
        }
        .atelierPanel()
    }

    private var filters: some View {
        Menu {
            Picker("État", selection: $only) {
                Text("Tout").tag(StudyCards.State?.none)
                Text("À apprendre").tag(StudyCards.State?.some(.new))
                Text("En cours").tag(StudyCards.State?.some(.started))
                Text("Appris").tag(StudyCards.State?.some(.learned))
            }
            Picker("Ordre", selection: $order) {
                Text("Ordre conseillé").tag(Order.list)
                if Set(marks.map(\.level)).count > 1 { Text("Par niveau").tag(Order.level) }
                if course.door != .kanji { Text(verbatim: "あいうえお").tag(Order.kana) }
            }
            if case .ready = course.source, course.door != .grammar { Toggle("Seulement dans mes livres", isOn: $isInBooks) }
        } label: {
            Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle").font(Atelier.font(20))
                .foregroundStyle(isFiltered ? Atelier.Tint.japanese : Atelier.textSecondary).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Filtrer et trier")
    }

    private func row(_ mark: StudyCatalogue.Mark) -> some View {
        let entry = entries[mark.id], isOn = entry.map { library.path.first == course.place($0) } == true
        return Button { if let entry { library.go(to: course.place(entry), fresh: true) } } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    FuriganaWord(mark.word, mark.isKanji ? "" : mark.reading, size: 18, within: 200, dictionary)
                    if let entry { Text(verbatim: entry.meaning).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    switch states[mark.id] {
                    case .learned: Text("Appris").font(Atelier.font(13, weight: .bold)).foregroundStyle(Atelier.Tint.japanese)
                    case .started: Text("En cours").font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
                    case .new, nil: EmptyView()
                    }
                    // Une liste « N5 » dit déjà son niveau ; celui du vocabulaire (パチンコ, N1) y ferait croire à une erreur.
                    if course.level.isEmpty, !mark.level.isEmpty { Text(verbatim: mark.level).font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary) }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(isOn ? Atelier.Tint.japanese.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Lecture

    private func open() async {
        do {
            if marks.isEmpty || isManual && read != words.loaded {
                marks = try await courses.marks(course)
                (entries, asked, read) = ([:], [], words.loaded)
            }
            states = courses.states(marks, course, try await StudyCards.read(review.store))
            error = nil
        } catch is CancellationError { return } catch { self.error = String(localized: "Liste illisible : \(error.localizedDescription)") }
        arrange()
        isLoading = false
    }

    /// À l'ouverture, la fiche du prochain à apprendre.
    private func begin(_ scroll: ScrollViewProxy) async {
        guard library.path.isEmpty, let index = shown.firstIndex(where: { states[$0.id] == .new }) ?? shown.indices.first else { return }
        let mark = shown[index]
        await load(from: index)
        guard !Task.isCancelled, library.path.isEmpty, let entry = entries[mark.id] else { return }
        // Montrée d'office, une leçon ne compte pas comme ouverte.
        library.path = [course.place(entry)]
        if index > 0 { scroll.scrollTo(mark.id, anchor: .center) }
    }

    private func arrange() {
        var list = marks
        if let only { list = list.filter { states[$0.id] == only } }
        if isInBooks {
            let index = library.shelf.index.values, words = Set(index.flatMap { $0.words.map(\.base) }), kanji = Set(index.flatMap { $0.kanji.map { String($0.character) } })
            list = list.filter { ($0.isKanji ? kanji : words).contains($0.word) }
        }
        switch order {
        case .list: break
        case .level:
            // Du plus facile au plus difficile, sans niveau à la fin ; l'ordre conseillé départage.
            let ranks = Dictionary(uniqueKeysWithValues: GrammarBook.levels.enumerated().map { ($0.element, $0.offset) })
            list.sort { (ranks[$0.level] ?? 9, $0.id) < (ranks[$1.level] ?? 9, $1.id) }
        case .kana:
            let locale = Locale(identifier: "ja_JP")
            list = list.map { (mark: $0, kana: $0.reading.isEmpty ? $0.word : $0.reading) }.sorted { $0.kana.compare($1.kana, locale: locale) == .orderedAscending }.map(\.mark)
        }
        shown = list
    }

    /// Les sens arrivent par cinquante, à mesure qu'on descend.
    private func load(from index: Int) async {
        guard index < shown.count, !asked.contains(shown[index].id) else { return }
        let batch = shown[index..<min(index + 50, shown.count)].filter { !asked.contains($0.id) }
        asked.formUnion(batch.map(\.id))
        do { for entry in try await courses.entries(batch, of: course, dictionary) { entries[entry.id] = entry } } catch {
            asked.subtract(batch.map(\.id))
            self.error = String(localized: "Liste illisible : \(error.localizedDescription)")
        }
    }
}
