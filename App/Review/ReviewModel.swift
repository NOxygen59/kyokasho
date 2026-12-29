// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import Foundation
import ReaderCore
import ReviewKit
import UIKit

/// Cartes de révision côté app : base `Review/`, réglages, ajout depuis le dictionnaire.
@MainActor
final class ReviewModel: ObservableObject {
    let store: ReviewStore
    let persistentStorageAvailable: Bool
    private let appDatabase: AppDatabase

    @Published private(set) var counts = ReviewStore.Counts()
    @Published private(set) var decks: [Deck] = []
    @Published private(set) var templates: [NoteTemplate] = []
    /// Clés (`mot|lecture`) des cartes existantes, pour afficher ✓ dans les listes.
    @Published private(set) var keys: Set<String> = []
    @Published var settings: ReviewSettings {
        didSet {
            guard settings != oldValue else { return }
            // E3 site 1 (ReaderCore) : échec → rien n'est écrit, comme avant, et une ligne.
            appDatabase.saveSetting(settings, forKey: "review.settings", step: "cartes_reglages_non_enregistres", zone: .cartes)
            refresh()
        }
    }

    enum AddResult: Equatable { case added, duplicate, failed }

    /// Canal d'erreur affiché par l'app (`AppModel.lastError`), posé par `AppModel` : seul l'échec d'écriture d'une carte
    /// l'utilise (classe (c), AV-DIAG-005 AV5-03).
    var onError: ((String) -> Void)?

    init(appDatabase: AppDatabase) {
        self.appDatabase = appDatabase
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = support.appendingPathComponent("Kyokasho/Review", isDirectory: true)
        // Dernier recours : base en mémoire plutôt que de planter.
        var openError: Error?
        if !LibraryBackupService.restoreBlocked, let opened = { do { return try ReviewStore.open(directory: directory) }
                                                               catch { openError = error; return nil } }() {
            store = opened
            persistentStorageAvailable = true
        } else {
            // Revue DeepSeek Cartes E1 (n°3) : jamais en silence. Rien n'est effacé sur le disque ; l'accueil le dit.
            if let openError { Diagnostics.error("base des cartes illisible : \(Diagnostics.describe(openError))", "cartes") }
            store = try! ReviewStore.inMemory()
            persistentStorageAvailable = false
        }
        // E3 site 2 (ReaderCore) : clé absente → défaut en silence ; lecture ou JSON illisible → défaut et une ligne.
        settings = appDatabase.loadSetting(ReviewSettings.self, forKey: "review.settings", default: ReviewSettings(),
                                           step: "cartes_reglages_illisibles", zone: .cartes)
        refresh()
    }

    func refresh() {
        // E3 sites 3 à 5 (ReviewKit) : mêmes lectures, mêmes replis, une ligne par lancement et par cause.
        decks = ReviewStoreReads.decks(store)
        templates = ReviewStoreReads.templates(store)
        counts = ReviewStoreReads.counts(store, settings: settings)
    }

    /// Met à jour `keys` pour une liste de mots affichés dans le dictionnaire.
    func loadKeys(_ candidates: [String]) {
        let found = ReviewStoreReads.existingKeys(store, candidates) // E3 site 6
        // Annoncer des cartes déjà connues redessinait l'accueil à chaque page du Dictionnaire tournée.
        if !keys.isSuperset(of: found) { keys.formUnion(found) }
    }

    /// Carte supprimée : le mot redevient ajoutable (＋).
    func forgetKey(_ key: String) { keys.remove(key) }

    var defaultDeckId: Int64? { settings.defaultDeckId.flatMap { id in decks.first { $0.id == id }?.id } ?? decks.first?.id }
    var defaultTemplate: NoteTemplate? {
        settings.defaultTemplateId.flatMap { id in templates.first { $0.id == id } } ?? templates.first
    }

    /// Cartes en cours d'ajout (audio en téléchargement) : un double clic ne crée pas de doublon.
    private var pending: Set<String> = []

    /// Ajout depuis le dictionnaire : le doublon se voit tout de suite, l'audio est cherché ensuite.
    /// Renvoie un message à afficher, ou `nil`.
    func add(_ term: TermResult, sentence: String?, source: String?, image: Data?, documentId: String?, page: Int?,
             dictionary: DictionaryModel) -> String? {
        let key = StudyCard.key(expression: term.expression, reading: term.reading)
        // Avant les autres contrôles, et sans toucher à `keys` : `addCard` prendrait l'ajout en cours pour un doublon et ne
        // créerait aucune carte.
        if pending.contains(key) { return String(localized: "Carte en cours d'ajout…") }
        if keys.contains(key)
            || ReviewStoreReads.cardExists(store, key: key, step: "cartes_doublon_lecture") { // E3 site 7
            keys.insert(key)
            return String(localized: "Déjà dans tes cartes")
        }
        pending.insert(key)
        let wantsAudio = settings.includeAudio
        Task {
            let audio = wantsAudio ? await dictionary.audioData(term: term.expression, reading: term.reading) : nil
            addCard(term: term, sentence: sentence, source: source, imageData: image, audio: audio,
                    documentId: documentId, page: page)
            pending.remove(key)
        }
        return nil
    }

    /// Le lot reste dans Kyōkasho, exportable en Anki depuis le document.
    /// Une seule transaction hors du fil principal, puis un seul rafraîchissement.
    func addPageCards(_ fields: [[String: String]], documentId: String, page: Int) async throws -> Int {
        guard let deckId = defaultDeckId, let templateId = defaultTemplate?.id else {
            throw NSError(domain: "Kyokasho.Cartes", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Choisis un paquet et un modèle dans les réglages des cartes.")])
        }
        let cards = fields.map { fields in
            StudyCard(deckId: deckId, templateId: templateId,
                      key: StudyCard.key(expression: fields["Mot"] ?? "", reading: fields["Lecture"] ?? ""),
                      fields: fields, tags: ["kyokasho", "lexique"], sourceDocumentId: documentId, sourcePage: page)
        }
        let store = store
        let added = try await Task.detached(priority: .userInitiated) { try store.addMissing(cards) }.value
        keys.formUnion(cards.map(\.key))
        refresh()
        return added
    }

    /// Ajoute une carte. `imageData` (JPEG) et `audio` vont dans les médias selon les réglages.
    @discardableResult
    func addCard(term: TermResult, sentence: String?, source: String?, imageData: Data?, audio: (Data, String)?,
                 documentId: String?, page: Int?) -> AddResult {
        let key = StudyCard.key(expression: term.expression, reading: term.reading)
        if keys.contains(key) {
            keys.insert(key)
            return .duplicate
        }
        // E3 sites 8 à 11 (ReviewKit) : même ordre qu'avant — doublon en base, garde paquet/modèle, image, audio, carte.
        let template = defaultTemplate
        switch ReviewCardWriter.write(store: store, key: key,
                                      makeFields: { CardFields.make(term: term, sentence: sentence, source: source) },
                                      deckId: defaultDeckId, templateId: template?.id,
                                      image: settings.includeImage ? imageData : nil,
                                      audio: settings.includeAudio ? audio : nil, tags: ["kyokasho"],
                                      documentId: documentId, page: page) {
        case .duplicate:
            keys.insert(key)
            return .duplicate
        case .noDeckOrTemplate:
            return .failed
        case .writeFailed:
            onError?(String(localized: "La carte n'a pas pu être enregistrée.")) // classe (c)
            return .failed
        case .added(let card):
            keys.insert(key)
            if settings.sendToAnkiMobile, let template,
               let url = AnkiExport.ankiMobileURL(fields: card.fields, fieldNames: template.fieldNames,
                                                  noteType: settings.ankiMobileNoteType, deck: settings.ankiMobileDeck,
                                                  tags: card.tags) {
                UIApplication.shared.open(url)
            }
            refresh()
            return .added
        }
    }
}
