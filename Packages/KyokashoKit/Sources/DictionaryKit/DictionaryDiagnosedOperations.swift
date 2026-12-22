// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import DiagnosticKit
import Foundation

/// Opérations des dictionnaires à repli silencieux, **déplacées telles quelles** depuis `DictionaryModel` et
/// `DictionaryCatalogService` (app) pour être testées (PLAN-DIAG-001 E3 tranche 5, avenant AV-DIAG-006, inventaire
/// `E3-T5-INVENTAIRE-DICTIONNAIRES-v2.md`). Chaque fonction garde l'appel d'origine et le même repli ; seule une vraie
/// erreur émet un événement `repli` (zone `dictionnaire`, sans référence ; jamais un mot, une lecture, un titre, un nom
/// de fichier audio, une URL ni un chemin). L'annulation n'est jamais un repli. Les paramètres d'appel valent l'appel réel
/// par défaut ; un test les remplace par une fermeture qui compte puis appelle ce même appel.
public enum DictionaryOperations {
    public typealias Report = (DiagnosticEvent) -> Void
    public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    /// Annulation d'une tâche ou d'un téléchargement : comportement normal, pas un repli.
    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Construit l'événement avec l'erreur du `catch` (hors annulation), l'admet par le filtre si le site est plafonné,
    /// puis le transmet.
    static func fallback(_ step: StaticString, _ error: Error, filter: DiagnosticOnceFilter?, report: Report) {
        guard !isCancellation(error) else { return }
        let event = DiagnosticEvent.fallback(step, zone: .dictionnaire, error: error, ref: nil)
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }

    // MARK: Base et liste (sites 3, 4, 7 à 11, 22, 23)

    /// Site 3 : dossier des enregistrements audio (dossiers intermédiaires compris).
    public static func createFolder(_ url: URL, report: Report = center,
                                    create: (URL) throws -> Void = {
                                        try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: true)
                                    }) {
        do { try create(url) } catch { fallback("dictionnaire_dossier_audio", error, filter: nil, report: report) }
    }

    /// Site 4 (classe (c)) : base des dictionnaires, ou `nil` sans effacement ni base de secours.
    public static func open(directory: URL, report: Report = center,
                            open: (URL) throws -> DictionaryDatabase = { try DictionaryDatabase.open(directory: $0) })
        -> DictionaryDatabase? {
        do { return try open(directory) } catch {
            fallback("dictionnaire_base_ouverture", error, filter: nil, report: report)
            return nil
        }
    }

    /// Site 7, plafonné : dictionnaires installés.
    public static func dictionaries(_ database: DictionaryDatabase, filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                    read: (DictionaryDatabase) throws -> [DictionaryInfo] = { try $0.dictionaries() })
        -> [DictionaryInfo] {
        do { return try read(database) } catch {
            fallback("dictionnaire_liste_lecture", error, filter: filter, report: report)
            return []
        }
    }

    /// Sites 8 (classe (c)) et 22 : suppression. La suppression n'est **pas atomique** (lots puis ligne) : en cas
    /// d'échec, l'état peut être partiel ; rien n'est rattrapé ni réparé ici. Renvoie `false` si une erreur a remonté.
    public static func delete(_ database: DictionaryDatabase, id: Int64, step: StaticString, report: Report = center,
                              remove: (DictionaryDatabase, Int64) throws -> Void = { try $0.deleteDictionary(id: $1) }) -> Bool {
        do { try remove(database, id); return true } catch {
            fallback(step, error, filter: nil, report: report)
            return false
        }
    }

    /// Site 9 : activation d'un dictionnaire.
    public static func setEnabled(_ database: DictionaryDatabase, _ enabled: Bool, id: Int64, report: Report = center,
                                  write: (DictionaryDatabase, Bool, Int64) throws -> Void = { try $0.setEnabled($1, dictionaryId: $2) }) {
        do { try write(database, enabled, id) } catch {
            fallback("dictionnaire_activation_non_enregistree", error, filter: nil, report: report)
        }
    }

    /// Sites 10, 11 et 23 : ordre des dictionnaires ; l'étape dit lequel.
    public static func setOrder(_ database: DictionaryDatabase, _ ids: [Int64], step: StaticString, report: Report = center,
                                write: (DictionaryDatabase, [Int64]) throws -> Void = { try $0.setOrder($1) }) {
        do { try write(database, ids) } catch { fallback(step, error, filter: nil, report: report) }
    }

    // MARK: Installation d'un fichier (PLAN-DIAG-001 E4, lot L6, `E4-L6-CONTRAT.md`)

    /// Importe un zip et dit au journal comment cela s'est terminé : une racine `step` sans référence, ouverte avant
    /// l'import, fermée sur son résultat. Même appel et même erreur relancée que `DictionaryImporter` ;
    /// `ImportError.cancelled` (« Annuler ») est `annule`, pas une panne. Jamais un titre, un nom de fichier ni un mot.
    @discardableResult
    public static func importFile(_ url: URL, into database: DictionaryDatabase, step: StaticString,
                                  make: (StaticString) -> DiagnosticJourney = { DiagnosticJourney(.dictionnaire, $0) },
                                  progress: (DictionaryImporter.Progress) -> Void) throws -> DictionaryInfo {
        let journey = make(step)
        do {
            let info = try DictionaryImporter(database: database).importDictionary(at: url, progress: progress)
            journey.succeed(step)
            return info
        } catch {
            if case DictionaryImporter.ImportError.cancelled = error { journey.cancel(step) } else { journey.fail(step, error) }
            throw error
        }
    }

    // MARK: Recherche (sites 12 à 15), plafonnée

    public static func findTerms(_ translator: Translator, _ text: String, options: LookupOptions,
                                 filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                 find: (Translator, String, LookupOptions) throws -> [TermResult] = { try $0.findTerms($1, options: $2) })
        -> [TermResult] {
        do { return try find(translator, text, options) } catch {
            fallback("dictionnaire_recherche", error, filter: filter, report: report)
            return []
        }
    }

    public static func words(_ database: DictionaryDatabase, startingWith prefix: String, dictionaryIds: Set<Int64>,
                             filter: DiagnosticOnceFilter = .shared, report: Report = center,
                             read: (DictionaryDatabase, String, Set<Int64>) throws -> [DictionaryWord] = {
                                 try $0.words(startingWith: $1, dictionaryIds: $2)
                             }) -> [DictionaryWord] {
        do { return try read(database, prefix, dictionaryIds) } catch {
            fallback("dictionnaire_mots_lecture", error, filter: filter, report: report)
            return []
        }
    }

    public static func findKanji(_ translator: Translator, _ character: String, filter: DiagnosticOnceFilter = .shared,
                                 report: Report = center,
                                 find: (Translator, String) throws -> KanjiResult? = { try $0.findKanji($1) }) -> KanjiResult? {
        do { return try find(translator, character) } catch {
            fallback("dictionnaire_kanji_lecture", error, filter: filter, report: report)
            return nil
        }
    }

    /// Une tâche annulée rend le découpage partiel de `Translator` (pas une exception) : inchangé.
    public static func segment(_ translator: Translator, _ text: String, options: LookupOptions,
                               filter: DiagnosticOnceFilter = .shared, report: Report = center,
                               cut: (Translator, String, LookupOptions) throws -> [Translator.Segment] = {
                                   try $0.segment($1, options: $2)
                               }) -> [Translator.Segment] {
        do { return try cut(translator, text, options) } catch {
            fallback("dictionnaire_decoupage", error, filter: filter, report: report)
            return []
        }
    }

    // MARK: Audio (sites 16, 17, 19)

    /// Site 16, plafonné : enregistrement d'un dossier local. Absent : `nil` sans ligne (la source suivante est essayée).
    public static func readLocalAudio(_ file: URL, filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                      read: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> Data? {
        do { return try read(file) } catch {
            if !DiagnosticFileError.isMissing(error) {
                fallback("dictionnaire_audio_local_lecture", error, filter: filter, report: report)
            }
            return nil
        }
    }

    /// Site 17, plafonné : enregistrement en ligne. Mêmes règles qu'avant (délai 8 s, cache d'abord, HTTP 200, plus de
    /// 1000 octets, faux enregistrement JapanesePod101 de 52 288 octets) ; un rejet de réponse n'est pas une erreur.
    public static func downloadAudio(_ url: URL, session: URLSession = .shared, filter: DiagnosticOnceFilter = .shared,
                                     report: Report = center) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.cachePolicy = .returnCacheDataElseLoad
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            fallback("dictionnaire_audio_telechargement", error, filter: filter, report: report)
            return nil
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count > 1000 else { return nil }
        // JapanesePod101 renvoie un enregistrement « audio introuvable » de 52 288 octets.
        if url.host?.contains("languagepod101") == true, data.count == 52288 { return nil }
        return data
    }

    /// Site 19 : lecteur pour des données déjà reconnues comme audio ; `nil` si l'initialisation lève.
    public static func player(data: Data, report: Report = center) -> AVAudioPlayer? {
        do { return try AVAudioPlayer(data: data) } catch {
            fallback("dictionnaire_audio_lecteur", error, filter: nil, report: report)
            return nil
        }
    }

    // MARK: Catalogue (sites 21, 24 à 27)

    /// Site 21 : dossier temporaire d'un téléchargement du catalogue. Déjà absent : silence.
    public static func removeTemporary(_ folder: URL, report: Report = center,
                                       remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        do { try remove(folder) } catch {
            if !DiagnosticFileError.isMissing(error) { fallback("catalogue_temporaire_non_efface", error, filter: nil, report: report) }
        }
    }

    /// Reste d'un import ou d'une ancienne version non effacé : place perdue, aucun dictionnaire touché.
    static func reportLeftover(_ error: Error) {
        fallback("dictionnaire_reste_non_efface", error, filter: nil, report: center)
    }

    /// Site 24 : version du lexique fourni, ou `nil`.
    public static func bundledRevision(of zip: URL, report: Report = center) -> String? {
        do { return try BundledLexicon.revision(of: zip) } catch {
            fallback("catalogue_revision_lexique_illisible", error, filter: nil, report: report)
            return nil
        }
    }

    /// Dictionnaire du catalogue à vérifier. `installed` est relu **à chaque tour de boucle**, après les attentes réseau
    /// précédentes, comme la boucle d'origine (`installed(entry, in: model)`) ; nil = non installé, aucune requête.
    public struct UpdateCandidate {
        public let id: String
        public let indexURL: URL
        public let installed: @MainActor () -> (title: String, revision: String)?
        public init(id: String, indexURL: URL, installed: @escaping @MainActor () -> (title: String, revision: String)?) {
            self.id = id; self.indexURL = indexURL; self.installed = installed
        }
    }

    /// Boucle de vérification des mises à jour, **déplacée telle quelle** (`DictionaryCatalogService.publishedUpdates`) :
    /// séquentielle, entrée non installée sautée sans requête, `reached` vrai seulement après un index décodé, version
    /// plus récente retenue. Sur l'acteur principal, comme la méthode d'origine (décodage compris).
    @MainActor
    public static func publishedUpdates(_ candidates: [UpdateCandidate], session: URLSession = .shared,
                                        filter: DiagnosticOnceFilter = .shared, report: Report = center)
        async -> (found: [String: YomitanIndex], reached: Bool) {
        var found: [String: YomitanIndex] = [:]
        var reached = false
        for candidate in candidates {
            guard let installed = candidate.installed(),
                  let index = await publishedIndex(candidate.indexURL, session: session, filter: filter, report: report) else { continue }
            reached = true
            if index.isNewer(thanInstalledTitle: installed.title, revision: installed.revision) { found[candidate.id] = index }
        }
        return (found, reached)
    }

    /// Sites 25 et 26, plafonnés : index publié d'un dictionnaire installé (vérification des mises à jour). Échec
    /// réseau : pas de décodage ; JSON illisible : décodage atteint ; dans les deux cas `nil` (entrée sautée). Sur
    /// l'acteur principal comme l'appel d'origine.
    @MainActor
    public static func publishedIndex(_ url: URL, session: URLSession = .shared, filter: DiagnosticOnceFilter = .shared,
                                      report: Report = center) async -> YomitanIndex? {
        let data: Data
        do { (data, _) = try await session.data(from: url) } catch {
            fallback("catalogue_index_telechargement", error, filter: filter, report: report)
            return nil
        }
        do { return try YomitanIndex.decode(data) } catch {
            fallback("catalogue_index_illisible", error, filter: filter, report: report)
            return nil
        }
    }

    /// Décision d'origine sur le fichier téléchargé (`DictionaryCatalogService.download`), **déplacée telle quelle** avec
    /// son déplacement : vide ou plus de 4 fois la taille attendue → `URLError(.cannotDecodeContentData)` **avant** tout
    /// déplacement ; sinon le fichier rejoint `target`.
    public static func acceptDownload(_ temp: URL, to target: URL, expected: Int64, report: Report = center,
                                      attributes: (String) throws -> [FileAttributeKey: Any] = {
                                          try FileManager.default.attributesOfItem(atPath: $0)
                                      },
                                      move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }) throws {
        let size = downloadedSize(temp, report: report, attributes: attributes) // site 27
        guard size > 0, size < max(expected, 1_000_000) * 4 else { throw URLError(.cannotDecodeContentData) }
        try move(temp, target)
    }

    /// Site 27 : taille du fichier téléchargé, `0` si les attributs ne se lisent pas (l'appelant refuse alors, inchangé).
    public static func downloadedSize(_ file: URL, report: Report = center,
                                      attributes: (String) throws -> [FileAttributeKey: Any] = {
                                          try FileManager.default.attributesOfItem(atPath: $0)
                                      }) -> Int64 {
        do { return (try attributes(file.path)[.size] as? Int64) ?? 0 } catch {
            fallback("catalogue_taille_telechargement", error, filter: nil, report: report)
            return 0
        }
    }
}
