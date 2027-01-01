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
    /// L'empreinte se calcule en rangeant, hors du fil principal : `stamp` répond tout de suite.
    private var texts: [String: (text: ReservedText, stamp: String)] = [:]

    func set(_ texts: [String: ReservedText]) {
        let stamped = texts.mapValues { ($0, $0.fingerprint) }
        lock.withLock { self.texts = stamped }
    }
    func set(_ text: ReservedText, for id: String) {
        let stamp = text.fingerprint
        lock.withLock { texts[id] = (text, stamp) }
    }

    static func stamp(_ documentId: String) -> String { shared.lock.withLock { shared.texts[documentId] }?.stamp ?? "" }

    /// Le texte sans ces phrases. La page du manuel, elle, reste entière.
    static func hide(_ text: String, documentId: String, page: Int) -> String {
        let hidden = shared.lock.withLock { shared.texts[documentId] }
        return hidden?.text.hiding(in: text, page: page) ?? text
    }
}

/// Une fiche d'« Étudier » : leçon ou fiche de la liste, fiche complète d'une tournure, mot, kanji.
enum StudyPlace: Hashable { case item(String), point(String), word(String), kanji(Character), listed(StudyCatalogue.Entry) }
/// L'accueil et ses portes ; les leçons ; la liste en cours d'une porte.
enum StudyRoom: Hashable { case home, lessons, course(StudyDoor) }
enum StudyScreen { case study, exam, base }
enum LessonTab: String, CaseIterable { case understand, words, practice }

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
        /// Les mêmes livres, « わかる » et « 分かる » réunis : pour afficher et interroger. Jamais enregistrés : la réunion dépend des livres présents.
        fileprivate(set) var unified: [StudyBook] = []
        /// Par niveau : les leçons, dans l'ordre des livres, puis les fiches qu'aucune ne reprend.
        fileprivate(set) var items: [String: [StudyItem]] = [:]
        fileprivate(set) var index: [String: StudyIndex] = [:]
        fileprivate(set) var places: [String: StudyItem] = [:]
        fileprivate(set) var examples = StudyExamples()
        /// Phrases que le livre ne confirme pas et que personne n'a encore regardées.
        fileprivate(set) var toCheck: [(book: StudyBook, sentence: StudySentence)] = []
        /// Par livre : phrases montrées dans le cours, et phrases à vérifier.
        fileprivate(set) var counts: [String: (usable: Int, waiting: Int)] = [:]
        /// Change avec le contenu, même si aucun nombre ne bouge.
        fileprivate(set) var revision = UUID()

        /// Les phrases gardées pour l'examen sont masquées avant tout le reste : la liste peut attendre une seconde, pas elles.
        nonisolated func rebuilt() -> Shelf {
            var shelf = self
            ReservedSentences.shared.set(Dictionary(shelf.books.map { ($0.id, ReservedText($0, shelf.choices[$0.id] ?? StudyChoices())) }, uniquingKeysWith: { first, _ in first }))
            shelf.revision = UUID()
            let link = LessonLink(GrammarBook.shared.points)
            var items: [String: [StudyItem]] = [:], linked: Set<String> = []
            shelf.books.sort { ($0.title, $0.id) < ($1.title, $1.id) }
            shelf.unified = StudySpelling.unified(shelf.books)
            for book in shelf.books where !book.isWordList {
                for lesson in book.lessons {
                    let item = StudyItem(lesson, of: book, points: link.cards(for: lesson, level: book.level))
                    // Les autres sens gardent leur ligne : le manuel ne les explique pas.
                    if let point = item.explained, point.level == book.level { linked.insert(point.id) }
                    items[book.level, default: []].append(item)
                }
            }
            for point in GrammarBook.shared.points where !linked.contains(point.id) {
                items[point.level, default: []].append(StudyItem(point))
            }
            shelf.items = items
            shelf.places = Dictionary(items.values.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            shelf.index = Dictionary(grouping: shelf.unified, by: \.level).mapValues { StudyIndex($0.map { ($0, shelf.choices[$0.id] ?? StudyChoices()) }) }
            shelf.examples = StudyExamples(shelf.unified)
            shelf.toCheck = shelf.books.flatMap { book -> [(book: StudyBook, sentence: StudySentence)] in
                let choices = shelf.choices[book.id] ?? StudyChoices()
                return book.sentences.filter { [.doubtful, .incomplete].contains($0.state) && !choices.approved.contains($0.id) && !choices.rejected.contains($0.id) }.map { (book, $0) }
            }
            let waiting = Dictionary(grouping: shelf.toCheck, by: \.book.id).mapValues(\.count)
            shelf.counts = Dictionary(shelf.books.map { book in
                let choices = shelf.choices[book.id] ?? StudyChoices()
                return (book.id, (book.sentences.filter { book.isUsable($0, choices) }.count, waiting[book.id] ?? 0))
            }, uniquingKeysWith: { first, _ in first })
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
    /// Fichiers abîmés gardés à côté, annoncés jusqu'à l'import d'une base exportée.
    @Published private(set) var setAside = UserDefaults.standard.integer(forKey: "study.baseSetAside") { didSet { UserDefaults.standard.set(setAside, forKey: "study.baseSetAside") } }
    /// Livres analysés dont la mise en page n'est pas reconnue : aucune leçon devinée.
    var unknownLayouts: [StudyBook] { shelf.books.filter { $0.layout == nil } }

    // Où l'on en était, gardé le temps d'aller voir une page ou de réviser.
    @Published var room = StudyRoom.home
    @Published var screen = StudyScreen.study { didSet { if screen != .study { cancelOpening() } } }
    /// Fiches ouvertes l'une depuis l'autre ; vide : l'écran propose la prochaine leçon.
    @Published var path: [StudyPlace] = [] { didSet { if path.last != opening?.place { cancelOpening() } } }
    @Published var tabs: [String: LessonTab] = [:]
    /// Leçons dont toutes les phrases sont montrées.
    @Published var unfolded: Set<String> = []
    /// Résultat d'examen affiché.
    @Published var shownAttempt: UUID?

    private var loading: Task<Void, Never>?
    /// Dernier travail demandé sur le kit.
    private var last: Task<Void, Never>?
    /// Les dernières réponses de l'examen ne sont qu'en mémoire.
    @Published private(set) var isDraftUnsaved = false
    private var isProgressRead = false
    /// Le kit a été lu : avant, une étagère vide ne dit pas qu'il n'y a rien.
    @Published private(set) var isOpen = false
    @Published private(set) var isInstalling = false
    /// Déplacements demandés que le disque n'a pas encore notés.
    private var unnoted: [StudyFolder.Move] = []
    private var refreshing: Task<Void, Never>?
    /// Date du dossier de lectures IA de chaque livre à son dernier contrôle : un livre inchangé n'est pas rouvert.
    private var checked: [String: Date] = [:]
    private static let progressFile = "suivi.json", draftFile = "en-cours.json"

    /// Un seul travail à la fois sur le kit, de la lecture de l'étagère à sa publication : une relecture ne défait jamais une correction.
    private func enqueue<Value: Sendable>(_ work: @escaping @MainActor () async -> Value) -> Task<Value, Never> {
        let previous = last
        let task = Task {
            await previous?.value
            let activity = ActivityCenter.shared.begin(.study)
            defer { ActivityCenter.shared.end(activity) }
            return await work()
        }
        last = Task { _ = await task.value }
        return task
    }

    // MARK: - Ouvrir

    /// Lit le kit une fois. Au lancement : les phrases gardées pour l'examen doivent être masquées partout dès le premier mot cherché.
    func load() async {
        if let loading { return await loading.value }
        let journey = DiagnosticJourney(.revision, "etude_ouverture")
        let task = enqueue {
            self.readProgress()
            await self.finishMoves()
            let unreadable = await self.readFolder()
            if let unreadable { journey.fail("etude_ouverture", unreadable); return }
            // Chaque livre illisible a déjà sa ligne `etude_livre_lecture`.
            journey.succeed("etude_ouverture", counts: [DiagnosticCount("livres", self.shelf.books.count), DiagnosticCount("illisibles", self.damaged.count)])
        }
        loading = task
        await task.value
    }

    /// Le suivi se lit une fois, avant tout changement : ensuite, lui seul fait foi en mémoire, et `saveProgress` seul l'écrit.
    private func readProgress() {
        guard !isProgressRead else { return }
        isProgressRead = true
        do { progress = try storedProgress() } catch {
            damaged.insert(Self.progressFile)
            Diagnostics.failure("etude_suivi_lecture", zone: .revision, error: error, documentId: nil, once: true)
        }
    }

    /// Abîmé : mis de côté, un nouveau suivi commence ; la base exportée rendra l'ancien.
    private func storedProgress() throws -> StudyProgress {
        try Self.folder.progress { error in
            setAside += 1
            Diagnostics.failure("etude_suivi_lecture", zone: .revision, error: error, documentId: nil, once: true)
        }
    }

    private func saveProgress() throws {
        // Hors de portée au départ : relu, et réuni à ce qui a été fait depuis. Toujours hors de portée : erreur, rien n'est écrasé.
        if damaged.contains(Self.progressFile) {
            progress = try storedProgress().merging(progress)
            damaged.remove(Self.progressFile)
        }
        try Self.folder.save(progress)
    }

    /// L'erreur rendue : le dossier du kit ne se lit pas, donc aucun livre.
    @discardableResult
    private func readFolder() async -> Error? {
        typealias Read = (shelf: Shelf, damaged: [(String, Error)])
        let read = await Task.detached(priority: .userInitiated) { () -> Read in
            var out: Read = (Shelf(), [])
            do {
                for id in try Self.folder.bookIds() {
                    do {
                        let book = try Self.folder.book(id)
                        out.shelf.choices[id] = book.reserving(try Self.folder.choices(id))
                        out.shelf.books.append(book)
                    } catch { out.damaged.append((id, error)) }
                }
            } catch { out.damaged.append(("", error)) }
            out.shelf = out.shelf.rebuilt()
            return out
        }.value
        damaged = Set(read.damaged.map(\.0)).union(damaged.intersection([Self.progressFile]))
        for (id, error) in read.damaged { Diagnostics.failure("etude_livre_lecture", zone: .revision, error: error, documentId: id.isEmpty ? nil : id, once: true) }
        shelf = read.shelf
        isOpen = true
        // Chaque examen illisible compte parmi les fichiers que « Ma base » annonce.
        func unread(_ error: Error) {
            damaged.insert("examens \(damaged.count)")
            Diagnostics.failure("etude_examens_lecture", zone: .revision, error: error, documentId: nil, once: true)
        }
        do { attempts = try Self.folder.attempts(failure: unread) } catch { unread(error) }
        if !isDraftUnsaved {
            // Rendu juste avant un arrêt de l'app : sa remise se finit, et il n'est pas proposé une seconde fois.
            do { if let copy = try Self.folder.submittedDraft(), save(copy) { keep(nil) } } catch {
                Diagnostics.failure("etude_examens_lecture", zone: .revision, error: error, documentId: nil, once: true)
            }
            // Relu à part : une erreur passagère ci-dessus ne met pas l'examen commencé de côté.
            do { draft = try Self.folder.draft() } catch {
                damaged.insert(Self.draftFile)
                Diagnostics.failure("etude_examens_lecture", zone: .revision, error: error, documentId: nil, once: true)
            }
        }
        return read.damaged.first { $0.0.isEmpty }?.1
    }

    private func rebuild(_ shelf: Shelf) async { self.shelf = await Task.detached(priority: .userInitiated) { shelf.rebuilt() }.value }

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
        var isChanged = false
        // Un livre à la fois : une correction faite pendant ce temps n'attend que lui.
        for document in app.documents where !trashed.contains(document.id) && !document.isInMangaSpace {
            let id = document.id, title = document.title, pageCount = document.pageCount
            if onlyNew, book(id) != nil { continue }
            if await enqueue({ await self.readBook(id, title: title, pageCount: pageCount, app.database, analyzer) }).value { isChanged = true }
        }
        if isChanged { await enqueue { await self.rebuild(self.shelf) }.value }
        isReading = false
    }

    /// Vrai : le livre a changé ; les listes se refont une fois tous les livres lus.
    private func readBook(_ id: String, title: String, pageCount: Int, _ database: AppDatabase, _ analyzer: MeCab?) async -> Bool {
        // Ses pages changent en ce moment : à la prochaine ouverture.
        guard !PageShift.isBusy(id) else { return false }
        let kept = book(id), last = checked[id]
        // Le même dossier, mais MeCab vient d'arriver : à relire quand même.
        let isStale = kept.map { !$0.hasWords && analyzer != nil } ?? false
        do {
            guard let moves = try database.pageMoves(documentId: id, since: kept?.pageState) else { return false }
            // Rien n'a bougé pendant la lecture des textes : ni opération en cours, ni opération finie entre-temps.
            let isStable = { @MainActor @Sendable in try !PageShift.isBusy(id) && database.pageMoves(documentId: id)?.state == moves.state }
            let found = try await Task.detached(priority: .utility) {
                try await Self.read(id, title: title, pageCount: pageCount, moves, isStable, kept: kept, analyzer: analyzer, unless: isStale ? nil : last) { Task { @MainActor in self.isReading = true } }
            }.value
            checked[id] = found.date
            guard let read = found.book else { return false }
            damaged.remove(id)
            if read.isRepair { setAside += 1 } // relu depuis ses pages, l'ancien est gardé à côté
            var changed = shelf
            changed.books.removeAll { $0.id == id }
            changed.books.append(read.book)
            changed.choices[id] = read.choices
            shelf = changed
            return true
        } catch {
            Diagnostics.failure("etude_livre_lecture", zone: .revision, error: error, documentId: id, once: true)
            return false
        }
    }

    /// Un manuel lu et rangé dans le kit ; `nil` si rien n'a changé.
    private nonisolated static func read(_ id: String, title: String, pageCount: Int, _ moves: AppDatabase.PageMoves, _ isStable: @MainActor @Sendable () throws -> Bool,
                                         kept: StudyBook?, analyzer: MeCab?, unless last: Date?, starting: () -> Void) async throws -> (date: Date?, book: (book: StudyBook, choices: StudyChoices, isRepair: Bool)?) {
        // Hors de portée à l'ouverture, lisible maintenant : il revient tel quel, jamais remplacé par une relecture.
        if kept == nil, let back = try folder.intact(id) { return (nil, (back.book, back.book.reserving(back.choices), false)) }
        let date: Date?
        do {
            date = try DocumentAITextStore.folder.appendingPathComponent(id, isDirectory: true).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        } catch where DiagnosticFileError.isMissing(error) { date = nil } // aucune page lue par l'IA
        if let last, last == date, kept?.title == title, kept?.pageState == moves.state { return (date, nil) }
        var pages: [Int: String] = [:]
        for page in try DocumentAITextStore.readPages(documentId: id) { pages[page] = try DocumentAITextStore.ovisReadForExport(documentId: id, page: page) }
        guard try await isStable() else { return (nil, nil) }
        let count = pageCount > 0 ? pageCount : nil, ids = moves.before.map { (before: $0, now: moves.now) }
        let now = ManualReader.fingerprints(pages)
        // Même sans un seul texte, l'app sait où sont passées les pages.
        let isMoved = kept?.pageState != moves.state && (pages.isEmpty ? ids != nil : kept?.isCurrent(pages: now, hasAnalyzer: analyzer != nil) == true)
        if var kept, isMoved || kept.control > 0 && !kept.matches(now) {
            kept = kept.following(pages: now, count: count, ids: ids)
            (kept.title, kept.pageState) = (title, moves.state)
            let choices = kept.reserving(try folder.choices(id))
            try folder.save(kept, choices)
            // Ses phrases ont changé de page : le masque aussi, avant que la liste ne se refasse.
            ReservedSentences.shared.set(ReservedText(kept, choices), for: id)
            return (date, (kept, choices, false))
        }
        guard !pages.isEmpty else { return (date, nil) }
        if var kept, kept.isCurrent(pages: now, hasAnalyzer: analyzer != nil) {
            guard kept.title != title else { return (date, nil) }
            kept.title = title
            let choices = kept.reserving(try folder.choices(id))
            try folder.save(kept, choices)
            return (date, (kept, choices, false))
        }
        starting()
        let journey = DiagnosticJourney(.revision, "etude_livre", ref: DiagnosticCenter.shared.ref(id))
        do {
            var read = try ManualReader.read(id: id, title: title, pages: pages, tokens: analyzer.map { $0.tokens })
            read.count = count
            let remains = try folder.remains(of: id)
            if let kept { read = kept.renewed(by: read, ids: ids) }
            read.pageState = moves.state
            var choices = remains.choices
            if let kept { choices = choices.following(kept, to: read) }
            // Un choix qui ne retrouve pas sa phrase reste dans l'ancien dossier, gardé à côté.
            if remains.isDamaged { choices = choices.known(in: read) }
            var book = ManualReader.applying(choices, to: read, tokens: analyzer.map { $0.tokens }, analysing: kept?.hasWords == false)
            book.french = remains.french
            choices = book.reserving(choices)
            try folder.save(book, choices, isRepair: remains.isDamaged)
            ReservedSentences.shared.set(ReservedText(book, choices), for: id)
            _ = journey.succeed("etude_livre")
            return (date, (book, choices, remains.isDamaged))
        } catch {
            _ = journey.fail("etude_livre", error)
            throw error
        }
    }

    /// Le document a changé d'identifiant (pages ajoutées ou retirées) : son livre, ses choix et son suivi le suivent.
    func move(from old: String, to new: String) {
        // Noté tout de suite : l'app peut être arrêtée avant que son tour vienne.
        unnoted.append(.init(from: old, to: new))
        noteMoves()
        _ = enqueue {
            await self.finishMoves()
            self.checked[old] = nil
            self.checked[new] = nil
            await self.readFolder()
        }
    }

    /// Une demande que le disque refuse attend ici, et les suivantes derrière elle.
    private func noteMoves() {
        do {
            while let next = unnoted.first {
                try Self.folder.note(next)
                unnoted.removeFirst()
            }
        } catch { Diagnostics.failure("etude_deplacement", zone: .revision, error: error, documentId: nil) }
    }

    /// Les déplacements notés, dans l'ordre ; une erreur laisse noté celui qui échoue, et les suivants. Demande pas notée ou suivi
    /// illisible : rien ne bouge.
    private func finishMoves() async {
        readProgress()
        noteMoves()
        guard unnoted.isEmpty, !damaged.contains(Self.progressFile) else { return }
        do {
            while let move = try Self.folder.nextMove() {
                try await follow(move)
                try Self.folder.forgetMove()
            }
        } catch { Diagnostics.failure("etude_deplacement", zone: .revision, error: error, documentId: nil) }
    }

    /// Le livre d'abord, puis le suivi : interrompu entre les deux, tout peut être refait.
    private func follow(_ move: StudyFolder.Move) async throws {
        let analyzer = MorphologyService.shared.mecab
        try await Task.detached(priority: .userInitiated) { try Self.folder.move(from: move.old, to: move.new, correcting: Self.correcting(analyzer)) }.value
        progress = progress.renaming(move.old, to: move.new)
        try saveProgress()
    }

    private nonisolated static func correcting(_ analyzer: MeCab?) -> StudyFolder.Correcting { { ManualReader.applying($1, to: $0, tokens: analyzer.map { $0.tokens }) } }

    // MARK: - Leçons

    func item(_ id: String) -> StudyItem? { shelf.places[id] }
    func book(_ id: String) -> StudyBook? { shelf.books.first { $0.id == id } }
    func choices(_ id: String) -> StudyChoices { shelf.choices[id] ?? StudyChoices() }

    /// Phrases du cours d'une leçon ; les gardées et les écartées n'y sont pas.
    func sentences(_ item: StudyItem) -> [StudySentence] {
        guard let book = shelf.unified.first(where: { $0.id == item.book }), let lesson = item.lesson else { return [] }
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
        progress.lessons[item.id]?.known == true || item.explained.map { grammar.known.contains($0.id) } == true
    }

    func status(_ item: StudyItem, _ grammar: GrammarModel) -> Status {
        if isKnown(item, grammar) || progress.lessons[item.id]?.isDone == true { return .done }
        return progress.lessons[item.id]?.opened == nil ? .new : .started
    }

    /// `fresh` : choisi dans la liste, pas depuis une autre fiche.
    /// `origin` : la leçon montrée d'office n'est pas dans le chemin ; sans elle, pas de bouton pour y revenir.
    func go(to place: StudyPlace, fresh: Bool = false, from origin: StudyPlace? = nil) {
        screen = .study
        // Une fiche demandée depuis l'accueil ou un examen s'ouvre à côté des leçons.
        if room == .home { room = .lessons }
        cancelOpening()
        if fresh { path = [] } else if path.isEmpty, let origin { path = [origin] }
        if path.last != place { path.append(place) }
        guard case .item(let id) = place, let item = item(id) else { return }
        if visible != place { opening = (place, DiagnosticJourney(.revision, "etude_lecon")) }
        open(item)
    }

    /// Leçon demandée, pas encore affichée : du toucher à la page dessinée.
    private var opening: (place: StudyPlace, journey: DiagnosticJourney)?
    /// Dernière fiche affichée. La leçon proposée d'office l'est sans être dans le chemin : la toucher n'ouvre rien.
    private var visible: StudyPlace?

    func shown(_ place: StudyPlace?) {
        visible = place
        if let opening {
            if opening.place == place { opening.journey.succeed("etude_lecon") } else { opening.journey.cancel("etude_lecon") }
        }
        opening = nil
    }

    /// La fiche n'est plus à l'écran : la rouvrir (depuis un examen, ou Étudier rouvert) est une ouverture.
    func hidden(_ place: StudyPlace?) { if visible == place { visible = nil } }

    private func cancelOpening() {
        opening?.journey.cancel("etude_lecon")
        opening = nil
    }

    /// La leçon de ses manuels ouverte en dernier et pas finie ; sinon la prochaine à faire.
    func resumed(_ level: String, _ grammar: GrammarModel) -> StudyItem? {
        let started = GrammarBook.levels.flatMap { shelf.items[$0] ?? [] }.filter { $0.book != nil && status($0, grammar) == .started }
        return started.max { (progress.lessons[$0.id]?.opened ?? .distantPast) < (progress.lessons[$1.id]?.opened ?? .distantPast) } ?? next(level, grammar)
    }

    /// Première leçon pas encore faite, dans l'ordre des livres.
    func next(_ level: String, after: String? = nil, _ grammar: GrammarModel) -> StudyItem? {
        let items = shelf.items[level] ?? [], start = after.flatMap { id in items.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        return (items[start...] + items[..<start]).first { status($0, grammar) != .done && $0.id != after }
    }

    private func open(_ item: StudyItem) {
        guard progress.lessons[item.id]?.opened == nil else { return }
        update { $0.lessons[item.id, default: .init()].opened = Date() }
    }

    /// « Je connais déjà » : la leçon et la fiche qui l'explique, d'un seul geste.
    func toggleKnown(_ item: StudyItem, _ grammar: GrammarModel) {
        let known = !isKnown(item, grammar)
        update { $0.lessons[item.id, default: .init()].known = known }
        if let point = item.explained, grammar.known.contains(point.id) != known { grammar.toggleKnown(point.id) }
    }

    /// Résultat des questions d'une leçon ; seul le meilleur est gardé.
    func finishPractice(_ item: StudyItem, right: Int, of total: Int) {
        let before = progress.lessons[item.id] ?? .init()
        guard total > 0, Double(right) / Double(total) >= Double(before.best) / Double(max(1, before.outOf)) else { return }
        update { $0.lessons[item.id, default: .init()].best = right; $0.lessons[item.id]?.outOf = total }
    }

    /// Faux : le suivi n'est pas écrit, le changement n'est qu'en mémoire.
    @discardableResult
    private func update(_ change: (inout StudyProgress) -> Void) -> Bool {
        readProgress()
        change(&progress)
        do { try saveProgress() } catch {
            Diagnostics.failure("etude_suivi_ecriture", zone: .revision, error: error, documentId: nil)
            return false
        }
        return true
    }

    // MARK: - Mots et kanjis

    func kanji(_ character: Character) -> (words: [String], lessons: [StudyItem])? {
        let found = Self.levels.compactMap { shelf.index[$0]?.kanji(character) }
        guard !found.isEmpty else { return nil }
        return (Self.unique(found.flatMap(\.words)), found.flatMap(\.lessons).compactMap(item))
    }

    /// Lecture et sens selon les livres, et les leçons où le mot est croisé, tous niveaux.
    func word(_ base: String) -> (reading: String, meaning: String, lessons: [StudyItem])? {
        StudyIndex.Word.merged(Self.levels.compactMap { shelf.index[$0]?.word(base) }).map { ($0.reading, $0.meaning, $0.lessons.compactMap(item)) }
    }

    /// Phrases du cours où ce mot est lu, dans une leçon ou partout ; jamais une phrase gardée pour l'examen.
    func sentences(with base: String, in lesson: String? = nil, limit: Int) -> [StudyExamples.Found] {
        shelf.examples.sentences(with: base, limit: limit) { book, sentence in
            let choices = choices(book.id)
            return (lesson == nil || lesson == StudyIndex.key(book: book.id, lesson: sentence.lesson)) && book.isUsable(sentence, choices) && !choices.reserved.contains(sentence.id)
        }
    }

    /// Kanjis de ces mots, dans l'ordre, une fois chacun.
    static func characters(_ words: [String]) -> [Character] {
        var seen: Set<Character> = []
        return words.joined().filter { ReaderCore.Furigana.isKanji($0) && $0 != "々" && seen.insert($0).inserted }.map { $0 }
    }

    private static let levels = GrammarBook.levels
    private static func unique(_ words: [String]) -> [String] {
        var seen: Set<String> = []
        return words.filter { seen.insert($0).inserted }
    }

    // MARK: - Examens

    /// Phrases d'un niveau : `known`, celles du cours, et `reserved`, celles gardées pour l'examen. `cards` : avec celles des fiches de l'app.
    func examSentences(_ level: String, cards: Bool) async -> (known: [ExamSentence], reserved: [ExamSentence]) {
        let analyzer = MorphologyService.shared.mecab, shelf = shelf
        return await Task.detached(priority: .userInitiated) {
            let points = cards ? GrammarBook.shared.points.filter { $0.level == level } : []
            func all(_ reserved: Bool) -> [ExamSentence] {
                shelf.unified.filter { $0.level == level }.flatMap { $0.examSentences(shelf.choices[$0.id] ?? StudyChoices(), reserved: reserved) }
                    + points.flatMap { $0.examSentences(reserved: reserved, tokens: analyzer.map { $0.tokens }) }
            }
            let shown = StudyBook.shown(shelf.unified.map { ($0, shelf.choices[$0.id] ?? StudyChoices()) })
            return (all(false), all(true).filter { !shown.contains($0.ja) })
        }.value
    }

    /// L'examen commencé, gardé à chaque réponse : l'app peut être fermée au milieu. Faux : pas enregistré, les réponses ne sont qu'en mémoire.
    @discardableResult
    func keep(_ attempt: ExamAttempt?) -> Bool {
        draft = attempt
        do {
            // Un ancien examen illisible n'est pas écrasé : il est mis de côté.
            if damaged.contains(Self.draftFile) { try Self.folder.setDraftAside() }
            damaged.remove(Self.draftFile)
            try Self.folder.saveDraft(attempt)
            isDraftUnsaved = false
        } catch {
            isDraftUnsaved = true
            Diagnostics.failure("etude_examen_ecriture", zone: .revision, error: error, documentId: nil, once: true)
        }
        return !isDraftUnsaved
    }

    /// Copie rendue, ou corrigée ensuite (« Ma réponse marchait aussi »). Faux : pas enregistrée.
    func save(_ attempt: ExamAttempt) -> Bool {
        let journey = DiagnosticJourney(.revision, "etude_examen_remise")
        do { try Self.folder.save(attempt) } catch {
            _ = journey.fail("etude_examen_ecriture", error)
            return false
        }
        _ = journey.succeed("etude_examen_remise")
        if let index = attempts.firstIndex(where: { $0.id == attempt.id }) { attempts[index] = attempt } else { attempts.insert(attempt, at: 0) }
        let now = attempt.finished ?? Date()
        return update { progress in
            // Un vieil examen corrigé aujourd'hui ne rend pas ses phrases plus anciennes.
            for question in attempt.questions { progress.asked[question.sentence.key] = max(progress.asked[question.sentence.key] ?? now, now) }
            for index in attempt.accepted { if let choice = attempt.answers[index] { progress.alsoRight[attempt.questions[index].id, default: []].insert(attempt.questions[index].choices[choice]) } }
        }
    }

    /// Écartée depuis l'examen, qui garde sa copie des phrases.
    func isRejected(_ sentence: ExamSentence) -> Bool {
        guard let book = sentence.book else { return false }
        return shelf.choices[book]?.rejected.contains(String(sentence.key.dropFirst(book.count + 1))) ?? false
    }

    func balance(_ level: String) -> ExamBalance { ExamBalance(attempts, level: level, isRejected: isRejected) }

    // MARK: - Ma base

    enum Verdict { case good, corrected(ja: String, reading: String), rejected }

    /// Faux : pas enregistré, rien n'a changé.
    func settle(_ sentence: StudySentence, of id: String, _ verdict: Verdict) async -> Bool {
        await enqueue { await self.settleNow(sentence, of: id, verdict) }.value
    }

    private func settleNow(_ sentence: StudySentence, of id: String, _ verdict: Verdict) async -> Bool {
        var changed = shelf
        // Relue entre-temps : ce choix portait sur un autre texte, la liste montre déjà le nouveau.
        guard let place = changed.books.firstIndex(where: { $0.id == id }), let index = changed.books[place].sentences.firstIndex(where: { $0.id == sentence.id }),
              changed.books[place].sentences[index].ja == sentence.ja else { return true }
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
            let book = changed.books[place], analyzer = MorphologyService.shared.mecab, draft = fixed
            changed.books[place].sentences[index] = await Task.detached(priority: .userInitiated) { ManualReader.checked(draft, in: book, tokens: analyzer.map { $0.tokens }) }.value
        }
        choices = changed.books[place].reserving(choices)
        do {
            if case .corrected = verdict { try Self.folder.save(changed.books[place], choices, isEdit: true) } else { try Self.folder.save(choices, for: id) }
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
        await enqueue {
            do { try Self.folder.remove(id) } catch {
                Diagnostics.failure("etude_livre_retrait", zone: .revision, error: error, documentId: id)
                return false
            }
            var changed = self.shelf
            changed.books.removeAll { $0.id == id }
            changed.choices[id] = nil
            await self.rebuild(changed)
            return true
        }.value
    }

    /// Fichier `.zip` de toute la base, dans un dossier temporaire que l'appelant efface.
    func export() async throws -> URL {
        let journey = DiagnosticJourney(.export, "etude_export")
        do {
            let url = try await enqueue {
                await Task.detached(priority: .userInitiated) { () throws -> URL in
                    let folder = try Self.temporaryFolder(), url = folder.appendingPathComponent("Ma base.zip")
                    do { try Self.folder.export(to: url) } catch {
                        Self.erase(folder)
                        throw error
                    }
                    return url
                }.result
            }.value.get()
            _ = journey.succeed("etude_export")
            return url
        } catch {
            _ = journey.fail("etude_export", error)
            throw error
        }
    }

    /// Base livrée dans l'app par `build_ipa.sh` ; absente d'une app publiée ou lancée depuis Xcode.
    private static let bundled: (card: BundledBase, archive: URL)? = {
        guard let card = Bundle.main.url(forResource: "base-etude", withExtension: "json"), let archive = Bundle.main.url(forResource: "base-etude", withExtension: "zip") else { return nil }
        do { return (try JSONDecoder().decode(BundledBase.self, from: Data(contentsOf: card)), archive) } catch {
            Diagnostics.failure("etude_base_fournie", zone: .revision, error: error, documentId: nil, once: true)
            return nil
        }
    }()
    /// `nil` : pas de base livrée, ou le kit n'est pas encore lu.
    var bundledState: BundledBase.State? { isOpen ? Self.bundled?.card.state(of: shelf.books) : nil }

    /// Le même import qu'un fichier choisi à la main : rien n'est écrasé, les choix et le suivi restent.
    func installBundled() async throws {
        guard !isInstalling, let archive = Self.bundled?.archive else { return }
        isInstalling = true
        defer { isInstalling = false }
        _ = try await add(archive, isExported: false)
    }

    /// `isExported` : base exportée par l'app, qui rend les choix et le suivi d'un fichier abîmé ; la base livrée n'en a pas.
    func add(_ archive: URL, isExported: Bool = true) async throws -> StudyFolder.Imported {
        let journey = DiagnosticJourney(.importation, "etude_import")
        let analyzer = MorphologyService.shared.mecab
        do {
            let added = try await enqueue {
                self.readProgress()
                var result = await Task.detached(priority: .userInitiated) { () throws -> StudyFolder.Imported in
                    let isScoped = archive.startAccessingSecurityScopedResource()
                    defer { if isScoped { archive.stopAccessingSecurityScopedResource() } }
                    let work = try Self.temporaryFolder()
                    defer { Self.erase(work) }
                    return try Self.folder.add(contentsOf: archive, work: work, correcting: Self.correcting(analyzer)) { Diagnostics.failure("etude_examens_lecture", zone: .revision, error: $0, documentId: nil, once: true) }
                }.result
                // Même interrompu, l'import a pu ajouter des livres.
                self.checked = [:]
                if case .success(let added) = result {
                    self.progress = self.progress.merging(added.progress)
                    do {
                        try self.saveProgress()
                        if isExported { self.setAside = 0 }
                    } catch { result = .failure(error) } // à refaire : l'import ne double rien
                }
                await self.readFolder()
                return result
            }.value.get()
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
