// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import MorphologyKit
import OCRKit
import ReaderCore
import SwiftUI

/// Dictionnaire en cahier (maquette validée par NOxygen59 le 26/12/2026) : quels mots, dans quel ordre, à quelle page. Ne lit que
/// les dictionnaires et les textes déjà lus des livres ; n'écrit que deux préférences (choix du haut, dernière page).
///
/// Invariant : `epoch` change dès que le découpage en pages change ; une page lue pour un ancien découpage est jetée.
@MainActor
final class NotebookModel: ObservableObject {
    enum Scope: String, CaseIterable { case all, common, mine }

    @Published private(set) var index: NotebookIndex?
    @Published private(set) var failure: String?
    @Published private(set) var scope = Scope(rawValue: UserDefaults.standard.string(forKey: "notebook.scope") ?? "") ?? .common
    /// Page visible (celle de gauche quand le cahier est ouvert sur deux pages), à partir de 0.
    @Published private(set) var page = 0
    @Published private(set) var sheets: [Int: [NotebookWord]] = [:]
    /// Mots des livres déjà lus par l'app ; `nil` pendant la lecture.
    @Published private(set) var inBooks: Set<Int32>?
    @Published private(set) var epoch = 0
    private(set) var perPage = 5
    private(set) var double = true
    /// Rangs des mots du choix en cours ; `nil` : tous.
    private var list: [Int32]?
    private var starred: [Int32] = []
    /// Mot demandé (réouverture, recherche) : la page se retrouve d'après lui si le nombre de mots par page change ensuite. Partir
    /// du premier mot de la page reculait d'une double page à chaque ouverture.
    private var wanted: Int?
    /// Lecture où rouvrir « Mes mots » quand les mots des livres arriveront ; `nil` dès que l'utilisateur va ailleurs.
    private var reopening: String?
    private var database: DictionaryDatabase?

    /// Dernier rangement, gardé pour rouvrir le Dictionnaire sans tout relire tant que rien n'a changé (le refaire prenait la moitié de
    /// l'attente, et relire les livres plusieurs secondes de calcul). Une vingtaine de Mo, rendus quand l'iPad manque de mémoire.
    @MainActor private final class Kept {
        /// Dictionnaires actifs (``contents(of:)``) et mots étoilés dont vient `index`.
        let source: [String]
        let index: NotebookIndex
        /// Empreinte des textes des livres, et rangs de leurs mots.
        var books: (texts: Int, words: Set<Int32>)?

        init(source: [String], index: NotebookIndex) { self.source = source; self.index = index }
    }
    private static var kept: Kept?
    private static let memoryWarning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                              object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { kept = nil }
    }

    /// Ce que valent les dictionnaires actifs : change dès que l'un d'eux est ajouté, retiré, coupé ou mis à jour.
    static func contents(of dictionary: DictionaryModel) -> String {
        let active = dictionary.activeTermDictionaryIds
        return dictionary.dictionaries.filter { active.contains($0.id ?? -1) }
            .map { "\($0.id ?? 0):\($0.termCount):\($0.revision)" }.joined(separator: ",")
    }

    /// Mots à montrer, et pages pour les montrer.
    var count: Int { list?.count ?? index?.count ?? 0 }
    var pageCount: Int { max(1, (count + perPage - 1) / perPage) }
    /// Un tour de page : deux pages, ou une seule en largeur étroite.
    var step: Int { double ? 2 : 1 }
    var canGoForward: Bool { page + step < pageCount }

    // MARK: Ouverture

    /// Range les mots, puis cherche ceux des livres. Annulée si l'écran se ferme ou si les dictionnaires changent.
    func open(_ dictionary: DictionaryModel, app: AppModel) async {
        guard let database = dictionary.database else { return }
        self.database = database
        let ids = dictionary.activeTermDictionaryIds, contents = Self.contents(of: dictionary)
        let journey = DiagnosticJourney(.dictionnaire, "cahier_ouverture")
        failure = nil
        let place: String?, arranged: Kept
        do {
            var saved: [(expression: String, reading: String)], found: Kept
            repeat {
                saved = Self.starredWords(dictionary)
                let source = [contents] + saved.map { $0.expression + "\u{1}" + $0.reading }
                if let kept = Self.kept, kept.source == source {
                    found = kept
                } else {
                    let work = Task.detached(priority: .userInitiated) { [saved] in try database.notebookIndex(dictionaryIds: ids, starred: saved) }
                    let index = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                    try Task.checkCancellation()
                    _ = Self.memoryWarning
                    found = Kept(source: source, index: index)
                    Self.kept = found
                }
                // Nom propre étoilé pendant ce temps : il manquerait au cahier. Un tour de plus l'y met.
            } while Self.starredWords(dictionary).contains { word in !saved.contains { $0 == word } && found.index.words([word]).isEmpty }
            place = self.index == nil ? UserDefaults.standard.string(forKey: "notebook.reading") : sheets[page]?.first?.reading
            arranged = found
            index = found.index
            inBooks = nil
            readStarred(dictionary)
            if scope == .common, found.index.common.isEmpty { scope = .all }
            arrange()
            if let place { go(to: place) }
            reopening = place
            journey.succeed("cahier_ouverture")
        } catch is CancellationError {
            journey.cancel("cahier_ouverture")
            return
        } catch {
            journey.fail("cahier_ouverture", error)
            failure = error.localizedDescription
            return
        }
        await readBooks(app, arranged)
        // Ouverture remplacée pendant la lecture des livres : c'est la suivante qui range.
        guard scope == .mine, !Task.isCancelled else { return }
        // Jusqu'ici, seules les étoiles étaient là : la dernière page se retrouve maintenant, sauf si l'on est allé ailleurs.
        arrange()
        if let reopening { go(to: reopening) }
    }

    private func readStarred(_ dictionary: DictionaryModel) {
        starred = index?.words(Self.starredWords(dictionary)) ?? []
    }

    private static func starredWords(_ dictionary: DictionaryModel) -> [(expression: String, reading: String)] {
        dictionary.notebook.saved.filter { $0.kind == .word }.map { ($0.expression, $0.reading) }
    }

    /// Mots des livres : la lecture IA de chaque page, ou à défaut son OCR, découpés par MeCab (« 塗って » compte pour 塗る).
    private func readBooks(_ app: AppModel, _ arranged: Kept) async {
        let index = arranged.index
        // Lexique ouvert dès le lancement : MeCab se charge encore, ses mots ne manquent pas pour autant.
        // Trente secondes au plus : une installation annulée laisse ses fichiers sans jamais les charger.
        for _ in 0..<150 where MorphologyService.shared.mecab == nil && MorphologyService.shared.state == .absent && UniDic.isInstalled(at: MorphologyService.directory) {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return } // seule erreur : l'annulation
        }
        guard let mecab = MorphologyService.shared.mecab else { inBooks = []; return }
        let trashed = app.trashedDocumentIds
        let documents = app.documents.filter { !trashed.contains($0.id) }.map { (id: $0.id, pages: $0.pageCount) }
        let database = app.database
        let known = arranged.books
        let work = Task.detached(priority: .utility) { () throws -> (texts: Int, words: Set<Int32>) in
            var texts: [String] = []
            for document in documents {
                let scanned = Self.scannedText(document.id, database) {
                    Diagnostics.failure("cahier_livre_lecture", zone: .dictionnaire, error: $0, documentId: document.id, once: true)
                }
                for page in 0..<document.pages {
                    try Task.checkCancellation()
                    guard let text = DocumentAITextStore.read(documentId: document.id, reader: ModelSpec.ovisocr2.id, page: page) ?? scanned[page] else { continue }
                    texts.append(text)
                }
            }
            // Mêmes pages qu'à la dernière ouverture : leurs mots aussi.
            if let known, known.texts == texts.hashValue { return known }
            var seen: Set<String> = []
            var words: [(expression: String, reading: String)] = []
            for text in texts {
                try Task.checkCancellation()
                for word in PageWordCandidates.words(mecab.tokens(text)) where seen.insert(word.expression + "\u{1}" + word.readingHint).inserted {
                    words.append((word.expression, word.readingHint))
                }
            }
            return (texts.hashValue, Set(index.words(writtenAs: words)))
        }
        guard let found = try? await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() }) else { return } // seule erreur : l'annulation
        guard !Task.isCancelled else { return }
        arranged.books = found
        inBooks = found.words
    }

    /// Texte OCR des pages d'un livre, au moteur préféré de la recherche. `text` : comment l'écrire (lignes, ou paragraphes).
    /// Une page abîmée est signalée à `failed` et ne fait pas perdre les autres.
    nonisolated static func scannedText(_ id: String, _ database: AppDatabase,
                                        text: (OCRPage) -> String = { $0.lines.map(\.text).joined(separator: "\n") },
                                        failed: (Error) -> Void) -> [Int: String] {
        let decoder = JSONDecoder()
        var best: [Int: (rank: Int, text: String)] = [:]
        do {
            for record in try database.ocrResults(documentId: id) {
                guard let rank = ReaderController.searchEngines.firstIndex(of: record.engine), rank < best[record.pageIndex]?.rank ?? .max else { continue }
                do { best[record.pageIndex] = (rank, text(try decoder.decode(OCRPage.self, from: record.json))) } catch { failed(error) }
            }
        } catch { failed(error) }
        return best.mapValues(\.text)
    }

    // MARK: Choix et découpage

    func choose(_ scope: Scope, dictionary: DictionaryModel) {
        guard scope != self.scope else { return }
        self.scope = scope
        reopening = nil
        UserDefaults.standard.set(scope.rawValue, forKey: "notebook.scope")
        readStarred(dictionary)
        arrange()
    }

    /// Place disponible : change le nombre de mots par page sans perdre l'endroit.
    func fit(perPage: Int, double: Bool) {
        guard perPage != self.perPage || double != self.double else { return }
        let anchor = wanted ?? word(at: page * self.perPage)
        self.perPage = perPage
        self.double = double
        restart(at: anchor)
    }

    /// Refait la liste du choix en cours et reste au même endroit de l'alphabet.
    private func arrange() {
        let anchor = word(at: page * perPage)
        switch scope {
        case .all: list = nil
        case .common: list = index?.common ?? []
        case .mine: list = Array((inBooks ?? []).union(starred)).sorted()
        }
        restart(at: anchor)
    }

    private func restart(at word: Int?) {
        epoch += 1
        sheets = [:]
        page = 0
        wanted = nil
        if let word { show(word) }
    }

    /// Rang dans l'index du mot placé à `position` dans la liste.
    private func word(at position: Int) -> Int? {
        guard index != nil, position >= 0, position < count else { return nil }
        return list.map { Int($0[position]) } ?? position
    }

    // MARK: Pages

    /// Flèches de la barre et du clavier.
    func turn(forward: Bool) {
        guard forward ? canGoForward : page > 0 else { return }
        go(toPage: page + (forward ? step : -step))
    }

    func go(toPage target: Int) {
        reopening = nil
        move(toPage: target)
    }

    private func move(toPage target: Int) {
        wanted = nil
        let last = max(0, pageCount - 1)
        page = min(max(0, target), last) / step * step
        remember()
    }

    /// Ouvre à cette lecture, comme on ouvrirait un dictionnaire papier.
    func go(to reading: String) {
        guard let index else { return }
        let position = min(index.position(of: reading, in: list), max(0, count - 1))
        go(toPage: position / perPage)
        wanted = word(at: position)
    }

    /// Ouvre à la page de ce mot, ou là où il serait s'il n'est pas dans le choix en cours.
    func show(expression: String, reading: String) {
        reopening = nil
        if let word = index?.words([(expression, reading)]).first { show(Int(word)) }
    }

    private func show(_ word: Int) {
        var position = word
        if let list {
            var low = 0, high = list.count
            while low < high {
                let middle = (low + high) / 2
                if Int(list[middle]) < word { low = middle + 1 } else { high = middle }
            }
            position = low
        }
        move(toPage: min(position, max(0, count - 1)) / perPage)
        wanted = word
    }

    /// Lettre du dernier mot visible : intercalaire allumé, et repère pendant qu'on fait glisser la barre. Le dernier, car une
    /// lettre commence souvent au milieu des pages ouvertes : toucher た doit allumer た.
    func letter(ofPage page: Int) -> (kana: Character, tab: Int)? {
        guard let index, let word = word(at: min(count, (page / step * step + step) * perPage) - 1) else { return nil }
        return (index.letter(of: word), index.tab(of: word))
    }

    /// Lit les pages ouvertes, puis leurs voisines : une feuille qui tourne montre déjà ses mots. Chaque groupe s'annonce en une
    /// fois : toute annonce refait les feuilles affichées.
    func loadAround() async {
        guard let index, let database else { return }
        let epoch = epoch, center = page, languages = Self.languages
        for group in [Array(center..<center + step), [center + 2, center + 3, center - 1, center - 2, center + 1]] {
            let wanted = group.filter { $0 >= 0 && $0 < pageCount && sheets[$0] == nil }
            guard !wanted.isEmpty else { continue }
            let words = wanted.map { page in (page * perPage..<min(count, (page + 1) * perPage)).compactMap(word(at:)) }
            do {
                let work = Task.detached(priority: .userInitiated) { try words.map { try database.notebookWords($0, in: index, languages: languages) } }
                let found = try await work.value
                guard epoch == self.epoch, !Task.isCancelled else { return }
                sheets = sheets.filter { abs($0.key - center) <= 8 }.merging(zip(wanted, found)) { $1 }
            } catch {
                Diagnostics.failure("cahier_page_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true)
                guard epoch == self.epoch else { return }
                failure = error.localizedDescription
                return
            }
        }
        remember()
    }

    private func remember() {
        if let reading = sheets[page]?.first?.reading { UserDefaults.standard.set(reading, forKey: "notebook.reading") }
    }

    /// Langue de l'app d'abord, puis ce que les dictionnaires savent dire.
    private static var languages: [LexiconLanguage] {
        switch Bundle.main.preferredLocalizations.first {
        case "en": return [.english, .french]
        case "zh-Hans": return [.chinese, .english, .french]
        default: return [.french, .english]
        }
    }
}
