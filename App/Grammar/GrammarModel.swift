// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import GrammarKit
import MorphologyKit
import OCRKit
import ReaderCore
import ReviewKit
import StudyKit

/// Une tournure lue dans un livre.
struct GrammarSighting: Hashable, Identifiable, Sendable {
    var id: Self { self }
    let documentId: String
    let page: Int
    let sentence: String
    /// Tournure dans la phrase, en caractères.
    let mark: Range<Int>
}

/// La section Grammaire : quels points sont dans les livres, lesquels sont connus ou signalés. Ne lit que des textes déjà lus par
/// l'app et n'écrit que des préférences ; les cartes passent par `ReviewStore`.
@MainActor
final class GrammarModel: ObservableObject {
    static let shared = GrammarModel()

    /// Phrases par point, les plus faciles à lire d'abord.
    @Published private(set) var sightings: [String: [GrammarSighting]] = [:]
    @Published private(set) var pageCounts: [String: Int] = [:]
    /// Pages dont le texte a été analysé : « pas trouvé » ne veut dire « absent » que pour elles.
    @Published private(set) var pagesRead = 0
    /// Part des livres déjà analysée ; `nil` : rien en cours.
    @Published private(set) var progress: Double?
    @Published private(set) var analyzerMissing = false
    @Published private(set) var known = Set(UserDefaults.standard.stringArray(forKey: GrammarModel.knownKey) ?? [])
    /// Fiches que NOxygen59 juge fausses : plus cherchées dans les livres, plus de carte.
    @Published private(set) var flagged = Set(UserDefaults.standard.stringArray(forKey: GrammarModel.flaggedKey) ?? [])
    /// Gardées sur l'iPad : une réponse revue montre la même.
    @Published private(set) var translations: [String: String] = [:]
    private var saving: Task<Void, Never>?
    private let translationsFile = KeptJSONFile<[String: String]>(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kyokasho/traductions-reponses.json"))
    @Published private(set) var translating: String?
    /// Pourquoi la dernière traduction demandée n'a rien donné, sous sa phrase seulement.
    @Published private(set) var translationNote: (sentence: String, text: String)?
    /// Fiche ouverte, gardée le temps d'aller voir une page.
    @Published var selected: String?

    /// Explications du NINJAL rangées dans le paquet ; vide dans une compilation qui ne les a pas.
    static let official: OfficialGrammar = {
        guard let url = Bundle.main.url(forResource: "grammaire-ninjal", withExtension: "json") else { return OfficialGrammar() }
        do { return try OfficialGrammar(Data(contentsOf: url)) } catch {
            Diagnostics.failure("grammaire_officielle_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true)
            return OfficialGrammar()
        }
    }()

    private init() {
        do { translations = try translationsFile.load() ?? [:] } catch {
            Diagnostics.failure("etude_traductions_lecture", zone: .traduction, error: error, documentId: nil)
        }
        if let error = GrammarBook.loadError { Diagnostics.failure("grammaire_fiches_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true) }
    }

    private static let knownKey = "grammar.known", flaggedKey = "grammar.flagged"
    private var translation: Task<Void, Never>?
    /// Ce que chaque livre a donné. Aussi sur le disque : au lancement suivant, seul un livre ajouté ou changé est relu.
    private var cache: [String: BookMatches] = [:]
    /// État de chaque livre au dernier relevé. Seul un livre lu en entier dans cet état se montre.
    private var stamps: [String: String] = [:]
    /// Livres montrés, chacun dans l'état où il l'est.
    private var shown: [String: String] = [:]
    /// Ce que chaque livre gardait pour l'examen à la dernière ouverture.
    private var reserved: [String: String] = [:]
    private var isLoaded = false
    private nonisolated static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Grammaire", isDirectory: true)
    /// Une autre version de l'app peut chercher autrement : elle relit les livres une fois.
    private nonisolated static let rules = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    private var lastAccess: Task<Void, Never>?
    /// Lecture en cours : un écran refermé puis rouvert vite n'en laisse qu'une publier.
    private var reading = UUID()

    // MARK: - Livres

    /// Cherche les points dans les livres ajoutés ou changés depuis la dernière fois. Annulée si l'écran se ferme ; reprend alors où elle en était.
    func readBooks(_ app: AppModel) async {
        let run = UUID()
        reading = run
        progress = nil
        let trashed = app.trashedDocumentIds, database = app.database
        let documents = app.documents.filter { !trashed.contains($0.id) && !$0.isInMangaSpace }
        let books = Set(documents.map(\.id)), kept = documents.reduce(into: [:]) { $0[$1.id] = ReservedSentences.stamp($1.id) }
        cache = cache.filter { books.contains($0.key) }
        // Livre retiré, ou phrases gardées pour l'examen depuis la dernière fois : ses phrases s'en vont avant toute attente.
        stamps = stamps.filter { kept[$0.key] == reserved[$0.key] }
        reserved = kept
        // Comparé à ce qui est montré, pas à `cache` : l'écran a pu se fermer avant la publication.
        if shown.keys.contains(where: { stamps[$0] == nil }) {
            (sightings, pageCounts, pagesRead) = ([:], [:], 0)
            shown = [:]
            guard await publish(run) else { return }
        }
        // Écran ouvert dès le lancement : MeCab se charge encore.
        while MorphologyService.shared.mecab == nil, MorphologyService.shared.state == .absent, UniDic.isInstalled(at: MorphologyService.directory) {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return } // seule erreur : l'annulation
        }
        guard let mecab = MorphologyService.shared.mecab else { analyzerMissing = true; return }
        analyzerMissing = false
        if !isLoaded {
            let saved = await onDisk { BookMatches.saved(in: Self.folder, books: books, rules: Self.rules) }
            guard reading == run, !Task.isCancelled else { return }
            cache.merge(saved) { now, _ in now }
            isLoaded = true
        }
        // Relevé avant de lire : un texte changé pendant la lecture la fait refaire la fois suivante.
        let found = await Task.detached(priority: .utility) { documents.reduce(into: [:]) { $0[$1.id] = Self.stamp($1.id, pageCount: $1.pageCount, database) } }.value
        guard reading == run, !Task.isCancelled else { return }
        stamps = found
        let changed = documents.filter { cache[$0.id]?.stamp != stamps[$0.id] }
        // Un livre changé se cache avant d'être relu.
        guard await publish(run) else { return }
        guard !changed.isEmpty else { return }
        let journey = DiagnosticJourney(.dictionnaire, "grammaire_livres")
        progress = 0
        defer { if reading == run { progress = nil } }
        let total = max(1, changed.reduce(0) { $0 + $1.pageCount })
        var done = 0
        for document in changed {
            let id = document.id, known = cache[id]?.pages ?? [:]
            cache[id] = BookMatches(rules: Self.rules, pages: known)
            let scanned = await Task.detached(priority: .utility) { () -> (texts: [Int: String], isWhole: Bool) in
                var isWhole = true
                return (NotebookModel.scannedText(id, database, text: OCRLayout.plainText) { Self.failed($0, id); isWhole = false }, isWhole)
            }.value
            var isWhole = scanned.isWhole
            // Par paquets : le pourcentage avance pendant un long livre.
            for start in stride(from: 0, to: document.pageCount, by: 25) {
                let pages = start..<min(start + 25, document.pageCount)
                let work = Task.detached(priority: .utility) { () throws -> (pages: [Int: BookMatches.Page], isWhole: Bool) in
                    var out: [Int: BookMatches.Page] = [:], isWhole = true
                    for page in pages {
                        try Task.checkCancellation()
                        let read: String?
                        do { read = try DocumentAITextStore.ovisReadForExport(documentId: id, page: page).map(AILayout.plainText) ?? scanned.texts[page] } catch {
                            // Illisible pour l'instant : ni une page sans texte, ni une raison d'en prendre un autre.
                            Self.failed(error, id)
                            isWhole = false
                            continue
                        }
                        guard let text = read else { continue }
                        let shown = ReservedSentences.hide(text, documentId: id, page: page)
                        let hash = StudyBook.fingerprint(shown)
                        // Une page dont le texte n'a pas changé n'est pas analysée deux fois.
                        if let same = known[page], same.text == hash { out[page] = same; continue }
                        out[page] = BookMatches.Page(text: hash, matches: GrammarBook.shared.matches(in: shown, mecab.tokens))
                    }
                    return (out, isWhole)
                }
                do {
                    let found = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                    try Task.checkCancellation()
                    guard reading == run else { throw CancellationError() }
                    // Page sans texte désormais : son ancien résultat s'en va aussi.
                    for page in pages { cache[id]?.pages[page] = found.pages[page] }
                    isWhole = isWhole && found.isWhole
                } catch {
                    if reading == run { await save(id) }
                    journey.cancel("grammaire_livres") // seule erreur : l'annulation
                    return
                }
                done += pages.count
                progress = Double(done) / Double(total)
            }
            let inside = cache[id]?.pages.filter { $0.key < document.pageCount } ?? [:]
            cache[id]?.pages = inside
            // Une page n'a pas pu être lue : le reste se montre, et le livre est repris à la prochaine ouverture.
            if !isWhole { stamps[id] = UUID().uuidString }
            cache[id]?.stamp = stamps[id]
            await save(id)
            guard await publish(run) else { journey.cancel("grammaire_livres"); return }
        }
        journey.succeed("grammaire_livres")
    }

    /// Montre les livres de `cache` à jour. Faux : écran refermé, ou lecture plus récente.
    private func publish(_ run: UUID) async -> Bool {
        let snapshot = BookMatches.current(cache, stamps: stamps), now = snapshot.compactMapValues(\.stamp)
        guard now != shown else { return true }
        let list = await Task.detached(priority: .utility) { Self.group(snapshot) }.value
        guard !Task.isCancelled, reading == run else { return false }
        (sightings, pageCounts, pagesRead) = (list.sightings, list.pages, snapshot.values.reduce(0) { $0 + $1.pages.count })
        shown = now
        return true
    }

    private func save(_ id: String) async {
        guard let book = cache[id] else { return }
        await onDisk { do { try book.save(id, in: Self.folder) } catch { Self.failed(error, id) } }
    }

    /// Un accès au dossier à la fois, dans l'ordre demandé : une écriture en retard ne remplace pas la suivante.
    private func onDisk<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let before = lastAccess
        let access = Task.detached(priority: .utility) { await before?.value; return work() }
        lastAccess = Task { _ = await access.value }
        return await access.value
    }

    private nonisolated static func failed(_ error: Error, _ id: String) {
        Diagnostics.failure("grammaire_livres", zone: .dictionnaire, error: error, documentId: id, once: true)
    }

    /// Change dès que le texte d'un livre, ou ce qui en est gardé pour l'examen, change. N'ouvre aucune page.
    private nonisolated static func stamp(_ id: String, pageCount: Int, _ database: AppDatabase) -> String {
        do {
            return StudyBook.fingerprint([String(pageCount), OCRTargetLanguage.forDocument(id).rawValue, ReservedSentences.stamp(id),
                                          try DocumentAITextStore.stamp(documentId: id), try database.ocrStamp(documentId: id)].joined(separator: "\n"))
        } catch {
            failed(error, id)
            return UUID().uuidString // état inconnu : le livre est relu
        }
    }

    /// Hors du fil principal : une grande bibliothèque donne des dizaines de milliers de phrases à trier.
    private nonisolated static func group(_ books: [String: BookMatches]) -> (sightings: [String: [GrammarSighting]], pages: [String: Int]) {
        var all: [String: [GrammarSighting]] = [:]
        for (id, book) in books {
            for (number, page) in book.pages {
                for match in page.matches {
                    guard let sighting = sighting(match, documentId: id, page: number) else { continue }
                    all[match.point, default: []].append(sighting)
                }
            }
        }
        // Une phrase ni coupée court ni interminable se lit le mieux ; à égalité, l'ordre du livre.
        let sorted = all.mapValues { $0.sorted { a, b in
            let (x, y) = (abs(a.sentence.count - 32), abs(b.sentence.count - 32))
            return x != y ? x < y : (a.documentId, a.page, a.sentence) < (b.documentId, b.page, b.sentence)
        } }
        return (sorted, all.mapValues { Set($0.map { "\($0.documentId) \($0.page)" }).count })
    }

    nonisolated static func sighting(_ match: GrammarBook.Match, documentId: String, page: Int) -> GrammarSighting? {
        guard let mark = characters(match.range, in: match.sentence) else { return nil }
        return GrammarSighting(documentId: documentId, page: page, sentence: match.sentence, mark: mark)
    }

    private nonisolated static func characters(_ range: NSRange, in text: String) -> Range<Int>? {
        guard let range = Range(range, in: text) else { return nil }
        let start = text.distance(from: text.startIndex, to: range.lowerBound)
        return start..<(start + text.distance(from: range.lowerBound, to: range.upperBound))
    }

    /// Tournure surlignée dans un exemple de la fiche ; `nil` sans l'analyseur.
    static func mark(_ point: String, in example: String) -> Range<Int>? {
        guard let mecab = MorphologyService.shared.mecab else { return nil }
        return GrammarBook.shared.matches(in: example, mecab.tokens).first { $0.point == point }.flatMap { characters($0.range, in: example) }
    }

    // MARK: - Connu, signalé

    func toggleKnown(_ id: String) {
        known.formSymmetricDifference([id])
        UserDefaults.standard.set(known.sorted(), forKey: Self.knownKey)
    }

    func toggleFlagged(_ id: String) {
        flagged.formSymmetricDifference([id])
        UserDefaults.standard.set(flagged.sorted(), forKey: Self.flaggedKey)
    }

    // MARK: - Traduction d'une phrase

    func stopTranslation() {
        translation?.cancel()
        translating = nil
    }

    /// Hors écran, l'une après l'autre : la dernière écriture porte toujours tout.
    private func saveTranslations() {
        let all = translations, file = translationsFile, previous = saving
        saving = Task.detached(priority: .utility) {
            await previous?.value
            do { try file.save(all) } catch {
                // Gardée en mémoire : elle part avec la prochaine écriture réussie.
                Diagnostics.failure("etude_traductions_ecriture", zone: .traduction, error: error, documentId: nil)
            }
        }
    }

    /// `language` : celle de la phrase ; un manuel traduit ses exemples en anglais.
    func translate(_ sentence: String, from language: String = "ja") { translate([sentence], from: language) }

    /// L'une après l'autre ; la première qui échoue arrête les suivantes.
    func translate(_ sentences: [String], from language: String = "ja") {
        guard let first = sentences.first else { return }
        stopTranslation()
        translationNote = nil
        let journey = DiagnosticJourney(.traduction, "grammaire_traduction")
        #if targetEnvironment(simulator)
        _ = journey.refuse("grammaire_traduction_simulateur")
        translationNote = (first, String(localized: "Le simulateur ne peut pas exécuter l’IA locale. Essaie sur un appareil compatible."))
        #else
        guard let translator = PageTranslator.current, let source = SpokenLanguage.find(language), let french = SpokenLanguage.find("fr") else {
            _ = journey.refuse("grammaire_traduction_modele", cause: .introuvable)
            translationNote = (first, String(localized: "Aucun traducteur installé. Tu peux en télécharger un dans Réglages → IA et texte des pages."))
            return
        }
        translating = first
        let previous = translation
        translation = Task { [weak self] in
            // Le modèle encore pris par la demande arrêtée passerait pour occupé.
            await previous?.value
            let activity = ActivityCenter.shared.begin(.translation)
            defer { ActivityCenter.shared.end(activity) }
            for sentence in sentences {
                do {
                    try Task.checkCancellation()
                    self?.translating = sentence
                    let answer = try await translator.translate(sentence, from: source, into: french) { _ in }
                    try Task.checkCancellation()
                    guard let self else { return }
                    guard let answer else {
                        translating = nil
                        translationNote = (sentence, String(localized: "L’IA n’a pas su traduire ce texte."))
                        _ = journey.refuse("grammaire_traduction_vide", cause: .donneesInvalides)
                        return
                    }
                    translations[sentence] = answer
                    saveTranslations()
                } catch {
                    guard let self, !Task.isCancelled else { _ = journey.cancel("grammaire_traduction_arret"); return }
                    translating = nil
                    translationNote = (sentence, error.localizedDescription)
                    _ = journey.fail("grammaire_traduction", error)
                    return
                }
            }
            self?.translating = nil
            _ = journey.succeed("grammaire_traduction")
        }
        #endif
    }

    // MARK: - Cartes

    /// Crée la carte d'une leçon avec les phrases du manuel, ou celle d'une fiche avec ses exemples. Ne fait rien si elle existe : jamais
    /// d'échéance remise à zéro.
    func addCard(_ item: StudyItem, source: String = "", _ dictionary: DictionaryModel, _ review: ReviewModel) async throws {
        let journey = DiagnosticJourney(.cartes, "grammaire_carte")
        do {
            guard let deckId = review.defaultDeckId else {
                throw NSError(domain: "Kyokasho.Cartes", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: String(localized: "Choisis un paquet et un modèle dans les réglages des cartes.")])
            }
            let point = item.explained, course = StudyLibrary.shared.sentences(item).prefix(3)
            var sentences = course.map {
                GrammarCard.Sentence(ja: GrammarCard.markup($0.ja, rubies: $0.rubies.map { ($0.range, $0.reading) }, mark: $0.mark), translation: GrammarCard.escape(translations[$0.translation] ?? $0.translation))
            }
            // Une fiche seule, ou une leçon sans phrase sûre : les exemples de l'app.
            if sentences.isEmpty, let point {
                for example in point.shownExamples {
                    sentences.append(.init(ja: await Self.cardSentence(example.ja, example.marked ?? Self.mark(point.id, in: example.ja), dictionary), translation: GrammarCard.escape(example.fr)))
                }
            }
            let forms = (item.lesson?.forms ?? []).map { FormTerms.french($0.joined(separator: " + ")) }.joined(separator: "　／　")
            let fields = GrammarCard.fields(title: item.title, meaning: item.meaning, construction: point?.construction ?? forms,
                                            explanation: point?.explanation ?? "", trap: point?.trap ?? "", sentences: sentences, source: course.isEmpty ? "" : source)
            let template = NoteTemplate.japaneseGrammar
            // Reconnu à ses champs : son nom et sa mise en forme peuvent être changés dans l'app.
            let templateId = try review.store.templates().first { $0.fieldNames == template.fieldNames }?.id ?? review.store.save(template).id
            guard let templateId else { throw CocoaError(.fileWriteUnknown) }
            let card = StudyCard(deckId: deckId, templateId: templateId, key: item.cardKey, fields: fields, tags: ["kyokasho", "grammaire"],
                                 sourceDocumentId: course.isEmpty ? nil : item.book, sourcePage: course.first?.page)
            _ = try review.store.addMissing([card])
            review.loadKeys([card.key])
            review.refresh()
            journey.succeed("grammaire_carte")
        } catch {
            journey.fail("grammaire_carte", error)
            throw error
        }
    }

    /// Met une phrase relue en tête de la carte, créée au besoin. `mark` : la tournure, retrouvée si la phrase a été corrigée.
    func addSentence(_ sentence: String, translation: String, of point: GrammarPoint, from sighting: GrammarSighting, source: String,
                     _ dictionary: DictionaryModel, _ review: ReviewModel) async throws {
        if !review.keys.contains(GrammarCard.key(point.id)) { try await addCard(StudyItem(point), dictionary, review) }
        let journey = DiagnosticJourney(.cartes, "grammaire_phrase", ref: DiagnosticCenter.shared.ref(sighting.documentId))
        do {
            let mark = sentence == sighting.sentence ? sighting.mark : Self.mark(point.id, in: sentence)
            let html = await Self.cardSentence(sentence, mark, dictionary)
            guard try review.store.putBookSentence(.init(ja: html, translation: GrammarCard.escape(translation)), source: GrammarCard.escape(source),
                                                   documentId: sighting.documentId, page: sighting.page, key: GrammarCard.key(point.id)) else {
                throw CocoaError(.fileNoSuchFile)
            }
            journey.succeed("grammaire_phrase")
        } catch {
            journey.fail("grammaire_phrase", error)
            throw error
        }
    }

    private static func cardSentence(_ text: String, _ mark: Range<Int>?, _ dictionary: DictionaryModel) async -> String {
        GrammarCard.markup(text, rubies: TextFurigana.rubies(text, segments: await dictionary.segment(text)), mark: mark)
    }
}

extension StudyItem {
    /// Une leçon expliquée par une fiche partage sa carte : la tournure n'est jamais révisée deux fois. Sinon le livre et l'identifiant
    /// de la leçon, pas son titre : les deux leçons « そうだ » ont chacune leur carte, comme celles de deux manuels.
    var cardKey: String { explained.map { GrammarCard.key($0.id) } ?? GrammarCard.key(lesson: id) }
}
