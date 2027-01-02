// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import ReaderCore
import ReviewKit
import StudyKit
import SwiftUI

/// « Étudier » : l'accueil et ses trois portes (maquette du 01/01/2027) ; derrière, les leçons ou une liste à gauche et la fiche à droite, ou
/// une séance sur tout l'écran. Examen et « Ma base » s'ouvrent à la place.
struct StudyView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var grammar = GrammarModel.shared
    @ObservedObject private var words = StudyWords.shared
    @ObservedObject private var courses = StudyCourses.shared
    // Gardés d'une ouverture à l'autre.
    @AppStorage("study.level") private var level = "N5"
    @AppStorage("study.status") private var status = StudyFilter.Status.all
    @AppStorage("study.order") private var order = StudyFilter.Order.book
    @AppStorage("study.inBooks") private var isInBooks = false
    @AppStorage("study.writing") private var writing = WritingPlace.folded
    static let listWidth: CGFloat = 330
    @State private var query = ""
    /// Réponse à la recherche, montrée jusqu'à la suivante ; `nil` : pas encore cherché.
    @State private var found: Found?
    @FocusState private var isTyping: Bool
    /// « Chercher » de l'accueil : le champ n'existe pas encore quand on le demande.
    @State private var opensSearch = false
    /// Famille de leçons toutes faites ouverte à la place de ses manuels.
    @State private var ready: StudyCatalogue.List?
    @State private var session: StudySession?
    /// La séance qui se prépare ; partir voir autre chose l'abandonne.
    @State private var preparing: Task<Void, Never>?
    /// Une séance qui ne peut pas commencer.
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Réviser, ou aller voir une page : l'accueil s'en charge une fois cet écran fermé.
    let onReview: (_ grammarOnly: Bool) -> Void
    let onOpenPage: (_ book: String, _ page: Int) -> Void
    let onAddCard: ((TermResult) -> String?)?

    var body: some View {
        Group {
            switch library.screen {
            case .study: study
            case .exam: StudyExamView(level: $level, onOpenPage: onOpenPage)
            case .base: StudyBaseView(onOpenPage: onOpenPage)
            }
        }
        .padding(Atelier.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { GridBackground() }
        .ignoresSafeArea(.keyboard)
        .task(id: MorphologyService.shared.state == .ready) {
            await library.refresh(app)
            await grammar.readBooks(app)
        }
        .task(id: searchKey) {
            guard isSearching else { found = nil; return }
            let key = searchKey
            var answer = await Self.find(search, library.shelf, words.words, words.kanji)
            answer.key = key
            if !Task.isCancelled { found = answer }
            // Les listes sont longues : cherchées seulement quand il s'arrête d'écrire.
            await findListed(key)
        }
        .task(id: scenePhase) {
            // Même seuil que la lecture : ouvert puis refermé, Étudier ne fait pas un jour de série.
            guard scenePhase == .active else { return }
            try? await Task.sleep(nanoseconds: UInt64(ReadingSessionLog.minSeconds) * 1_000_000_000)
            // En boucle : un examen commencé avant minuit compte aussi pour le nouveau jour, au même seuil.
            // shortcut: fermé dans la seconde qui suit ce seuil, le nouveau jour est perdu ; relever aussi à la fermeture si ça se voit un jour.
            while !Task.isCancelled {
                ReadingTimeTracker.shared.studied(at: Date().addingTimeInterval(-TimeInterval(ReadingSessionLog.minSeconds)))
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        .task(id: "\(StudyWords.key(dictionary))|\(library.shelf.revision)") {
            await words.load(GrammarBook.levels.compactMap { library.shelf.index[$0] }, dictionary)
            guard !Task.isCancelled else { return }
            review.loadKeys(library.shelf.items.values.joined().map(\.cardKey) + words.cardKeys)
        }
        // Une carte faite n'importe où dans Étudier compte aussitôt dans les listes.
        .task(id: "\(courses.added)|\(review.keys.count)|\(words.loaded)|\(library.shelf.revision)") {
            await courses.open()
            // Les cartes se chargent en plusieurs fois à l'ouverture : toutes les listes ne se relisent qu'à la fin.
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            await courses.refresh(review)
        }
        // Une fiche demandée ailleurs se montre à côté des leçons de ses manuels.
        .onChange(of: library.path) { _ in ready = nil }
        // Parti voir autre chose : la séance qui se préparait ne l'interrompt pas.
        .onChange(of: library.room) { _ in abandon() }
        .onChange(of: library.screen) { _ in abandon() }
    }

    private var study: some View {
        Group {
            if let session { StudySessionView(session: session) { closeSession() }.id(session.id) } else if library.room == .home {
                StudyHome(level: $level, onReview: onReview, onClose: { dismiss() }, onSearch: { library.path = []; library.room = .lessons; opensSearch = true }, onLearn: { learn($0) }, onChoose: abandon)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    HStack(alignment: .top, spacing: Atelier.gap) { side.frame(width: Self.listWidth); detail }
                }
                // Au-dessus de la fiche, pas dedans : l'identité de la fiche change à chaque page, et ce qui est écrit partirait avec.
                .overlay { GeometryReader { geo in if writing == .window { WritingWindow(place: $writing, fingerDraws: app.drawWithFinger, area: geo.size) } } }
            }
        }
        .overlay(alignment: .bottom) {
            if let notice { Text(verbatim: notice).font(Atelier.font(15)).foregroundStyle(.red).padding(14).atelierPanel().padding(20).task(id: notice) { await hideNotice() } }
        }
    }

    private func hideNotice() async {
        do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
        notice = nil
    }

    /// Dans une liste, la fiche du prochain mot à apprendre remplace celle d'avant la séance.
    private func closeSession() {
        session = nil
        if course != nil { library.path = [] }
    }

    private var course: StudyCourse? {
        guard case .course(let door) = library.room else { return nil }
        return courses.current(door, level: level)
    }

    @ViewBuilder private var side: some View {
        if let course { StudyCourseList(course: course) { learn(course, among: $0) }.id(course.id) } else if ready != nil { readyLists } else { list }
    }

    @ViewBuilder private var detail: some View {
        if course == nil, let ready, let catalogue = courses.catalogue { StudyReadyLessons(catalogue: catalogue, list: ready, level: $level).id(ready.id) } else {
            panel.overlay(alignment: .bottomTrailing) {
                // Une leçon n'a pas de coin où déplier la zone : elle s'ouvre tout de suite en fenêtre.
                if !hasCorner, writing != .window {
                    NewLayoutRoundButton(icon: WritingPlace.icon, label: WritingPlace.label) {
                        // On n'y vient pas du coin d'un mot : ses traits ne suivent pas.
                        WritingPad.shared.close()
                        writing = .window
                    }
                    .padding(16)
                }
            }
        }
    }

    /// Les leçons toutes faites, par famille : lecture, conversation, contes…
    private var readyLists: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(courses.readyLessons) { item in
                    let isOn = item.id == ready?.id
                    Button { ready = item } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.name).font(Atelier.font(17, weight: .semibold)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.leading)
                            Text("\(item.count) leçons").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                        .background(isOn ? Atelier.Tint.japanese.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(10)
        }
        .atelierPanel()
    }

    private func abandon() { preparing?.cancel(); preparing = nil }

    private func learn(_ course: StudyCourse, among marks: [StudyCatalogue.Mark]? = nil) {
        guard preparing == nil else { return }
        notice = nil
        preparing = Task {
            do {
                let prepared = try await courses.session(course, among: marks, dictionary, review)
                guard !Task.isCancelled else { return }
                session = prepared
                if prepared == nil { notice = String(localized: "Aucun sens à apprendre dans cette liste.") }
            } catch { if !Task.isCancelled { notice = error is StudyCourses.Failure ? error.localizedDescription : String(localized: "Liste illisible : \(error.localizedDescription)") } }
            if !Task.isCancelled { preparing = nil }
        }
    }

    private var hasCorner: Bool {
        switch place {
        case .word, .kanji, .listed: return true
        default: return false
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            StudyBackButton(title: String(localized: "Étudier")) { endSearch(); ready = nil; library.path = []; library.room = .home }
            if let course {
                Text(verbatim: course.name).font(Atelier.display(26)).foregroundStyle(Atelier.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                StudyProgressLine(course: course, tally: courses.tally(course)).frame(width: 300)
            } else {
                Text("Leçons").font(Atelier.display(26)).foregroundStyle(Atelier.textPrimary)
                if !courses.readyLessons.isEmpty {
                    StudyListPill(title: String(localized: "Mes manuels"), isOn: ready == nil) { ready = nil }
                    StudyListPill(title: String(localized: "Leçons prêtes"), isOn: ready != nil) { endSearch(); ready = courses.readyLessons.first }
                }
                Spacer(minLength: 0)
                if ready == nil { searchField }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Atelier.textSecondary)
            TextField("Tournure, mot, sens", text: $query).focused($isTyping).task { if opensSearch { opensSearch = false; isTyping = true } }.autocorrectionDisabled().textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button { clearSearchField { query = "" } } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Atelier.textTertiary).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Effacer")
            }
        }
        .font(Atelier.font(16)).padding(.leading, 14).padding(.trailing, query.isEmpty ? 14 : 0).frame(height: 48).frame(maxWidth: 320).atelierPanel(radius: 24)
    }

    private func endSearch() { clearSearchField { query = ""; isTyping = false } }

    // MARK: - Fiche

    /// La fiche ouverte, ou la prochaine leçon à faire : montrée d'office, elle ne compte pas comme ouverte.
    private var place: StudyPlace? { library.path.last ?? (course == nil ? library.next(level, grammar).map { .item($0.id) } : nil) }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if library.path.count > 1 {
                    Button { library.path.removeLast() } label: {
                        Label(name(library.path[library.path.count - 2]), systemImage: "chevron.left").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if let place { fiche(place) } else {
                    Text(course == nil ? "Choisis une leçon à gauche." : "Choisis un mot à gauche.").foregroundStyle(Atelier.textSecondary).frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .padding(20)
            // Les dernières lignes remontent au-dessus du bouton.
            .padding(.bottom, hasCorner ? 0 : 52)
        }
        .id(place).atelierPanel()
        .task(id: place) { library.shown(place) }.onDisappear { library.hidden(place) }
    }

    private func name(_ place: StudyPlace) -> String {
        switch place {
        case .item(let id): return library.item(id)?.title ?? ""
        case .point(let id): return GrammarBook.shared.point(id)?.title ?? ""
        case .word(let base): return base
        case .kanji(let character): return String(character)
        case .listed(let entry): return entry.word
        }
    }

    @ViewBuilder private func fiche(_ place: StudyPlace) -> some View {
        switch place {
        case .item(let id):
            if let item = library.item(id) {
                if let lesson = item.lesson { StudyLessonView(item: item, lesson: lesson, onOpenPage: onOpenPage, onAddCard: onAddCard) } else if let point = item.points.first { fiche(point) }
            } else { Text("Cette leçon n'est plus dans ta base.").foregroundStyle(Atelier.textSecondary) }
        case .point(let id): if let point = GrammarBook.shared.point(id) { fiche(point) }
        case .word(let base): StudyWordView(subject: .word(base), onOpenPage: onOpenPage, onAddCard: onAddCard)
        case .kanji(let character): StudyWordView(subject: .kanji(character), onOpenPage: onOpenPage, onAddCard: onAddCard)
        case .listed(let entry): StudyWordView(subject: .listed(entry), onOpenPage: onOpenPage, onAddCard: onAddCard)
        }
    }

    private func fiche(_ point: GrammarPoint) -> some View {
        GrammarPointView(point: point, sightings: grammar.flagged.contains(point.id) ? [] : grammar.sightings[point.id] ?? [],
                         onOpenPage: { onOpenPage($0.documentId, $0.page) }, onAddCard: onAddCard, onOpenPoint: { library.go(to: .point($0), from: place) })
    }

    // MARK: - Liste

    private var isSearching: Bool { !search.isEmpty }
    private var search: String { query.trimmingCharacters(in: .whitespaces) }
    private var filter: StudyFilter { StudyFilter(status: status, order: order, isInBooks: isInBooks) }
    private var items: [StudyItem] { library.shelf.items[level] ?? [] }
    /// Une fiche signalée ne montre pas ses pages : elles ne la font pas remonter non plus.
    private var pages: [String: Int] { grammar.pageCounts.filter { !grammar.flagged.contains($0.key) } }

    private func isInReview(_ item: StudyItem) -> Bool { review.keys.contains(item.cardKey) }

    private var list: some View {
        VStack(spacing: 0) {
            if !isSearching {
                choices
                Rectangle().fill(Atelier.hairline).frame(height: 1)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if isSearching { results } else {
                        notes
                        lessons
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
            }
            // Un autre choix repart du haut de la liste.
            .id([level, status.rawValue, order.rawValue, "\(isInBooks)", "\(isSearching)"])
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            today
        }
        .atelierPanel()
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ForEach(GrammarBook.levels, id: \.self) { value in
                    Button { level = value; library.path = [] } label: {
                        Text(verbatim: value).font(Atelier.font(15, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(value == level ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                            .background(value == level ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(value == level ? .isSelected : [])
                }
            }
            HStack {
                summary.font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary).lineLimit(1)
                Spacer(minLength: 6)
                filters
            }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 2)
    }

    private var summary: some View {
        // Les leçons de ses manuels ; sans manuel à ce niveau, les fiches de l'app. « Faite » : le rond plein de la liste.
        let own = items.filter { $0.book != nil }, counted = own.isEmpty ? items : own
        let done = counted.filter { library.status($0, grammar) == .done }.count
        return VStack(alignment: .leading, spacing: 6) {
            switch (own.isEmpty, done < 2) {
            case (true, true): Text("**\(done)** fiche faite sur **\(counted.count)**")
            case (true, false): Text("**\(done)** fiches faites sur **\(counted.count)**")
            case (false, true): Text("**\(done)** leçon faite sur **\(counted.count)**")
            case (false, false): Text("**\(done)** leçons faites sur **\(counted.count)**")
            }
            StudyBar(share: Double(done) / Double(max(1, counted.count)))
        }
    }

    private var filters: some View {
        Menu {
            Picker("État", selection: $status) {
                Text("Tout").tag(StudyFilter.Status.all)
                Text("À apprendre").tag(StudyFilter.Status.toLearn)
                Text("En révision").tag(StudyFilter.Status.inReview)
                Text("Je connais").tag(StudyFilter.Status.known)
            }
            Picker("Ordre", selection: $order) {
                Text("Ordre du manuel").tag(StudyFilter.Order.book)
                Text("Par fréquence").tag(StudyFilter.Order.frequent)
                Text(verbatim: "あいうえお").tag(StudyFilter.Order.kana)
            }
            Toggle("Vues dans mes livres", isOn: $isInBooks)
        } label: {
            Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle").font(Atelier.font(20))
                .foregroundStyle(filter.isActive ? Atelier.Tint.japanese : Atelier.textSecondary).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Filtrer et trier")
    }

    /// Ce qui manque pour remplir la liste, et ce qui est en train de se lire.
    @ViewBuilder private var notes: some View {
        BundledBaseRow(isFull: false)
        if library.isReading || grammar.progress != nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(library.isReading ? String(localized: "Lecture de tes manuels…") : String(localized: "Lecture de tes livres… \(Int((grammar.progress ?? 0) * 100)) %"))
                    .font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
            }
            .padding(8)
        }
        if grammar.analyzerMissing {
            hint(String(localized: "Pour trouver les mots de tes manuels, installe l'analyseur japonais (Réglages → IA et texte des pages → Comprendre le japonais → MeCab + UniDic)."))
        }
    }

    @ViewBuilder private var lessons: some View {
        let shown = filter.apply(to: items, pages: pages, isKnown: { library.isKnown($0, grammar) }, inReview: isInReview)
        if shown.isEmpty { hint(String(localized: "Aucune fiche ne correspond.")) } else if order != .book { ForEach(shown) { row($0) } } else {
            ForEach(library.shelf.books.filter { $0.level == level }) { book in
                let own = shown.filter { $0.book == book.id }
                if !own.isEmpty {
                    title(book.title)
                    ForEach(own) { row($0) }
                }
            }
            let others = shown.filter { $0.book == nil }
            if !others.isEmpty {
                if others.count < shown.count { title(String(localized: "Autres fiches")) }
                ForEach(others) { row($0) }
            }
        }
    }

    /// Tous niveaux, du plus facile au plus difficile, dans les trois listes à la fois ; ce qui dit exactement le texte cherché passe devant.
    private struct Found: Sendable {
        /// Recherche à laquelle ceci répond.
        var key = ""
        var lessons: [StudyItem] = [], words: [String] = [], kanji: [Character] = []
        /// Ce que seules les listes toutes faites ont ; `nil` : pas encore cherché.
        var listed: [StudyCatalogue.Entry]?
    }

    @ViewBuilder private var results: some View {
        let lists = StudyDoor.allCases.flatMap { courses.families($0).flatMap(\.courses) }.filter { $0.name.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if !lists.isEmpty {
            title(String(localized: "Listes"))
            ForEach(lists.prefix(8), id: \.self) { course in
                Button { endSearch(); courses.choose(course); library.path = []; library.room = .course(course.door) } label: {
                    HStack { Text(verbatim: course.name).font(Atelier.font(16, weight: .semibold)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.leading); Spacer(minLength: 4); Image(systemName: "chevron.right").foregroundStyle(Atelier.textTertiary) }
                        .padding(.horizontal, 8).frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        if let found {
            // « Rien » ne se dit que du texte affiché, pas de celui d'avant.
            if found.key == searchKey, found.lessons.isEmpty, found.words.isEmpty, found.kanji.isEmpty, found.listed?.isEmpty == true, lists.isEmpty { hint(String(localized: "Rien ne correspond.")) }
            if !found.lessons.isEmpty { title(String(localized: "Leçons")); ForEach(found.lessons.prefix(60)) { row($0) } }
            if !found.words.isEmpty {
                title(String(localized: "Mots"))
                ForEach(found.words.prefix(60), id: \.self) { base in row(.word(base), base, words.brief(base).meaning, "", dot: nil) }
            }
            if !found.kanji.isEmpty {
                title(String(localized: "Kanji"))
                ForEach(found.kanji.prefix(30), id: \.self) { row(.kanji($0), String($0), words.kanji[$0]?.meaning ?? "", "", dot: nil) }
            }
            if let listed = found.listed, !listed.isEmpty {
                title(String(localized: "Dans les listes"))
                ForEach(listed) { row(courses.place($0), $0.word, reading: $0.isKanji ? nil : $0.reading, $0.meaning, $0.level, dot: nil) }
            }
        }
    }

    /// Ce que la recherche lit : elle repart quand le texte, la base, les dictionnaires ou les listes changent.
    private var searchKey: String { isSearching ? "\(search)|\(library.shelf.revision)|\(words.loaded)|\(courses.catalogue != nil)" : "" }

    /// Hors du fil de l'écran : comparer le texte à toute la base bloquait chaque lettre tapée. La lettre suivante abandonne la recherche en cours.
    nonisolated private static func find(_ text: String, _ shelf: StudyLibrary.Shelf, _ words: [String: StudyWords.Word], _ kanji: [Character: StudyWords.Kanji]) async -> Found {
        var ranked: [[StudyItem]] = [[], []]
        for item in GrammarBook.levels.flatMap({ shelf.items[$0] ?? [] }) {
            if Task.isCancelled { return Found() }
            var fields = [item.title, item.meaning]
            if let lesson = item.lesson { fields += [lesson.meaning, lesson.reading] }
            if let point = item.explained { fields += [point.title, point.meaning] }
            if let rank = StudySearch.rank(text, in: fields) { ranked[rank].append(item) }
        }
        let indexes = GrammarBook.levels.compactMap { shelf.index[$0] }
        let bases = StudySearch.best(text, indexes.map { index in
            index.words.map { word in
                let known = words[word.base]
                return (name: word.base, fields: [word.base, known?.reading ?? word.reading, known?.meaning ?? word.meaning])
            }
        })
        // Un kanji écrit dans le texte cherché est trouvé tout de suite.
        let characters = StudySearch.best(text, indexes.map { index in
            index.kanji.map { (name: String($0.character), fields: [kanji[$0.character]?.meaning ?? "", text.contains($0.character) ? text : ""]) }
        })
        return Found(lessons: ranked[0] + ranked[1], words: bases, kanji: characters.compactMap(\.first))
    }

    private func findListed(_ key: String) async {
        do {
            guard let catalogue = courses.catalogue else { found?.listed = []; return }
            try await Task.sleep(nanoseconds: 300_000_000)
            let text = search
            var entries = try await Task.detached(priority: .userInitiated) { try catalogue.search(text) }.value
            guard !Task.isCancelled, let shown = found, shown.key == key else { return }
            // Seulement ce qui est déjà montré : あの « euh » n'est pas le あの de ses manuels, ni 生物 (なまもの) celui qui se lit せいぶつ.
            let readings = Dictionary(shown.words.map { ($0, words.reading($0)) }, uniquingKeysWith: { first, _ in first })
            let characters = Set(shown.kanji.map(String.init)), lessons = Set(shown.lessons.map { StudyPlace.item($0.id) })
            entries.removeAll { entry in
                if entry.isKanji { return characters.contains(entry.word) }
                if entry.isWord, !entry.hasOwnSense, let reading = readings[entry.word] { return StudyWords.isSame(reading, entry.reading, entry.word) }
                return lessons.contains(courses.place(entry))
            }
            let french = try await words.french(entries, dictionary)
            for index in entries.indices { if let better = french[entries[index].id] { entries[index].french = better } }
            if !Task.isCancelled { found?.listed = entries }
        } catch is CancellationError { return } catch { notice = String(localized: "Liste illisible : \(error.localizedDescription)") }
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true).padding(8)
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text).font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.textSecondary).lineLimit(1).padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 4)
    }

    private func row(_ item: StudyItem) -> some View {
        let count = item.explained.flatMap { pages[$0.id] } ?? 0
        return row(.item(item.id), item.title, reading: item.lesson?.reading ?? "", item.meaning, count > 0 ? String(localized: "\(count) p.") : "", dot: library.status(item, grammar), isInReview: isInReview(item),
                   isFlagged: item.explained.map { grammar.flagged.contains($0.id) } == true)
    }

    private func row(_ target: StudyPlace, _ title: String, reading: String? = nil, _ detail: String, _ count: String, dot: StudyLibrary.Status?, isInReview: Bool = false, isFlagged: Bool = false) -> some View {
        let isOn = place == target || library.path.first == target
        return Button { isTyping = false; library.go(to: target, fresh: true) } label: {
            HStack(spacing: 10) {
                if let dot {
                    Image(systemName: dot == .done ? "circle.fill" : dot == .started ? "circle.lefthalf.filled" : "circle").font(Atelier.font(11))
                        .foregroundStyle(dot == .new ? Atelier.textTertiary : Atelier.Tint.japanese)
                        .accessibilityLabel(dot == .done ? "Faite" : dot == .started ? "Commencée" : "Pas commencée")
                }
                VStack(alignment: .leading, spacing: 2) {
                    if case .word(let base) = target { FuriganaWord(base, words.reading(base), size: 18, within: 210, dictionary) } else if let reading, title.contains(where: Furigana.isKanji) {
                        StudyRubyText(title, reading: reading, size: 18, font: .custom("HiraMinProN-W6", size: 18))
                    } else {
                        Text(verbatim: title).font(.custom("HiraMinProN-W6", size: 18)).foregroundStyle(Atelier.textPrimary).lineLimit(1)
                    }
                    if !detail.isEmpty { Text(verbatim: detail).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if isFlagged { Image(systemName: "flag.fill").font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary).accessibilityLabel("Signalée") }
                if isInReview { Image(systemName: "rectangle.stack.fill").font(Atelier.font(12)).foregroundStyle(Atelier.Tint.japanese).accessibilityLabel("En révision") }
                if !count.isEmpty { Text(verbatim: count).font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary) }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(isOn ? Atelier.Tint.japanese.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Aujourd'hui

    /// Un seul bouton : les révisions du jour s'il y en a, sinon la leçon suivante. Appui long : choisir.
    private var today: some View {
        let due = review.counts.total, next = library.next(level, grammar)
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Aujourd'hui").font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary)
                Text(verbatim: [due > 0 ? String(localized: "\(due) à revoir") : "", next?.title ?? ""].filter { !$0.isEmpty }.joined(separator: String(localized: ", puis ")))
                    .font(Atelier.font(14, weight: .semibold).monospacedDigit()).foregroundStyle(Atelier.textPrimary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Continuer") { if due > 0 { onReview(false) } else if let next { library.go(to: .item(next.id), fresh: true) } }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
                .disabled(due == 0 && next == nil).opacity(due == 0 && next == nil ? 0.5 : 1)
                .appContextMenu {
                    Button("Réviser tout") { onReview(false) }.disabled(due == 0)
                    Button("Réviser la grammaire seulement") { onReview(true) }
                    if let next { Button("Leçon suivante : \(next.title)") { library.go(to: .item(next.id), fresh: true) } }
                }
        }
        .padding(14)
    }
}
