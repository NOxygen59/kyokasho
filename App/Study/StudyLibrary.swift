// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import Foundation
import GLMOCRKit
import GrammarKit
import MorphologyKit
import ReaderCore
import ReviewKit
import StudyKit

/// Phrases gardées pour l'examen, à retirer du texte d'une page avant d'y chercher un exemple. Lu de tout fil.
final class ReservedSentences: @unchecked Sendable {
    static let shared = ReservedSentences()
    private let lock = NSLock()
    private var texts: [String: ReservedText] = [:]

    func set(_ texts: [String: ReservedText]) { lock.withLock { self.texts = texts } }

    /// Le texte sans ces phrases. La page du manuel, elle, reste entière.
    static func hide(_ text: String, documentId: String, page: Int) -> String {
        let hidden = shared.lock.withLock { shared.texts[documentId] }
        return hidden?.hiding(in: text, page: page) ?? text
    }
}

/// Une ligne d'« Étudier » : la leçon d'un manuel avec les fiches de l'app qui l'expliquent, ou une fiche seule.
struct StudyItem: Identifiable, Sendable {
    /// `<livre>/<leçon>`, ou `fiche/<fiche>` : la clé du suivi.
    let id: String
    let title: String
    /// En français dès qu'une fiche l'explique, sinon dans la langue du manuel.
    let meaning: String
    let level: String
    let book: String?
    let lesson: StudyLesson?
    let points: [GrammarPoint]
}

/// « Étudier » : les manuels analysés, lus en leçons et rangés dans le kit « Ma base », et ce que NOxygen59 en a fait. Le kit est la seule
/// copie : ni base de données, ni préférences. Un fichier illisible n'est jamais remplacé par un fichier vide.
@MainActor
final class StudyLibrary: ObservableObject {
    static let shared = StudyLibrary()
    nonisolated static let folder = StudyFolder(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kyokasho/MaBase", isDirectory: true))

    /// Tout ce qui se déduit des livres : refait en entier, hors du fil principal, quand un livre ou un choix change.
    struct Shelf: Sendable {
        var books: [StudyBook] = []
        var choices: [String: StudyChoices] = [:]
        /// Par niveau : les leçons, dans l'ordre des livres, puis les fiches qu'aucune ne reprend.
        fileprivate(set) var items: [String: [StudyItem]] = [:]
        fileprivate(set) var index: [String: StudyIndex] = [:]
        fileprivate(set) var places: [String: StudyItem] = [:]

        nonisolated func rebuilt() -> Shelf {
            var shelf = self
            let link = LessonLink(GrammarBook.shared.points)
            var items: [String: [StudyItem]] = [:], linked: Set<String> = []
            shelf.books.sort { ($0.title, $0.id) < ($1.title, $1.id) }
            for book in shelf.books {
                for lesson in book.lessons {
                    let points = link.cards(for: lesson, level: book.level)
                    linked.formUnion(points.filter { $0.level == book.level }.map(\.id))
                    items[book.level, default: []].append(StudyItem(id: StudyIndex.key(book: book.id, lesson: lesson.id), title: lesson.title, meaning: points.first?.meaning ?? lesson.meaning,
                                                                    level: book.level, book: book.id, lesson: lesson, points: points))
                }
            }
            for point in GrammarBook.shared.points where !linked.contains(point.id) {
                items[point.level, default: []].append(StudyItem(id: StudyItem.id(point), title: point.title, meaning: point.meaning, level: point.level, book: nil, lesson: nil, points: [point]))
            }
            shelf.items = items
            shelf.places = Dictionary(items.values.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            shelf.index = Dictionary(grouping: shelf.books, by: \.level).mapValues { StudyIndex($0.map { ($0, shelf.choices[$0.id] ?? StudyChoices()) }) }
            return shelf
        }
    }

    @Published private(set) var shelf = Shelf()
    @Published private(set) var progress = StudyProgress()
    /// Examens rendus, le plus récent d'abord.
    @Published private(set) var attempts: [ExamAttempt] = []
    @Published private(set) var draft: ExamAttempt?
    @Published private(set) var isReading = false
    /// Le suivi ou un livre du kit ne se lit pas : dit dans « Ma base », rien n'est écrit par-dessus.
    @Published private(set) var damaged: Set<String> = []
    /// Livres analysés dont la mise en page n'est pas reconnue : aucune leçon devinée.
    var unknownLayouts: [StudyBook] { shelf.books.filter { $0.layout == nil } }

    private var loading: Task<Void, Never>?
    private var refreshing: Task<Void, Never>?
    /// Date du dossier de lectures IA de chaque livre à son dernier contrôle : un livre inchangé n'est pas rouvert.
    private var checked: [String: Date] = [:]
    private static let progressFile = "suivi.json"

    // MARK: - Ouvrir

    /// Lit le kit une fois. Au lancement : les phrases gardées pour l'examen doivent être masquées partout dès le premier mot cherché.
    func load() async {
        if let loading { return await loading.value }
        let task = Task { await readFolder() }
        loading = task
        await task.value
    }

    /// Le kit a changé sans passer par ce modèle (import, livre renommé).
    private func reload() async {
        await loading?.value
        loading = nil
        await load()
    }

    private func readFolder() async {
        typealias Read = (shelf: Shelf, damaged: [(String, Error)])
        let read = await Task.detached(priority: .userInitiated) { () -> Read in
            var out: Read = (Shelf(), [])
            do {
                for id in try Self.folder.bookIds() {
                    do {
                        let book = try Self.folder.book(id)
                        out.shelf.choices[id] = try Self.folder.choices(id)
                        out.shelf.books.append(book)
                    } catch { out.damaged.append((id, error)) }
                }
            } catch { out.damaged.append(("", error)) }
            out.shelf = out.shelf.rebuilt()
            return out
        }.value
        damaged = Set(read.damaged.map(\.0))
        for (id, error) in read.damaged { Diagnostics.failure("etude_livre_lecture", zone: .revision, error: error, documentId: id.isEmpty ? nil : id, once: true) }
        show(read.shelf)
        do { progress = try Self.folder.progress() } catch {
            damaged.insert(Self.progressFile)
            Diagnostics.failure("etude_suivi_lecture", zone: .revision, error: error, documentId: nil, once: true)
        }
        do {
            attempts = try Self.folder.attempts { Diagnostics.failure("etude_examens_lecture", zone: .revision, error: $0, documentId: nil, once: true) }
            draft = try Self.folder.draft()
        } catch { Diagnostics.failure("etude_examens_lecture", zone: .revision, error: error, documentId: nil, once: true) }
    }

    private func show(_ shelf: Shelf) {
        ReservedSentences.shared.set(Dictionary(uniqueKeysWithValues: shelf.books.map { ($0.id, ReservedText($0, shelf.choices[$0.id] ?? StudyChoices())) }))
        self.shelf = shelf
    }

    private func rebuild(_ shelf: Shelf) async {
        // Masquées avant tout le reste : la liste peut attendre une seconde, pas elles.
        ReservedSentences.shared.set(Dictionary(uniqueKeysWithValues: shelf.books.map { ($0.id, ReservedText($0, shelf.choices[$0.id] ?? StudyChoices())) }))
        show(await Task.detached(priority: .userInitiated) { shelf.rebuilt() }.value)
    }

    // MARK: - Lire les manuels

    /// Lit les manuels analysés depuis la dernière fois, ou relus, ou lus sans l'analyseur japonais s'il est arrivé.
    /// `onlyNew` : ceux qui ne sont pas encore dans le kit ; les autres attendent l'ouverture d'« Étudier », un lancement reste léger.
    func refresh(_ app: AppModel, onlyNew: Bool = false) async {
        await load()
        let previous = refreshing
        let task = Task { await previous?.value; await readBooks(app, onlyNew: onlyNew) }
        refreshing = task
        await task.value
    }

    private func readBooks(_ app: AppModel, onlyNew: Bool) async {
        // Au lancement, MeCab se charge encore.
        while MorphologyService.shared.mecab == nil, MorphologyService.shared.state == .absent, UniDic.isInstalled(at: MorphologyService.directory) {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return } // seule erreur : l'annulation
        }
        let analyzer = MorphologyService.shared.mecab, trashed = app.trashedDocumentIds
        var changed = shelf
        var isChanged = false
        for document in app.documents where !trashed.contains(document.id) && !document.isInMangaSpace {
            let id = document.id, title = document.title, kept = changed.books.first { $0.id == id }, last = checked[id]
            if onlyNew, kept != nil { continue }
            // Le même dossier, mais MeCab vient d'arriver : à relire quand même.
            let isStale = kept.map { !$0.hasWords && analyzer != nil } ?? false
            do {
                let found = try await Task.detached(priority: .utility) { try Self.read(id, title: title, kept: kept, analyzer: analyzer, unless: isStale ? nil : last) { Task { @MainActor in self.isReading = true } } }.value
                checked[id] = found.date
                if found.book != nil { damaged.remove(id) } // relu depuis ses pages
                guard let book = found.book else { continue }
                changed.books.removeAll { $0.id == id }
                changed.books.append(book.book)
                changed.choices[id] = book.choices
                isChanged = true
            } catch { Diagnostics.failure("etude_livre_lecture", zone: .revision, error: error, documentId: id, once: true) }
        }
        if isChanged { await rebuild(changed) }
        isReading = false
    }

    /// Un manuel lu et rangé dans le kit ; `nil` si rien n'a changé.
    private nonisolated static func read(_ id: String, title: String, kept: StudyBook?, analyzer: MeCab?, unless last: Date?,
                                         starting: () -> Void) throws -> (date: Date?, book: (book: StudyBook, choices: StudyChoices)?) {
        let date: Date?
        do {
            date = try DocumentAITextStore.folder.appendingPathComponent(id, isDirectory: true).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        } catch where DiagnosticFileError.isMissing(error) { return (nil, nil) } // aucune page lue par l'IA
        if let last, last == date, kept?.title == title { return (date, nil) }
        var pages: [Int: String] = [:]
        for page in try DocumentAITextStore.readPages(documentId: id) { pages[page] = try DocumentAITextStore.ovisReadForExport(documentId: id, page: page) }
        guard !pages.isEmpty else { return (date, nil) }
        if var kept, kept.isCurrent(pages: ManualReader.fingerprints(pages), hasAnalyzer: analyzer != nil) {
            guard kept.title != title else { return (date, nil) }
            kept.title = title
            try folder.save(kept)
            return (date, (kept, try folder.choices(id)))
        }
        starting()
        let journey = DiagnosticJourney(.revision, "etude_livre", ref: DiagnosticCenter.shared.ref(id))
        do {
            let read = try ManualReader.read(id: id, title: title, pages: pages, tokens: analyzer.map { $0.tokens })
            var choices = try folder.choices(id)
            if let kept { choices = choices.following(kept, to: read) }
            let book = ManualReader.applying(choices, to: read, tokens: analyzer.map { $0.tokens })
            choices = book.reserving(choices)
            try folder.save(choices, for: id)
            try folder.save(book)
            _ = journey.succeed("etude_livre")
            return (date, (book, choices))
        } catch {
            _ = journey.fail("etude_livre", error)
            throw error
        }
    }

    /// Le document a changé d'identifiant (pages ajoutées ou retirées) : son livre, ses choix et son suivi le suivent.
    func move(from old: String, to new: String) {
        do { try Self.folder.move(from: old, to: new) } catch { Diagnostics.failure("etude_deplacement", zone: .revision, error: error, documentId: new) }
        checked[old] = nil
        checked[new] = nil
        Task { await reload() }
    }

    // MARK: - Leçons

    func item(_ id: String) -> StudyItem? { shelf.places[id] }
    func book(_ id: String) -> StudyBook? { shelf.books.first { $0.id == id } }
    func choices(_ id: String) -> StudyChoices { shelf.choices[id] ?? StudyChoices() }

    /// Phrases du cours d'une leçon ; les gardées et les écartées n'y sont pas.
    func sentences(_ item: StudyItem) -> [StudySentence] {
        guard let book = item.book.flatMap(book), let lesson = item.lesson else { return [] }
        let choices = choices(book.id)
        return book.sentences.filter { $0.lesson == lesson.id && book.isUsable($0, choices) && !choices.reserved.contains($0.id) }
    }

    func reservedCount(_ item: StudyItem) -> Int {
        guard let book = item.book.flatMap(book), let lesson = item.lesson else { return 0 }
        let choices = choices(book.id)
        return book.sentences.filter { $0.lesson == lesson.id && choices.reserved.contains($0.id) }.count
    }

    enum Status { case new, started, done }

    func isKnown(_ item: StudyItem, _ grammar: GrammarModel) -> Bool {
        progress.lessons[item.id]?.known == true || (!item.points.isEmpty && item.points.allSatisfy { grammar.known.contains($0.id) })
    }

    func status(_ item: StudyItem, _ grammar: GrammarModel) -> Status {
        if isKnown(item, grammar) || progress.lessons[item.id]?.isDone == true { return .done }
        return progress.lessons[item.id]?.opened == nil ? .new : .started
    }

    func open(_ item: StudyItem) {
        guard progress.lessons[item.id]?.opened == nil else { return }
        update { $0.lessons[item.id, default: .init()].opened = Date() }
    }

    /// « Je connais déjà » : la leçon et les fiches qui l'expliquent, d'un seul geste.
    func toggleKnown(_ item: StudyItem, _ grammar: GrammarModel) {
        let known = !isKnown(item, grammar)
        update { $0.lessons[item.id, default: .init()].known = known }
        for point in item.points where grammar.known.contains(point.id) != known { grammar.toggleKnown(point.id) }
    }

    /// Résultat des questions d'une leçon ; seul le meilleur est gardé.
    func finishPractice(_ item: StudyItem, right: Int, of total: Int) {
        let before = progress.lessons[item.id] ?? .init()
        guard total > 0, Double(right) / Double(total) >= Double(before.best) / Double(max(1, before.outOf)) else { return }
        update { $0.lessons[item.id, default: .init()].best = right; $0.lessons[item.id]?.outOf = total }
    }

    private func update(_ change: (inout StudyProgress) -> Void) {
        change(&progress)
        // Illisible au départ : ce qui est fait aujourd'hui reste en mémoire, l'ancien fichier n'est pas écrasé.
        guard !damaged.contains(Self.progressFile) else { return }
        do { try Self.folder.save(progress) } catch { Diagnostics.failure("etude_suivi_ecriture", zone: .revision, error: error, documentId: nil) }
    }

    // MARK: - Examens

    /// Phrases d'un niveau : celles du cours, ou celles gardées pour l'examen. `cards` : avec celles des fiches du NINJAL.
    func examSentences(_ level: String, reserved: Bool, cards: Bool) -> [ExamSentence] {
        let tokens = MorphologyService.shared.mecab.map { $0.tokens }
        let books = shelf.books.filter { $0.level == level }.flatMap { $0.examSentences(choices($0.id), reserved: reserved) }
        return books + (cards ? GrammarBook.shared.points.filter { $0.level == level }.flatMap { $0.examSentences(reserved: reserved, tokens: tokens) } : [])
    }

    /// L'examen commencé, gardé à chaque réponse : l'app peut être fermée au milieu.
    func keep(_ attempt: ExamAttempt?) {
        draft = attempt
        do { try Self.folder.saveDraft(attempt) } catch { Diagnostics.failure("etude_examen_ecriture", zone: .revision, error: error, documentId: nil, once: true) }
    }

    /// Copie rendue, ou corrigée ensuite (« Ma réponse marchait aussi »). Faux : pas enregistrée.
    func save(_ attempt: ExamAttempt) -> Bool {
        do { try Self.folder.save(attempt) } catch {
            Diagnostics.failure("etude_examen_ecriture", zone: .revision, error: error, documentId: nil)
            return false
        }
        if let index = attempts.firstIndex(where: { $0.id == attempt.id }) { attempts[index] = attempt } else { attempts.insert(attempt, at: 0) }
        let now = attempt.finished ?? Date()
        update { progress in
            for question in attempt.questions { progress.asked[question.sentence.key] = now }
            for index in attempt.accepted { if let choice = attempt.answers[index] { progress.alsoRight[attempt.questions[index].id, default: []].insert(attempt.questions[index].choices[choice]) } }
        }
        return true
    }

    /// Questions ratées, pas encore réussies depuis, les plus récentes d'abord.
    func mistakes(_ level: String) -> [ExamQuestion] {
        var settled: Set<String> = [], out: [ExamQuestion] = []
        for attempt in attempts where attempt.level == level {
            for (index, question) in attempt.questions.enumerated() where settled.insert(question.id).inserted && !attempt.isRight(index) { out.append(question) }
        }
        return out
    }

    // MARK: - Ma base

    enum Verdict { case good, corrected(ja: String, reading: String), rejected }

    /// Phrases que le livre ne confirme pas et que personne n'a encore regardées.
    var toCheck: [(book: StudyBook, sentence: StudySentence)] {
        shelf.books.flatMap { book -> [(book: StudyBook, sentence: StudySentence)] in
            let choices = choices(book.id)
            return book.sentences.filter { [.doubtful, .incomplete].contains($0.state) && !choices.approved.contains($0.id) && !choices.rejected.contains($0.id) }.map { (book, $0) }
        }
    }

    /// Faux : pas enregistré, rien n'a changé.
    func settle(_ sentence: StudySentence, of id: String, _ verdict: Verdict) async -> Bool {
        var changed = shelf
        guard let place = changed.books.firstIndex(where: { $0.id == id }), let index = changed.books[place].sentences.firstIndex(where: { $0.id == sentence.id }) else { return false }
        var choices = choices(id)
        switch verdict {
        case .rejected: choices.rejected.insert(sentence.id)
        case .good: choices.approved.insert(sentence.id)
        case .corrected(let ja, let reading):
            var fixed = sentence
            (fixed.ja, fixed.reading) = (ja, reading)
            choices.corrected[sentence.id] = .init(original: choices.corrected[sentence.id]?.original ?? sentence.ja, ja: ja, reading: reading)
            choices.approved.insert(sentence.id)
            choices.reserved.remove(sentence.id)
            changed.books[place].sentences[index] = ManualReader.checked(fixed, in: changed.books[place], tokens: MorphologyService.shared.mecab.map { $0.tokens })
        }
        choices = changed.books[place].reserving(choices)
        do {
            try Self.folder.save(choices, for: id)
            if case .corrected = verdict { try Self.folder.save(changed.books[place]) }
        } catch {
            Diagnostics.failure("etude_choix_ecriture", zone: .revision, error: error, documentId: id)
            return false
        }
        changed.choices[id] = choices
        await rebuild(changed)
        return true
    }

    /// Retire un manuel qui n'est plus dans la bibliothèque ; les cartes de révision restent.
    func remove(_ id: String) async -> Bool {
        do { try Self.folder.remove(id) } catch {
            Diagnostics.failure("etude_livre_retrait", zone: .revision, error: error, documentId: id)
            return false
        }
        var changed = shelf
        changed.books.removeAll { $0.id == id }
        changed.choices[id] = nil
        await rebuild(changed)
        return true
    }

    /// Fichier `.zip` de toute la base, dans un dossier temporaire que l'appelant efface.
    func export() async throws -> URL {
        let journey = DiagnosticJourney(.export, "etude_export")
        do {
            let url = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                let folder = try Self.temporaryFolder(), url = folder.appendingPathComponent("Ma base.zip")
                try Self.folder.export(to: url)
                return url
            }.value
            _ = journey.succeed("etude_export")
            return url
        } catch {
            _ = journey.fail("etude_export", error)
            throw error
        }
    }

    func add(_ archive: URL) async throws -> StudyFolder.Imported {
        let journey = DiagnosticJourney(.importation, "etude_import")
        await refreshing?.value
        do {
            let added = try await Task.detached(priority: .userInitiated) { () throws -> StudyFolder.Imported in
                let isScoped = archive.startAccessingSecurityScopedResource()
                defer { if isScoped { archive.stopAccessingSecurityScopedResource() } }
                let work = try Self.temporaryFolder()
                defer { Self.erase(work) }
                return try Self.folder.add(contentsOf: archive, work: work) { Diagnostics.failure("etude_examens_lecture", zone: .revision, error: $0, documentId: nil, once: true) }
            }.value
            checked = [:]
            await reload()
            _ = journey.succeed("etude_import")
            return added
        } catch {
            _ = journey.fail("etude_import", error)
            throw error
        }
    }

    private nonisolated static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ma-base-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    nonisolated static func erase(_ folder: URL) {
        do { try FileManager.default.removeItem(at: folder) } catch { Diagnostics.failure("etude_temporaire_non_efface", zone: .revision, error: error, documentId: nil) }
    }
}

extension StudyItem {
    static func id(_ point: GrammarPoint) -> String { "fiche/\(point.id)" }
}
