// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import Combine
import DiagnosticKit
import DictionaryKit
import Foundation
import ReaderCore

/// Dictionnaires de l'app : base, import en tâche de fond, recherche, profils, audio.
@MainActor
final class DictionaryModel: ObservableObject {
    struct SavedEntry: Codable, Hashable, Identifiable {
        enum Kind: String, Codable { case word, kanji }
        var kind: Kind
        var expression: String
        var reading: String
        var id: String { kind.rawValue + "|" + expression + "|" + reading }
    }

    struct Notebook: Codable, Equatable {
        var saved: [SavedEntry] = []
        var recent: [SavedEntry] = []
    }

    let database: DictionaryDatabase?
    let translator: Translator?
    private let appDatabase: AppDatabase
    /// Dossier des fichiers audio locaux (visible dans l'app Fichiers : Kyōkasho › Audio).
    let audioFolder: URL

    @Published private(set) var dictionaries: [DictionaryInfo] = []
    @Published private(set) var importState: ImportState?
    @Published private(set) var notebook: Notebook {
        didSet {
            guard notebook != oldValue else { return }
            appDatabase.saveSetting(notebook, forKey: "dictionary.notebook", step: "dictionnaire_carnet_non_enregistre", zone: .dictionnaire)
        }
    }
    @Published var profiles: DictionaryProfiles {
        didSet {
            guard profiles != oldValue else { return }
            appDatabase.saveSetting(profiles, forKey: "dictionary.profiles", step: "dictionnaire_profils_non_enregistres", zone: .dictionnaire)
        }
    }
    @Published var lastError: String?
    /// La base n'a pas pu être ouverte (hors restauration bloquée) : `AppModel` l'affiche au lancement (classe (c),
    /// AV-DIAG-006 AV6-03).
    let openFailed: Bool

    struct ImportState: Equatable {
        var fileName: String
        var step: String
        var fraction: Double
    }

    private var importTask: Task<Void, Never>?
    private var player: AVAudioPlayer?

    var profile: DictionaryProfile {
        get { profiles.active }
        set { profiles.active = newValue }
    }

    var lookupOptions: LookupOptions {
        var options = profile.lookup
        options.excludedDictionaryIds.formUnion(BundledLexicon.excludedDictionaryIds(in: dictionaries, language: BundledLexicon.selectedLanguage))
        // Le dictionnaire français → français ne répond qu'aux mots français (`frenchLookupOptions`), jamais au japonais,
        // ni à la recherche par début de mot ou au Lexique (PLAN-DICO-FR-001).
        options.excludedDictionaryIds.formUnion(FrenchLookup.dictionaryIds(in: dictionaries))
        return options
    }

    /// Réglages d'une recherche française : seuls les dictionnaires français → français, s'ils sont installés et activés
    /// dans le profil ; `nil` sans eux (le mot touché passe alors par la recherche habituelle).
    var frenchLookupOptions: LookupOptions? {
        FrenchLookup.lookupOptions(base: profile.lookup, dictionaries: dictionaries)
    }

    var hasTermDictionaries: Bool {
        hasUsableDictionary(excluding: lookupOptions.excludedDictionaryIds)
    }

    /// Porte de la bulle : un dictionnaire japonais **ou** français → français répond au mot touché. Furigana, analyse
    /// et Lexique restent sur `hasTermDictionaries` : le français n'y sert pas (relecture GLM, PLAN-DICO-FR-001).
    var hasLookupDictionaries: Bool {
        hasTermDictionaries || frenchLookupOptions.map { hasUsableDictionary(excluding: $0.excludedDictionaryIds) } == true
    }

    private func hasUsableDictionary(excluding excluded: Set<Int64>) -> Bool {
        dictionaries.contains { $0.enabled && $0.termCount > 0 && !excluded.contains($0.id ?? -1) }
    }

    init(appDatabase: AppDatabase) {
        self.appDatabase = appDatabase
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kyokasho", isDirectory: true)
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        audioFolder = documents.appendingPathComponent("Audio", isDirectory: true)
        DictionaryOperations.createFolder(audioFolder) // E3 site 3
        // Restauration inachevée (#51) : ne rien créer à la place de la bibliothèque mise de côté (ni tentative, ni ligne).
        let db = LibraryBackupService.restoreBlocked ? nil
            : DictionaryOperations.open(directory: support.appendingPathComponent("Dictionaries", isDirectory: true)) // E3 site 4
        openFailed = !LibraryBackupService.restoreBlocked && db == nil
        database = db
        translator = db.map { Translator(database: $0) }
        profiles = appDatabase.loadSetting(DictionaryProfiles.self, forKey: "dictionary.profiles", default: DictionaryProfiles(),
                                           step: "dictionnaire_profils_illisibles", zone: .dictionnaire)
        notebook = appDatabase.loadSetting(Notebook.self, forKey: "dictionary.notebook", default: Notebook(),
                                           step: "dictionnaire_carnet_illisible", zone: .dictionnaire)
        reload()
    }

    func reload() {
        dictionaries = database.map { DictionaryOperations.dictionaries($0) } ?? [] // E3 site 7
        translator?.invalidate()
    }

    // MARK: Import

    func importDictionaries(_ urls: [URL]) {
        guard let database, importTask == nil else { return }
        importTask = Task.detached(priority: .userInitiated) { [weak self] in
            for url in urls {
                if Task.isCancelled { break }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let name = url.lastPathComponent
                await MainActor.run { self?.importState = ImportState(fileName: name, step: String(localized: "Ouverture"), fraction: 0) }
                var lastReport = Date.distantPast
                do {
                    try DictionaryOperations.importFile(url, into: database, step: "dictionnaire_import") { p in // E4 L6
                        // Pas plus de 10 mises à jour d'écran par seconde.
                        guard Date().timeIntervalSince(lastReport) > 0.1 || p.fraction >= 1 else { return }
                        lastReport = Date()
                        Task { @MainActor in self?.importState = ImportState(fileName: name, step: p.step, fraction: p.fraction) }
                    }
                } catch {
                    await MainActor.run { self?.lastError = "\(name) : \(error.localizedDescription)" }
                }
            }
            await MainActor.run {
                self?.importState = nil
                self?.importTask = nil
                self?.reload()
            }
        }
    }

    func cancelImport() {
        importTask?.cancel()
    }

    func delete(_ dictionary: DictionaryInfo) {
        guard let database, let id = dictionary.id else { return }
        importState = ImportState(fileName: dictionary.title, step: String(localized: "Suppression"), fraction: 0)
        Task.detached(priority: .userInitiated) { [weak self] in
            let deleted = DictionaryOperations.delete(database, id: id, step: "dictionnaire_suppression_echec") // E3 site 8
            await MainActor.run {
                self?.importState = nil
                if !deleted { self?.lastError = String(localized: "Le dictionnaire n'a pas pu être supprimé.") } // classe (c)
                self?.reload()
            }
        }
    }

    func setEnabled(_ dictionary: DictionaryInfo, _ enabled: Bool) {
        guard let id = dictionary.id else { return }
        if let database { DictionaryOperations.setEnabled(database, enabled, id: id) } // E3 site 9
        reload()
    }

    static let firstLanguageKey = "dictionary.firstLanguage"

    /// Langue des définitions qui passe en premier (#50, D2) : réordonne les dictionnaires du catalogue.
    func applyFirstLanguage() {
        let raw = UserDefaults.standard.string(forKey: Self.firstLanguageKey) ?? CatalogEntry.Language.french.rawValue
        let first = CatalogEntry.Language(rawValue: raw) ?? .french
        let list = dictionaries
        let order = DictionaryCatalog.ordered(titles: list.map(\.title), first: first)
        guard order != Array(list.indices) else { return }
        if let database { // E3 site 10
            DictionaryOperations.setOrder(database, order.compactMap { list[$0].id }, step: "dictionnaire_ordre_langue_non_enregistre")
        }
        reload()
    }

    func move(from source: IndexSet, to destination: Int) {
        var list = dictionaries
        list.move(fromOffsets: source, toOffset: destination)
        if let database { DictionaryOperations.setOrder(database, list.compactMap(\.id), step: "dictionnaire_ordre_non_enregistre") } // E3 site 11
        reload()
    }

    // MARK: Recherche (hors du fil principal)

    func lookup(_ text: String) async -> [TermResult] {
        guard let translator else { return [] }
        // Un mot français touché (traduction, définition en français) va au dictionnaire français → français s'il est là.
        if FrenchLookup.isFrenchQuery(text), let options = frenchLookupOptions {
            let french = await Task.detached(priority: .userInitiated) {
                DictionaryOperations.findTerms(translator, text, options: options,
                                               find: { try $0.findFrenchTerms($1, options: $2) }) // E3 site 12, PLAN-DICO-FR-001
            }.value
            // Mot absent du français (« USB » dans un texte japonais) : la recherche habituelle garde sa chance (relecture GLM).
            if !french.isEmpty { return french }
        }
        let options = lookupOptions
        return await Task.detached(priority: .userInitiated) {
            DictionaryOperations.findTerms(translator, text, options: options) // E3 site 12
        }.value
    }

    /// Dictionnaires de mots réellement consultés : activés, avec des termes, et variante de langue du lexique fourni
    /// retenue. **Une seule règle** pour la recherche par début de mot et pour le Lexique (PLAN-LEX-001, DEC-06) :
    /// un dictionnaire désactivé ou en cours d'import (`termCount == 0`) n'apparaît dans aucun des deux.
    var activeTermDictionaryIds: Set<Int64> {
        Set(dictionaries.filter { $0.enabled && $0.termCount > 0
            && !lookupOptions.excludedDictionaryIds.contains($0.id ?? -1) }.compactMap(\.id))
    }

    func words(startingWith prefix: String) async -> [DictionaryWord] {
        guard let database else { return [] }
        let ids = activeTermDictionaryIds
        return await Task.detached(priority: .userInitiated) {
            DictionaryOperations.words(database, startingWith: prefix, dictionaryIds: ids) // E3 site 13
        }.value
    }

    /// Une page du Lexique (PLAN-LEX-001, E2), lue hors du fil principal. Annuler la tâche appelante arrête la
    /// lecture entre deux lignes (`CancellationError`) : une recherche modifiée ou un écran fermé ne laisse rien tourner.
    func lexiconPage(after cursor: LexiconCursor?, prefix: String) async throws -> LexiconPage {
        guard let database else { return LexiconPage() }
        let ids = activeTermDictionaryIds
        let work = Task.detached(priority: .userInitiated) {
            try database.lexiconPage(dictionaryIds: ids, after: cursor, prefix: prefix, limit: LexiconFeed.pageSize)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// Mots enregistrés d'une étoile, tels que le Lexique les affiche (filtre « Mes mots »), lus hors du fil principal
    /// dans les mêmes dictionnaires que la liste. Un mot enregistré absent de ces dictionnaires n'est pas renvoyé.
    func savedLexiconWords() async throws -> [LexiconWord] {
        guard let database else { return [] }
        let ids = activeTermDictionaryIds
        let entries = notebook.saved.filter { $0.kind == .word }.map { (expression: $0.expression, reading: $0.reading) }
        let work = Task.detached(priority: .userInitiated) {
            try database.lexiconWords(dictionaryIds: ids, entries: entries)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    func isSaved(_ entry: SavedEntry) -> Bool { notebook.saved.contains(entry) }

    func toggleSaved(_ entry: SavedEntry) {
        if let index = notebook.saved.firstIndex(of: entry) {
            notebook.saved.remove(at: index)
        } else {
            notebook.saved.insert(entry, at: 0)
        }
    }

    func remember(_ entry: SavedEntry) {
        notebook.recent.removeAll { $0 == entry }
        notebook.recent.insert(entry, at: 0)
        if notebook.recent.count > 80 { notebook.recent.removeLast(notebook.recent.count - 80) }
    }

    func kanji(_ character: String) async -> KanjiResult? {
        guard let translator else { return nil }
        return await Task.detached(priority: .userInitiated) { DictionaryOperations.findKanji(translator, character) }.value // E3 site 14
    }

    /// - Parameter cancellable: pour l'affichage seulement : une tâche annulée (page quittée) arrête le calcul et
    ///   reçoit un découpage partiel, qu'elle doit jeter. La relecture OCR et l'analyse, qui en déduisent des
    ///   données, gardent le découpage complet.
    func segment(_ text: String, cancellable: Bool = false) async -> [Translator.Segment] {
        guard let translator else { return [] }
        let options = lookupOptions
        let work = Task.detached(priority: .utility) { DictionaryOperations.segment(translator, text, options: options) } // E3 site 15
        guard cancellable else { return await work.value }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    func renderer(canAddCards: Bool = false, added: Set<String> = []) -> GlossaryRenderer {
        var options = profile.display
        options.canAddCards = canAddCards
        let translator = translator
        var renderer = GlossaryRenderer(options: options, inflectionName: { id in translator?.inflectionName(id) ?? id })
        renderer.addedTermIds = added
        renderer.palette = Theme.cssPalette
        return renderer
    }

    // MARK: Audio

    enum AudioResult { case played, notFound }

    /// Essaie les sources dans l'ordre du profil ; en ligne seulement à ta demande (bouton ▶︎).
    @discardableResult
    func playAudio(term: String, reading: String) async -> AudioResult {
        guard let (data, _) = await audioData(term: term, reading: reading), play(data) else { return .notFound }
        return .played
    }

    /// Premier enregistrement trouvé (sources dans l'ordre du profil) et son extension (mp3 par défaut).
    func audioData(term: String, reading: String) async -> (Data, String)? {
        for source in profile.audioSources where source.enabled {
            for candidate in source.resolve(term: term, reading: reading) {
                let data: Data?
                var ext = (candidate as NSString).pathExtension.lowercased()
                switch source.kind {
                case .localFolder:
                    // Lecture du disque hors du fil principal (le popup reste fluide).
                    let file = audioFolder.appendingPathComponent(candidate)
                    data = await Task.detached(priority: .userInitiated) { DictionaryOperations.readLocalAudio(file) }.value // E3 site 16
                case .url:
                    guard let url = URL(string: candidate) else { continue }
                    ext = url.pathExtension.lowercased()
                    data = await Self.download(url)
                }
                if let data, await Task.detached(priority: .userInitiated, operation: { AVAudioPlayerCheck.isPlayable(data) }).value {
                    return (data, ["mp3", "m4a", "ogg", "opus", "wav", "aac"].contains(ext) ? ext : "mp3")
                }
            }
        }
        return nil
    }

    /// E3 site 17 (DictionaryKit) : mêmes règles qu'avant (délai, cache, HTTP 200, taille, faux enregistrement).
    nonisolated static func download(_ url: URL) async -> Data? {
        await DictionaryOperations.downloadAudio(url)
    }

    private func play(_ data: Data) -> Bool {
        // E3 site 18 (iOS seulement) : sa panne n'empêche pas la tentative de lecture.
        DiagnosticAttempt.run("dictionnaire_audio_session", zone: .dictionnaire, filter: .shared) {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        }
        guard let player = DictionaryOperations.player(data: data) else { return false } // E3 site 19
        self.player = player
        return player.play()
    }
}

/// Un fichier est gardé seulement si AVAudioPlayer sait le lire (évite les pages d'erreur HTML).
enum AVAudioPlayerCheck {
    static func isPlayable(_ data: Data) -> Bool { (try? AVAudioPlayer(data: data)) != nil }
}
