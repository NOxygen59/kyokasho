// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import ReaderCore
import ReviewKit
import SwiftUI
#if os(iOS) && !targetEnvironment(macCatalyst)
import GLMOCRKit
import OCRKit
import DiagnosticKit
#endif

/// Pile de recherches d'un popup : chaque mot touché dans une définition ouvre une page de plus
/// (recherche imbriquée), avec retour arrière et historique.
@MainActor
final class LookupSession: ObservableObject {
    enum Page: Equatable {
        case terms(query: String, results: [TermResult])
        case kanji(KanjiResult)
        case loading(String)

        var title: String {
            switch self {
            case .terms(let q, let r): return r.first?.matchedText ?? q
            case .kanji(let k): return k.character
            case .loading(let q): return q
            }
        }
    }

    /// Partie de la fiche d'un mot : ce qu'il veut dire, chacun de ses kanji, ses formes, ses exemples.
    enum Tab: Hashable {
        case word, kanji(String), forms, examples
    }

    /// Ce que montre chaque mot ouvert. La pile dit quels mots ; ceci, quelle partie de chacun.
    private struct Shown {
        /// Par page de la pile : Retour rend l'onglet quitté.
        var tabs: [Int: Tab] = [:]
        /// Dictionnaire dont la pastille est choisie, par `pageID`.
        var sources: [Int: String] = [:]
        var kanji: [String: Page] = [:]
        /// Phrases du livre ouvert, par mot ; absent : pas encore cherchées.
        var book: [String: [ExampleSentence]] = [:]
    }

    let dictionary: DictionaryModel
    /// Ce qui relie chaque page au reste, par `linksKey` ; hors de `shown`, dont chaque changement recharge la page.
    @Published var links: [String: Links] = [:]
    @Published private(set) var stack: [Page] = [] {
        didSet {
            let page = trail.current
            trail.follow(depth: stack.count)
            changed()
            if trail.current != page { stopWriting() }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            // Une réponse ne vaut que pour le mot affiché ; un dictionnaire ajouté à la fiche ne la coupe pas.
            if trail.current != page { stopFrench() } else if let asked, tab == .word, word?.expression != asked.expression { stopFrench() }
            #endif
        }
    }
    @Published private var shown = Shown() { didSet { changed() } }
    private var trail = PageTrail()
    /// Page affichée, la même de « chargement » à ses résultats, retrouvée au retour : la vue web y attache sa position.
    /// Chaque onglet a la sienne.
    var pageID: Int { trail.current * 100 + (availableTabs.firstIndex(of: tab) ?? 0) }
    private var requestID = UUID()
    /// Change à chaque modification de ce qui est affiché : sert de clé au HTML déjà construit.
    private var stackRevision = 0
    private struct HTMLKey: Equatable {
        var revision: Int
        var options: GlossaryRenderer.Options
        var dictionaries: [DictionaryInfo]
    }
    private var htmlCache: (key: HTMLKey, html: String)?
    /// Mot reconnu sur la page (pour surligner le texte touché).
    @Published private(set) var match: Match?
    /// Longueur reconnue **pour une recherche** : deux mots de même longueur sont deux changements.
    struct Match: Equatable { let request: UUID, length: Int }
    /// Fiche ouverte au survol : elle ne compte comme une consultation que si le pointeur reste sur le mot.
    private(set) var hovered = false
    /// Dans le lecteur et le panneau, la fiche reste quand le pointeur passe sur un blanc : ce temps-là ne compte pas.
    var isPointerOnWord: () -> Bool = { true }

    /// Fiche fermée, encore visible le temps de son animation : plus rien ne part pour ce mot.
    func settle() { requestID = UUID() }

    /// `true` après 0,6 s de suite sur le mot (tout de suite s'il a été touché) ; `false` si la fiche a changé.
    func dwelled() async -> Bool {
        let request = requestID
        var stayed = 0
        while hovered, stayed < 3 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, requestID == request else { return false }
            stayed = isPointerOnWord() ? stayed + 1 : 0
        }
        return true
    }

    /// Catalogue ou sélecteur de fichiers ouvert depuis la fiche : ni le survol ni Maj ne la ferment ou ne changent son
    /// mot. Posé dès le bouton, avant l'ouverture. Seul un changement de page la ferme.
    @Published var presenting = false
    /// Menu « Traduire » replié au départ (demande de NOxygen59 du 27/12/2026), puis comme NOxygen59 le laisse. L'ouvrir ne lance rien.
    @Published var menuOpen = false { didSet { if !menuOpen { stopWriting() } } }

    /// Un autre mot, un autre onglet ou le menu replié : les saisies en cours se ferment.
    private func stopWriting() {
        if correcting { correcting = false }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if !writing.isEmpty { writing = [] }
        #endif
    }

    /// La traduction DeepL est en cours de correction.
    @Published var correcting = false
    /// Le menu ouvert attend un choix ou une saisie, ou un texte vient d'être traduit : relâcher Maj, survoler un autre mot
    /// ou sortir de la fiche ne la ferme ni ne la change. Un toucher ailleurs, si.
    var held: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return textsHere.contains { texts[$0] != nil } || menuOpen && (correcting || senses.contains { french[$0] != nil || writing.contains($0) })
        #else
        return false
        #endif
    }

    init(dictionary: DictionaryModel) {
        self.dictionary = dictionary
    }

    /// Ce que montre l'onglet : le mot, ou un de ses kanji.
    var current: Page? {
        guard case .kanji(let character) = tab else { return stack.last }
        return shown.kanji[character] ?? .loading(character)
    }
    var canGoBack: Bool { stack.count > 1 }
    /// Kanji ouvert pour lui-même, pas l'onglet d'un mot.
    var isKanjiAlone: Bool { if case .kanji? = stack.last { return true } else { return false } }

    // MARK: Onglets, dictionnaires et exemples

    var tab: Tab { shown.tabs[trail.current] ?? .word }

    /// Aucun pour un kanji ouvert seul, un mot français ou une recherche sans résultat.
    var availableTabs: [Tab] {
        guard let word = currentTerms.first?.expression, JapaneseHeadword(word) != nil else { return [] }
        var kanji: [String] = []
        for character in word where Furigana.isKanji(character) && !kanji.contains(String(character)) { kanji.append(String(character)) }
        return [.word] + kanji.map(Tab.kanji) + (conjugation == nil ? [] : [.forms]) + [.examples]
    }

    /// Formes du mot ouvert ; `nil` pour un nom, ou quand sa classe n'est pas sûre.
    private var conjugation: Conjugation? {
        if let conjugationCache { return conjugationCache }
        let found = currentTerms.first.flatMap(Conjugation.init)
        conjugationCache = .some(found)
        return found
    }
    private var conjugationCache: Conjugation??

    func select(_ tab: Tab) {
        guard tab != self.tab else { return }
        stopWriting()
        shown.tabs[trail.current] = tab
        if case .kanji(let character) = tab { loadKanji(character) }
    }

    /// Change quand les pages des kanji sont vidées : une réponse d'avant ne remplace pas la nouvelle.
    private var kanjiRound = 0

    private func loadKanji(_ character: String) {
        guard shown.kanji[character] == nil else { return }
        shown.kanji[character] = .loading(character)
        let round = kanjiRound
        Task {
            let kanji = await dictionary.kanji(character)
            // Pas de dictionnaire de kanji : ce que les autres disent de ce caractère.
            let results = kanji == nil ? await Self.measured { await self.dictionary.lookup(character) } : []
            guard round == kanjiRound else { return }
            shown.kanji[character] = kanji.map(Page.kanji) ?? .terms(query: character, results: results)
            if kanji != nil { dictionary.remember(.init(kind: .kanji, expression: character, reading: "")) }
        }
    }

    /// Mots de l'onglet affiché : ceux du kanji quand aucun dictionnaire de kanji ne le connaît.
    var shownTerms: [TermResult] {
        if case .terms(_, let results)? = current { return results }
        return []
    }

    /// Dictionnaires qui connaissent le mot affiché, un par pastille.
    var sources: [String] {
        guard tab != .examples, tab != .forms else { return [] }
        return (shownTerms.first?.definitions ?? []).reduce(into: []) { if !$0.contains($1.dictionaryTitle) { $0.append($1.dictionaryTitle) } }
    }

    var source: String? {
        get { shown.sources[pageID].flatMap { sources.contains($0) ? $0 : nil } ?? sources.first }
        set { shown.sources[pageID] = newValue }
    }

    private var examplesCache: [ExampleSentence]?

    /// Exemples des dictionnaires, puis ceux du livre.
    var examples: [ExampleSentence] {
        if let examplesCache { return examplesCache }
        let term = currentTerms.first
        var examples = WordExamples.examples(in: term)
        for sentence in term.flatMap({ shown.book[$0.expression] }) ?? [] where !examples.contains(where: { $0.text == sentence.text }) { examples.append(sentence) }
        examplesCache = examples
        return examples
    }

    func knowsBook(_ word: String) -> Bool { shown.book[word] != nil }
    func add(book sentences: [ExampleSentence], for word: String) { shown.book[word] = sentences }

    private func changed() {
        stackRevision &+= 1
        examplesCache = nil
        conjugationCache = nil
        #if os(iOS) && !targetEnvironment(macCatalyst)
        placesCache = nil
        explanationsCache = nil
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    var explicitQuery: String?
    /// Lecture demandée au départ (favori, historique) : 人気 se lit にんき ou ひとけ.
    private var startReading: String?
    /// Mot du départ, tant que la fiche vit : le seul relancé pendant sa recherche.
    private var startQuery: String?
    /// Demandes en cours ou réponses à choisir, tant que la fiche vit ; les mots gardés sont dans `FrenchWords`.
    @Published private(set) var french: [KeptWord.Sense: FrenchRow] = [:]
    /// Sens où le crayon est ouvert.
    @Published private var writing: Set<KeptWord.Sense> = []
    /// Sens demandé à l'IA : un seul à la fois, comme le modèle.
    private var asked: KeptWord.Sense?
    /// Propositions d'avant la demande en cours : l'arrêter les rend.
    private var askedChoices: [KeptWord.Choice] = []
    private var askTask: Task<Void, Never>?
    /// Dernière demande d'une fiche, même fermée. Annulée pendant le chargement du modèle, elle ne finit qu'avec lui.
    private static var lastTask: Task<Void, Never>?
    private var placesCache: [EnglishSenses.Place]?
    private var explanationsCache: [JapaneseExplanation]?
    /// Traductions d'explications et de phrases d'exemple, par texte japonais, tant que la fenêtre vit.
    @Published private(set) var texts: [String: FrenchText] = [:]
    /// Texte demandé à l'IA, et sa traduction d'avant.
    private var askedText: (text: String, before: FrenchText?)?
    /// Textes demandés depuis cette fiche : traduits ou en cours, elle reste ouverte pour les lire.
    private var textsHere: Set<String> = []

    /// Sens anglais de la page affichée, chacun avec sa ligne dans le menu.
    var places: [EnglishSenses.Place] {
        if let placesCache { return placesCache }
        var places: [EnglishSenses.Place] = []
        if case .kanji(let kanji)? = current { places = EnglishSenses.places(in: kanji) }
        else if headword != nil { places = EnglishSenses.places(in: shownTerms) }
        placesCache = places
        return places
    }

    /// Le mot lui-même, quand la fiche n'a aucun sens anglais.
    var wholeWord: KeptWord.Sense? {
        guard let headword, places.isEmpty else { return nil }
        return KeptWord.Sense(expression: headword.expression, reading: shownTerms.first?.reading ?? "")
    }

    /// Ce que les dictionnaires japonais → japonais disent du mot affiché.
    var explanations: [JapaneseExplanation] {
        if let explanationsCache { return explanationsCache }
        let found = JapaneseExplanation.all(in: shownTerms.first)
        explanationsCache = found
        return found
    }

    /// Tout ce que le menu peut traduire.
    var senses: [KeptWord.Sense] { places.map(\.sense) + [wholeWord].compactMap { $0 } }

    var asking: Bool { asked != nil || askedText != nil }

    /// Ce que dit déjà un dictionnaire français.
    var frenchDefinition: String? {
        if case .kanji(let kanji)? = current { return EnglishSenses.french(in: kanji) }
        return headword == nil ? nil : EnglishSenses.french(in: shownTerms)
    }

    /// Version de la page : un geste venu d'une page déjà remplacée est ignoré.
    func rowID(_ place: String) -> String { "\(stackRevision).\(place)" }

    func row(for sense: KeptWord.Sense) -> FrenchRow {
        let words = FrenchWords.shared.words
        if let row = french[sense] { return row }
        // Les propositions d'alors restent sous les yeux : changer d'avis ne relance pas l'IA.
        if let kept = words[sense] { return kept.choices.isEmpty ? .ask(old: []) : .choices(kept.choices, note: nil) }
        return .ask(old: old(for: sense).map(\.text))
    }

    /// Mots « déjà choisis » pour un sens disparu, puis réponses reçues avant l'ajout d'un dictionnaire : elles restent proposées.
    private func old(for sense: KeptWord.Sense) -> [KeptWord] {
        let old = KeptWord.orphans(of: sense, shown: Set(places.map(\.sense)), in: FrenchWords.shared.words.values)
        guard case .choices(let choices, _)? = french[KeptWord.Sense(expression: sense.expression)] else { return old }
        return old + choices.filter { choice in !old.contains { $0.text == choice.text } }.map { KeptWord(sense: sense, text: $0.text, choices: [$0]) }
    }

    /// Geste sur une ligne. `book` est à la fiche, qui sait ouvrir les dictionnaires.
    func act(_ action: String, _ text: String, on sense: KeptWord.Sense) {
        let kept = FrenchWords.shared.words[sense]
        if action == "pen" { writing.insert(sense) } else { writing.remove(sense) }
        // Propositions sous les yeux, sinon celles gardées avec le mot : garder ou retirer un mot ne les perd pas.
        var choices = kept?.choices ?? []
        if case .choices(let shown, _)? = french[sense] { choices = shown }
        // « Déjà choisi » : il garde son origine, sinon un mot de l'IA passerait pour le sien.
        if action == "pick", !choices.contains(where: { $0.text == text }) {
            choices += old(for: sense).first { $0.text == text }?.choices.filter { $0.text == text } ?? []
        }
        switch action {
        case "go": ask(sense)
        case "stop": stopFrench()
        // Le mot gardé, touché une seconde fois : il ne l'est plus, ses propositions restent.
        // Champ vidé puis validé : pareil. Sans mot gardé, rien à retirer.
        case "write" where text == kept?.text ?? "": break
        case "pick" where text == kept?.text && kept?.isFromAI == true, "write" where text.isEmpty: keep(nil, for: sense, choices: choices)
        case "pick", "write":
            if asked == sense { stopFrench() }
            let word = action == "write" ? KeptWord.written(text, for: sense, choices: choices) : KeptWord(sense: sense, text: text, choices: choices)
            keep(word, for: sense, choices: word.choices)
        default: break
        }
    }

    private func keep(_ word: KeptWord?, for sense: KeptWord.Sense, choices: [KeptWord.Choice]) {
        do {
            try FrenchWords.shared.set(word, for: sense)
            french[sense] = word == nil && !choices.isEmpty ? .choices(choices, note: nil) : nil
        } catch {
            french[sense] = .choices(choices, note: String(localized: "Mot non enregistré : \(error.localizedDescription)"))
        }
    }

    func stopFrench() {
        askTask?.cancel()
        askTask = nil
        if let asked, french[asked] == .busy { french[asked] = askedChoices.isEmpty ? nil : .choices(askedChoices, note: nil) }
        asked = nil
        if let askedText { texts[askedText.text] = askedText.before }
        askedText = nil
    }

    /// Une demande attend la fin de la précédente : sinon le modèle encore en chargement passait pour un manque de mémoire,
    /// ou pour une IA occupée si l'autre traducteur venait d'être choisi.
    private func run(_ work: @escaping @MainActor () async -> Void) {
        let previous = Self.lastTask
        let task = Task {
            await previous?.value
            let activity = ActivityCenter.shared.begin(.translation)
            defer { ActivityCenter.shared.end(activity) }
            await work()
        }
        Self.lastTask = task
        askTask = task
    }

    /// Explication japonaise ou phrase d'exemple en français. Le même texte touché une seconde fois : demande arrêtée.
    func translate(_ text: String) {
        let running = askedText?.text == text
        stopFrench()
        guard !running else { return }
        textsHere.insert(text)
        let before = texts[text]
        /// La traduction d'avant reste, avec la raison de l'échec.
        func fail(_ note: String) {
            if case .done(let old, _)? = before { texts[text] = .done(old, note: note) } else { texts[text] = .failed(note) }
        }
        let journey = DiagnosticJourney(.traduction, "texte_fr")
        #if targetEnvironment(simulator)
        _ = journey.refuse("texte_fr_simulateur")
        fail(String(localized: "Le simulateur ne peut pas exécuter l’IA locale. Essaie sur un appareil compatible."))
        #else
        guard let translator = PageTranslator.forWord else {
            _ = journey.refuse("texte_fr_modele", cause: .introuvable)
            fail(String(localized: "Installe Qwen3.5-4B dans Réglages → IA et texte des pages → Traduire."))
            return
        }
        askedText = (text, before)
        texts[text] = .busy
        run { [weak self] in
            do {
                let answer = try await translator.french(of: text)
                try Task.checkCancellation()
                guard let self, self.askedText?.text == text else { _ = journey.cancel("texte_fr_obsolete"); return }
                self.askedText = nil
                if let answer {
                    self.texts[text] = .done(answer, note: nil)
                    _ = journey.succeed("texte_fr")
                } else {
                    fail(String(localized: "L’IA n’a pas su traduire ce texte."))
                    _ = journey.refuse("texte_fr_vide", cause: .donneesInvalides)
                }
            } catch {
                let cause = DiagnosticCause.from(error)
                guard let self, !Task.isCancelled, !cause.isCancellation, self.askedText?.text == text else { _ = journey.cancel("texte_fr"); return }
                self.askedText = nil
                fail((error as? LocalAINotReady)?.errorDescription ?? String(localized: "Traduction locale indisponible. Réessaie dans un instant."))
                _ = journey.fail("texte_fr", cause: cause)
            }
        }
        #endif
    }

    private func ask(_ sense: KeptWord.Sense) {
        stopFrench()
        guard let word = JapaneseHeadword(sense.expression) else { return }
        if case .choices(let choices, _) = row(for: sense) { askedChoices = choices } else { askedChoices = [] }
        let old = askedChoices
        let journey = DiagnosticJourney(.traduction, "mot_fr")
        func fail(_ note: String) { french[sense] = .choices(old, note: note) }
        #if targetEnvironment(simulator)
        _ = journey.refuse("mot_fr_simulateur")
        fail(String(localized: "Le simulateur ne peut pas exécuter l’IA locale. Essaie sur un appareil compatible."))
        #else
        guard let translator = PageTranslator.forWord else {
            _ = journey.refuse("mot_fr_modele", cause: .introuvable)
            fail(String(localized: "Installe Qwen3.5-4B dans Réglages → IA et texte des pages → Traduire."))
            return
        }
        let english = places.first { $0.sense == sense }?.question
        asked = sense
        french[sense] = .busy
        run { [weak self] in
            do {
                let answer = try await translator.frenchWords(word, english: english)
                try Task.checkCancellation()
                guard let self, self.asked == sense else { _ = journey.cancel("mot_fr_obsolete"); return }
                self.asked = nil
                let choices = KeptWord.choices(english: answer.english, japanese: answer.japanese)
                guard !choices.isEmpty else {
                    _ = journey.refuse("mot_fr_non_unique", cause: .donneesInvalides)
                    fail(String(localized: "L’IA n’a pas trouvé de mot. Écris le tien."))
                    return
                }
                self.french[sense] = .choices(choices, note: english == nil ? String(localized: "Pas de sens anglais pour ce mot.") : nil)
                _ = journey.succeed("mot_fr")
            } catch {
                let cause = DiagnosticCause.from(error)
                guard let self, !Task.isCancelled, !cause.isCancellation, self.asked == sense else { _ = journey.cancel("mot_fr"); return }
                self.asked = nil
                _ = journey.fail("mot_fr", cause: cause)
                fail((error as? LocalAINotReady)?.errorDescription ?? String(localized: "Traduction locale indisponible. Réessaie dans un instant."))
            }
        }
        #endif
    }

    var headword: JapaneseHeadword? {
        if case .kanji(let entry)? = current { return JapaneseHeadword(entry.character) }
        if case .kanji = tab { return shownTerms.first.flatMap { JapaneseHeadword($0.expression) } }
        return word
    }

    /// Mot du haut de la pile, quel que soit l'onglet.
    private var word: JapaneseHeadword? {
        if case .kanji(let entry)? = stack.last { return JapaneseHeadword(entry.character) }
        guard let term = currentTerms.first else {
            guard case .terms(let q, _)? = stack.last, stack.count == 1, q == explicitQuery else { return nil }
            return JapaneseHeadword(q)
        }
        return JapaneseHeadword(term.expression)
    }

    /// Dictionnaire ajouté depuis la fiche vide : même mot, même lecture, traduction gardée.
    func refreshAfterInstall() {
        shown.kanji = [:]
        links = [:]
        kanjiRound += 1
        if case .kanji(let character) = tab { loadKanji(character) }
        guard !canGoBack else { return }
        switch stack.last {
        case .terms(let query, let results)? where results.isEmpty:
            push(query, preferredReading: startReading, refreshing: true)
        // Recherche partie avec les anciens dictionnaires : sa réponse serait vide. Un kanji en cours n'est pas un mot.
        case .loading(let query)? where query == startQuery:
            push(query, preferredReading: startReading, refreshing: true)
        default: return
        }
    }

    /// Recherche locale stricte. Aucun repli japonais, audio automatique ou appel DeepL.
    func pushFrench(_ word: String) {
        requestID = UUID()
        let token = requestID
        stack.append(.loading(word))
        guard let translator = dictionary.translator, let options = dictionary.frenchLookupOptions else {
            stack.removeLast()
            return
        }
        Task { [weak self] in
            let results = await Self.measured {
                await Task.detached(priority: .userInitiated) {
                    DictionaryOperations.findTerms(translator, word, options: options,
                                                   find: { try $0.findFrenchTerms($1, options: $2) })
                }.value
            }
            guard let self, requestID == token, !stack.isEmpty else { return }
            stack[stack.count - 1] = .terms(query: word, results: results)
        }
    }
    #endif

    func start(_ text: String, preferredReading: String? = nil, hover: Bool = false) {
        hovered = hover
        #if os(iOS) && !targetEnvironment(macCatalyst)
        explicitQuery = nil
        startReading = preferredReading
        startQuery = text.trimmingCharacters(in: .whitespacesAndNewlines)
        stopFrench()
        french = [:]
        textsHere = []
        #endif
        stack = []
        shown = Shown()
        links = [:]
        push(text, preferredReading: preferredReading)
    }

    /// Toute recherche de mots de la fiche passe ici : un travail et un parcours, finis dès que le dictionnaire a répondu.
    /// Le succès atteste une recherche finie, même si un autre mot l'a remplacée à l'écran ; une panne de lecture a déjà sa
    /// propre ligne (`DictionaryOperations`).
    private static func measured(_ search: @MainActor () async -> [TermResult]) async -> [TermResult] {
        let journey = DiagnosticJourney(.dictionnaire, "dictionnaire_recherche")
        let activity = ActivityCenter.shared.begin(.dictionary)
        let results = await search()
        ActivityCenter.shared.end(activity)
        journey.succeed("dictionnaire_recherche", counts: [DiagnosticCount("resultats", results.count)])
        return results
    }

    /// `refreshing` : la page affichée reste en place jusqu'aux résultats, sans couper une traduction en cours.
    func push(_ text: String, preferredReading: String? = nil, refreshing: Bool = false) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        requestID = UUID()
        let request = requestID
        if !refreshing { stack.append(.loading(query)) }
        let depth = stack.count
        Task {
            var results = await Self.measured { await self.dictionary.lookup(query) }
            guard requestID == request, stack.count == depth else { return }
            if let preferredReading, let index = results.firstIndex(where: {
                $0.expression == query && $0.reading == preferredReading
            }), index != 0 {
                results.insert(results.remove(at: index), at: 0)
            } else if preferredReading == nil, let word = results.first, query.hasPrefix(word.expression),
                      let reading = Furigana.reading(ofFirst: word.expression.count, in: query), reading != word.reading,
                      let index = results.firstIndex(where: { $0.expression == word.expression && $0.reading == reading && $0.matchLength == word.matchLength }) {
                // 昨日 dans une phrase : きのう d'abord, comme au-dessus du mot, pas さくじつ.
                results.insert(results.remove(at: index), at: 0)
            }
            stack[depth - 1] = .terms(query: query, results: results)
            if depth == 1 { match = Match(request: request, length: results.first?.matchLength ?? 0) }
            if let first = results.first {
                // Balayer une ligne ne remplit ni l'historique ni les oreilles.
                if depth == 1 { guard await dwelled() else { return } }
                dictionary.remember(.init(kind: .word, expression: first.expression, reading: first.reading))
                if dictionary.profile.autoPlayAudio { await dictionary.playAudio(term: first.expression, reading: first.reading) }
            }
        }
    }

    func pushKanji(_ character: String) {
        requestID = UUID()
        let request = requestID
        stack.append(.loading(character))
        let depth = stack.count
        Task {
            if let k = await dictionary.kanji(character), requestID == request, stack.count == depth {
                stack[depth - 1] = .kanji(k)
                dictionary.remember(.init(kind: .kanji, expression: character, reading: ""))
            } else if requestID == request, stack.count == depth {
                let results = await Self.measured { await self.dictionary.lookup(character) }
                guard requestID == request, stack.count == depth else { return }
                stack[depth - 1] = .terms(query: character, results: results)
            }
        }
    }

    /// Au mot d'avant, ou directement à celui de rang `index` parmi les mots ouverts.
    func back(to index: Int? = nil) {
        let depth = index.map { $0 + 1 } ?? stack.count - 1
        guard depth > 0, depth < stack.count else { return }
        requestID = UUID()
        stack.removeLast(stack.count - depth)
        // Un dictionnaire ajouté entre-temps a vidé les pages des kanji.
        if case .kanji(let character) = tab { loadKanji(character) }
    }

    func clear() {
        requestID = UUID()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        explicitQuery = nil
        startReading = nil
        startQuery = nil
        stopFrench()
        french = [:]
        textsHere = []
        #endif
        stack = []
        shown = Shown()
        links = [:]
        kanjiRound += 1
        match = nil
    }

    /// HTML de la page affichée. Gardé tant que rien ne change : le popup se redessine souvent
    /// (toast, sélection…) et reconstruire tout le HTML à chaque fois coûtait pour rien.
    var html: String {
        let key = HTMLKey(revision: stackRevision, options: dictionary.profile.display, dictionaries: dictionary.dictionaries)
        if let htmlCache, htmlCache.key == key { return htmlCache.html }
        var renderer = dictionary.renderer()
        renderer.rubies = { Furigana.rubies(for: $0).map { ($0.utf16, $0.reading) } }
        renderer.accents = { DictionaryModel.accents?.downsteps($0, reading: $1) ?? [] }
        let html: String
        switch current {
        case .terms where tab == .examples: html = renderer.page(examples: examples, dictionaries: dictionary.dictionaries)
        case .terms(_, let r)? where tab == .forms:
            html = r.first.flatMap { term in conjugation.map { renderer.page(forms: $0, of: term) } } ?? renderer.page(terms: [], dictionaries: [])
        case .terms(let q, let r)?: html = renderer.page(word: r, source: source, dictionaries: dictionary.dictionaries, query: q)
        case .kanji(let k)?: html = renderer.page(kanji: k)
        default: html = renderer.page(terms: [], dictionaries: [], query: nil).replacingOccurrences(of: "Aucun résultat.", with: "…")
        }
        htmlCache = (key, html)
        return html
    }

    /// Résultats du mot ouvert, quel que soit l'onglet : ceux de la carte, du son et de DeepL.
    var currentTerms: [TermResult] {
        if case .terms(_, let r)? = stack.last { return r }
        return []
    }
}

/// Popup de dictionnaire (panneau flottant Atelier).
struct LookupPopup: View {
    @EnvironmentObject private var dictionaryModel: DictionaryModel
    @ObservedObject var session: LookupSession
    /// Clés des cartes existantes (✓ dans les résultats).
    var added: Set<String> = []
    /// Ajoute une carte ; renvoie un petit message à afficher (doublon, erreur…), ou `nil`.
    var onAddCard: ((TermResult) -> String?)? = nil
    /// Lecteur : cartes et livres, pour montrer la carte déjà faite d'un mot (iPad). Absent de Dictionnaire et du Lexique.
    var library: AppModel? = nil
    /// Livres où chercher les phrases du mot, hors du lecteur (accueil, Lexique…) ; dans le lecteur, `library` suffit.
    var shelf: BookShelf? = nil
    /// Bulle de la fenêtre OCR : ouvre la même fiche en grand.
    var expand: (() -> Void)? = nil
    var close: () -> Void
    @State private var toast: String?
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @State private var catalog = false
    @State private var importer = false
    /// Carte du premier mot, si elle existe ; `openedCard` : la feuille qui la montre.
    @State private var card: StudyCard?
    @State private var openedCard: StudyCard?
    /// Page demandée depuis la feuille : ouverte une fois celle-ci fermée.
    @State private var cardPage: (documentId: String, page: Int)?
    @ObservedObject private var frenchWords = FrenchWords.shared
    @AppStorage(PageTranslator.wordKey) private var wordTranslator = ModelSpec.qwen35chat4b.id
    /// Dictionnaire français absent : la liste des dictionnaires, pour l'ajouter.
    @State private var manage = false
    #endif
    @ObservedObject private var translations = DefinitionTranslations.shared
    @ObservedObject private var deepl = DeepLService.shared
    @AppStorage(DefinitionTranslations.autoKey) private var autoTranslate = false
    @AppStorage(DefinitionTranslations.shownKey) private var showsDeepL = true
    /// Par mot (`DefinitionTranslations.key`) : l'attente ou l'erreur de l'un ne s'affiche pas sur un autre.
    @State private var translating: Set<String> = []
    @State private var translateErrors: [String: String] = [:]
    /// Mot dont l'ajout de carte est en cours : un second toucher n'est pas compté comme doublon (revue R2 Codex).
    @State private var addingCard: String?
    @State private var height: CGFloat = 0
    @State private var menuHeight: CGFloat = 0

    /// Premier mot trouvé, si DeepL peut traduire ses définitions ou l'a déjà fait. Une traduction gardée se lit sans clé.
    private var deepLTerm: TermResult? {
        // La définition d'un dictionnaire qui donne du français n'a rien à traduire (le repérage de l'anglais, par lettres
        // ASCII, la prendrait pour de l'anglais ; PLAN-DICO-FR-001).
        guard showsDeepL, let term = session.currentTerms.first,
              !EnglishSenses.isFrench(title: term.definitions.first?.dictionaryTitle ?? ""),
              EnglishSenses.isEnglish(DefinitionTranslations.source(term)),
              deepl.hasKey || translations.entry(for: term) != nil else { return nil }
        return term
    }

    private var bookShelf: BookShelf? { shelf ?? library.map { library in BookShelf(app: library) { CardTrip.visit($0, page: $1, in: library) } } }

    /// Posé dans la page sans la recharger : les liens de la fiche ; les traductions locales du mot, à part sous le dictionnaire (demander et choisir se
    /// fait dans le menu) ; dans les exemples, la traduction de l'IA ou de quoi la demander.
    private var rows: [String: String] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if session.tab == .examples {
            let canAsk = PageTranslator.forWord != nil
            return Dictionary(uniqueKeysWithValues: session.examples.enumerated().compactMap { rank, example in
                let text = session.texts[example.text]
                guard example.needsFrench, canAsk || text != nil else { return nil }
                return (session.rowID("e-\(rank)-0"), FrenchRow.example(text))
            })
        }
        let words = keptWords, texts = session.explanations.compactMap { explanation -> String? in
            if case .done(let french, _)? = session.texts[explanation.text] { return french } else { return nil }
        }
        // Ce qu'il a écrit lui-même n'est pas une réponse de l'IA : chacun son cadre.
        func shown(byAI: Bool) -> [String] {
            words.filter { $0.isFromAI == byAI }.map(\.text).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
        var rows = Dictionary(uniqueKeysWithValues: (session.linksKey.flatMap { session.links[$0]?.rows } ?? [:]).map { (session.rowID($0.key), $0.value) })
        rows[session.rowID("fr-0-0")] = FrenchRow.box(mine: shown(byAI: false), words: shown(byAI: true), texts: texts)
        return rows
        #else
        [:]
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private func act(_ action: String, _ text: String, on sense: KeptWord.Sense) {
        guard action == "book" else { session.act(action, text, on: sense); return }
        guard let kept = frenchWords.words[sense]?.text else { return }
        if dictionaryModel.frenchLookupOptions == nil { session.presenting = true; manage = true } else { session.pushFrench(kept) }
    }
    #endif

    private var savedEntry: DictionaryModel.SavedEntry? {
        // L'onglet d'un kanji garde ce kanji, même sans dictionnaire de kanji.
        if case .kanji(let character) = session.tab { return .init(kind: .kanji, expression: character, reading: "") }
        switch session.current {
        case .terms(_, let results)?: return results.first.map {
            .init(kind: .word, expression: $0.expression, reading: $0.reading)
        }
        case .kanji(let kanji)?: return .init(kind: .kanji, expression: kanji.character, reading: "")
        default: return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Atelier.hairline)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if let term = session.currentTerms.first, let card = existingCard(term) {
                cardStatus(card)
                Divider().overlay(Atelier.hairline)
            }
            #endif
            if !session.availableTabs.isEmpty {
                tabBar
                Divider().overlay(Atelier.hairline)
            }
            if session.sources.count > 1 { sourceBar }
            // Un kanji trouvé s'affiche, même sans dictionnaire de mots.
            if !dictionaryModel.hasLookupDictionaries, !isKanji {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                MissingDictionaryView(word: session.current?.title ?? "", openCatalog: { session.presenting = true; catalog = true },
                                      openImporter: { session.presenting = true; importer = true })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                #else
                VStack(spacing: 8) {
                    Text("Aucun dictionnaire").font(.headline).foregroundStyle(Atelier.textPrimary)
                    Text("Importe un dictionnaire Yomitan (.zip) dans Réglages → Japonais et révision → Dictionnaires.")
                        .multilineTextAlignment(.center).foregroundStyle(Atelier.textSecondary)
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                #endif
            } else {
                LookupWebView(html: session.html, rows: rows, page: session.pageID, keepsPlace: session.tab == .examples,
                              mediaRoot: dictionaryModel.database?.mediaRoot) { message in
                    handle(message)
                }
                // Sans forme, SwiftUI donne à cette vue les touchers jusqu'à 24 points autour : le bas des pastilles ne répondait pas.
                .contentShape(Rectangle())
                // Au-dessus du menu : il ne couvre pas ses lignes.
                .overlay(alignment: .bottomTrailing) {
                    if let expand {
                        Button(action: expand) {
                            Label("Agrandir", systemImage: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent).tint(Atelier.Tint.japanese).controlSize(.small)
                        .padding(8)
                    }
                }
            }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            // Dans les exemples, chaque phrase a son bouton.
            if session.tab != .examples, session.tab != .forms {
                Divider().overlay(Atelier.hairline)
                translateRow
                if session.menuOpen, canTranslate {
                    // La hauteur de son contenu, la moitié de ce que laissent l'en-tête et les barres au plus : les
                    // définitions restent visibles au-dessus.
                    ScrollView { translateMenu.background(measure($menuHeight)) }
                        .frame(height: min(max(menuHeight, 44), max(44, (height - (session.currentTerms.first.flatMap(existingCard) == nil ? 200 : 245)) / 2)))
                        .background(Atelier.Tint.ai.opacity(0.05))
                }
            }
            #endif
        }
        .background(measure($height))
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Atelier.surfaceHigh, in: Capsule())
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .onChange(of: dictionaryModel.dictionaries) { _ in
            session.refreshAfterInstall()
        }
        .appSheet(isPresented: $catalog) {
            NavigationStack {
                DictionaryCatalogView()
                    // Un seul import à la fois : le ZIP en cours finit d'abord.
                    .disabled(dictionaryModel.importState != nil)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { catalog = false } } }
            }.environmentObject(dictionaryModel)
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.zip]) { result in
            // Un seul fichier : dès qu'un dictionnaire répond, la fiche ne montre plus l'échec d'un autre.
            switch result {
            case .success where dictionaryModel.importState != nil || DictionaryCatalogService.shared.working != nil:
                dictionaryModel.lastError = String(localized: "Une installation est déjà en cours.")
            case .success(let url): dictionaryModel.importDictionaries([url])
            case .failure(let error) where (error as? CocoaError)?.code == .userCancelled: break
            case .failure(let error): dictionaryModel.lastError = error.localizedDescription
            }
        }
        .appSheet(item: $openedCard, onDismiss: leaveCard) { card in
            if let library {
                CardSheet(card: card, model: library) { documentId, page in
                    cardPage = (documentId, page)
                    openedCard = nil
                }
                .preferredColorScheme(Theme.current.colorScheme)
            }
        }
        // Relue au changement de mot, à l'ajout (l'audio peut le retarder) et au retour de la feuille.
        .task(id: session.currentTerms.first.map { "\(cardKey($0))|\(added.contains(cardKey($0)))|\(openedCard == nil)" }) {
            if let term = session.currentTerms.first { loadCard(term) }
        }
        .onChange(of: catalog || importer || manage) { session.presenting = $0 }
        .task(id: session.linksKey.map { "\($0)|\(dictionaryModel.dictionaries.map { "\($0.id ?? 0):\($0.enabled):\($0.priority)" }.joined())" }) { await session.loadLinks(from: bookShelf) }
        .task(id: session.tab == .examples ? session.currentTerms.first?.expression : nil) { await loadBookExamples() }
        .appSheet(isPresented: $manage) {
            NavigationStack {
                DictionaryManagerView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { manage = false } } }
            }.environmentObject(dictionaryModel)
        }
        .onDisappear { session.presenting = false; session.stopFrench() }
        #endif
        .animation(.easeOut(duration: 0.2), value: toast)
        // Traduction automatique (option) du premier mot anglais pas encore traduit ; reprise au retour du réseau.
        .task(id: deepLTerm.map { "\(DefinitionTranslations.key($0))|\(deepl.online)" }) {
            guard autoTranslate, deepl.hasKey, deepl.online, let term = deepLTerm,
                  translations.entry(for: term) == nil else { return }
            guard await session.dwelled() else { return }
            await translateFrench(term)
        }
        .background(Atelier.surface)
        .clipShape(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous).strokeBorder(Atelier.Tint.japanese.opacity(0.35), lineWidth: Atelier.border(1)).allowsHitTesting(false))
        .atelierShapeShadow(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous), opacity: 0.55, radius: 24, y: 10)
    }

    /// En-tête : le mot en grand sous sa lecture, son niveau, puis les actions, petites et nommées. Il reste le même d'un
    /// onglet à l'autre. Dans la bulle, le mot se coupe avant les actions.
    private var header: some View {
        HStack(spacing: 0) {
            if session.canGoBack {
                // Un toucher : le mot d'avant. Un appui long : la liste des mots ouverts, le plus récent en haut.
                // Titres copiés : iOS construit le menu à l'appui, la pile a pu changer entre-temps.
                let words = session.stack.dropLast().map(\.title)
                Menu {
                    ForEach(words.indices.reversed(), id: \.self) { index in
                        Button { session.back(to: index) } label: { Text(verbatim: words[index]) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").foregroundStyle(Atelier.textSecondary)
                        Text("\(session.stack.count)").font(Atelier.mono).foregroundStyle(Atelier.textTertiary)
                    }
                    .frame(width: 44, height: 52).contentShape(Rectangle())
                } primaryAction: { session.back() }
                .accessibilityLabel("Retour")
            }
            HStack(spacing: 8) {
                let term = session.currentTerms.first
                VStack(alignment: .leading, spacing: 1) {
                    if let term, !term.reading.isEmpty, term.reading != term.expression {
                        Text(verbatim: term.reading).font(.custom("HiraginoSans-W3", size: 11)).foregroundStyle(Atelier.textSecondary)
                    }
                    Text(verbatim: term?.expression ?? session.stack.last?.title ?? "").font(.custom("HiraginoSans-W6", size: 22))
                        .foregroundStyle(Atelier.textPrimary)
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                if case .loading? = session.current { ProgressView().controlSize(.small).tint(Atelier.Tint.japanese) }
                // Même préférence que les étiquettes des définitions (Réglages du dictionnaire → Étiquettes).
                if !(expand != nil && session.canGoBack), dictionaryModel.profile.display.showTags,
                   let level = session.currentTerms.first?.jlptLevel {
                    Text(verbatim: level).font(Atelier.font(12, weight: .bold)).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .foregroundStyle(Atelier.onAccentInk)
                        .background(Atelier.Tint.read, in: Capsule())
                        .accessibilityLabel(Text("Niveau JLPT \(level)"))
                }
            }
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Un kanji ouvert seul n'a ni carte ni enregistrement à lui.
            if !session.isKanjiAlone {
                if onAddCard != nil { cardAction }
                action("speaker.wave.2", String(localized: "Écouter"), tint: Atelier.Tint.read) {
                    if let term = session.currentTerms.first { handle(.audio(term: term.expression, reading: term.reading)) }
                }
                .disabled(session.currentTerms.isEmpty)
            }
            savedAction
            Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 52).contentShape(Rectangle()) }
                .accessibilityLabel("Fermer")
        }
        .buttonStyle(PressScale())
        .font(Atelier.font(15, weight: .semibold))
        .foregroundStyle(Atelier.textSecondary)
        .padding(.horizontal, 8).padding(.top, 4)
    }

    /// Le mot, chacun de ses kanji, ses formes, ses exemples.
    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(session.availableTabs, id: \.self) { tab in
                    let selected = tab == session.tab
                    Button { session.select(tab) } label: {
                        tabTitle(tab)
                            .foregroundStyle(selected ? Atelier.Tint.japanese : Atelier.textSecondary)
                            .padding(.horizontal, 16).frame(minWidth: 60, minHeight: 48)
                            .overlay(alignment: .bottom) { if selected { Rectangle().fill(Atelier.Tint.japanese).frame(height: 2) } }
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
    }

    private func tabTitle(_ tab: LookupSession.Tab) -> some View {
        Group {
            switch tab {
            case .word: Text("Mot")
            case .kanji(let character): Text(verbatim: character).font(.custom("HiraginoSans-W6", size: 18))
            case .forms: Text("Formes")
            case .examples:
                let count = session.examples.count
                if count == 0 { Text("Exemples") } else { Text("Exemples \(count)") }
            }
        }
        .font(Atelier.font(15, weight: .semibold)).lineLimit(1)
    }

    /// Une pastille par dictionnaire qui connaît le mot : la toucher montre ce qu'il en dit.
    private var sourceBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(session.sources, id: \.self) { title in
                    let selected = title == session.source
                    Button { session.source = title } label: {
                        Text(verbatim: DictionaryCatalog.shortName(title)).font(Atelier.font(13, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(selected ? Atelier.Tint.japanese : Atelier.textSecondary)
                            .padding(.horizontal, 12).frame(minHeight: 28)
                            .background(selected ? Atelier.Tint.japanese.opacity(0.18) : Atelier.surfaceHigh, in: Capsule())
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
        }
        .buttonStyle(.plain)
    }

    private var isKanji: Bool { if case .kanji? = session.current { return true } else { return false } }

    /// Petite action de l'en-tête : l'icône et son nom dessous, 56 × 52 points à toucher.
    private func action(_ icon: String, _ name: String, tint: Color, busy: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 3) {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Image(systemName: icon).font(Atelier.font(17, weight: .semibold)) }
                }
                .frame(height: 20)
                Text(verbatim: name).font(Atelier.font(11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(tint)
            .frame(width: 56, height: 52).contentShape(Rectangle())
        }
    }

    @ViewBuilder private var cardAction: some View {
        let term = session.currentTerms.first
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if let card = term.flatMap(existingCard) {
            action("checkmark", String(localized: "Voir"), tint: NewLayoutInk.accent) { open(card) }
        } else if library == nil, let term, added.contains(cardKey(term)) {
            // Dictionnaire et Lexique ne savent pas montrer la carte.
            action("checkmark", String(localized: "Ajoutée"), tint: NewLayoutInk.accent) {}.disabled(true)
        } else {
            addAction(term)
        }
        #else
        addAction(term)
        #endif
    }

    private func addAction(_ term: TermResult?) -> some View {
        let busy = term != nil && addingCard == term?.id
        return action("plus", String(localized: "Carte"), tint: NewLayoutInk.accent, busy: busy) {
            guard let term, addingCard != term.id else { return }
            addingCard = term.id
            handle(.card(index: 0))
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if addingCard == term.id { addingCard = nil }
            }
        }
        .disabled(term == nil || busy)
    }

    /// Garde le mot ou le kanji dans sa liste. Ne crée pas de carte.
    private var savedAction: some View {
        let entry = savedEntry, saved = entry.map(dictionaryModel.isSaved) ?? false
        let list = entry?.kind == .kanji ? String(localized: "Mes kanji") : String(localized: "Mes mots")
        return action(saved ? "star.fill" : "star", list, tint: Atelier.Tint.japanese) {
            guard let entry else { return }
            dictionaryModel.toggleSaved(entry)
            let message = saved ? String(localized: "Retiré de \(list)") : String(localized: "Ajouté à \(list)")
            Task { [toast = $toast] in await Self.show(message, in: toast) }
        }
        .disabled(entry == nil)
        .accessibilityLabel(saved ? String(localized: "Retirer des mots enregistrés") : String(localized: "Enregistrer"))
    }

    private func measure(_ value: Binding<CGFloat>) -> some View {
        GeometryReader { area in
            Color.clear.onAppear { value.wrappedValue = area.size.height }.onChange(of: area.size.height) { value.wrappedValue = $0 }
        }
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    /// Pourquoi rien n'est à traduire ; la ligne reste, grisée.
    private var untranslatable: String? {
        guard !canTranslate, case .terms(_, let results)? = session.current else { return nil }
        return results.isEmpty ? String(localized: "Aucun résultat") : String(localized: "Mot sans japonais")
    }

    private var canTranslate: Bool { !session.senses.isEmpty || !session.explanations.isEmpty || shownDeepLTerm != nil }

    /// DeepL traduit le mot, pas ses kanji.
    private var shownDeepLTerm: TermResult? { session.tab == .word ? deepLTerm : nil }

    /// Mots gardés pour le mot affiché, dans l'ordre de ses sens.
    private var keptWords: [KeptWord] {
        // Sans lecture : un kanji, ou un mot gardé avant qu'un dictionnaire donne la sienne.
        let reading = session.shownTerms.first?.reading ?? ""
        return session.senses.filter { $0.reading.isEmpty || $0.reading == reading }.compactMap { frenchWords.words[$0] }
    }

    /// Menu replié : le mot gardé, sinon la traduction DeepL déjà reçue.
    private var translation: (text: String, kept: Bool)? {
        if let word = keptWords.first { return (word.text, true) }
        return shownDeepLTerm.flatMap(translations.entry(for:)).map { ($0.text, $0.status == .liked || $0.status == .edited) }
    }

    private var deepLBusy: Bool { deepLTerm.map { translating.contains(DefinitionTranslations.key($0)) } ?? false }

    private var translateRow: some View {
        HStack(spacing: 0) {
            translateToggle
            // Lequel traduit : seulement si les deux sont installés.
            if canTranslate, PageTranslator.models.allSatisfy(ModelStore.shared.isInstalled) {
                Picker("Traducteur", selection: $wordTranslator) {
                    Text(verbatim: "Qwen").tag(ModelSpec.qwen35chat4b.id)
                    Text(verbatim: "Hy-MT3").tag(ModelSpec.hymt3.id)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .padding(.trailing, 14)
            }
        }
    }

    private var translateToggle: some View {
        Button { session.menuOpen.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "character.bubble")
                Text("Traduire").fixedSize()
                if let untranslatable {
                    Text(verbatim: untranslatable).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                } else if !session.menuOpen, let translation {
                    Text(verbatim: "· \(translation.text)").foregroundStyle(Atelier.textPrimary)
                    if translation.kept { Image(systemName: "checkmark").font(Atelier.font(13, weight: .bold)).foregroundStyle(Atelier.Tint.read) }
                }
                Spacer(minLength: 0)
                if !session.menuOpen, session.asking || deepLBusy {
                    ProgressView().controlSize(.small)
                } else if !session.menuOpen, let term = shownDeepLTerm, translateErrors[DefinitionTranslations.key(term)] != nil {
                    // La cause est écrite dans le menu.
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Atelier.Tint.annotate)
                }
                if canTranslate {
                    Image(systemName: "chevron.down").font(Atelier.font(13, weight: .semibold))
                        .rotationEffect(.degrees(session.menuOpen ? 0 : 180))
                }
            }
            .font(Atelier.font(15, weight: .semibold)).lineLimit(1)
            .foregroundStyle(Atelier.Tint.ai)
            .padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canTranslate)
    }

    private var translateMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let french = session.frenchDefinition {
                (Text("Ton dictionnaire français dit :") + Text(verbatim: " \(french)").bold().foregroundColor(Atelier.textPrimary)).menuNote()
            }
            // Lu à l'ouverture : le modèle ne s'installe pas pendant que le menu est ouvert.
            let canAsk = PageTranslator.forWord != nil
            if !canAsk, !session.senses.isEmpty || !session.explanations.isEmpty {
                Text("Installe Qwen3.5-4B dans Réglages → IA et texte des pages → Traduire.").menuNote()
                if !session.senses.isEmpty { Text("Tu peux quand même écrire ta traduction.").menuNote() }
            }
            // Deux dictionnaires qui disent la même chose : une seule ligne (recette 1.8.6 (140)).
            let places = EnglishSenses.distinct(session.places) { frenchWords.words[$0] != nil }
            ForEach(Array(places.enumerated()), id: \.element.sense) { index, place in
                if index > 0 { Divider().overlay(Atelier.hairline) }
                // Même graphie, autre lecture (人気 : にんき, ひとけ) : elle est dite.
                let other = place.sense.reading == session.currentTerms.first?.reading ?? "" ? "" : " \(place.sense.reading)"
                line(place.sense, title: isKanji ? String(localized: "Sens (anglais)") : String(localized: "Sens \(index + 1) (anglais)") + other, gloss: place.question, canAsk: canAsk)
            }
            if let word = session.wholeWord { line(word, title: word.expression, canAsk: canAsk) }
            ForEach(session.explanations, id: \.self) { explanation in
                if !session.senses.isEmpty || explanation != session.explanations.first { Divider().overlay(Atelier.hairline) }
                let several = session.explanations.count > 1 ? " (\(explanation.dictionary))" : ""
                FrenchTextLine(title: String(localized: "Explication japonaise") + several, text: explanation.text,
                               state: session.texts[explanation.text], canAsk: canAsk) { session.translate(explanation.text) }
            }
            if let term = shownDeepLTerm {
                let key = DefinitionTranslations.key(term)
                Divider().overlay(Atelier.hairline)
                DefinitionTranslationLine(term: term, busy: translating.contains(key), error: translateErrors[key],
                                          correcting: $session.correcting) { Task { await translateFrench(term) } }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ sense: KeptWord.Sense, title: String, gloss: String = "", canAsk: Bool) -> some View {
        FrenchWordLine(title: title, gloss: gloss, row: session.row(for: sense), kept: frenchWords.words[sense],
                       canAsk: canAsk) { act($0, $1, on: sense) }
    }

    /// Phrases du livre ouvert qui contiennent le mot, trois au plus, lues seulement quand l'onglet « Exemples » s'ouvre.
    private func loadBookExamples() async {
        guard session.tab == .examples, let word = session.currentTerms.first?.expression, !session.knowsBook(word), let library,
              let document = library.documents.first(where: { $0.id == library.openDocumentId }) else { return }
        let id = document.id, pages = document.pageCount
        let work = Task.detached(priority: .userInitiated) {
            var found: [(text: String, page: Int)] = []
            for page in 0..<pages where found.count < 3 && !Task.isCancelled {
                let shown = ReservedSentences.hide(DocumentAITextStore.read(documentId: id, reader: ModelSpec.ovisocr2.id, page: page) ?? "", documentId: id, page: page)
                for text in WordExamples.sentences(in: shown, with: word)
                where found.count < 3 && !found.contains(where: { $0.text == text }) { found.append((text, page)) }
            }
            return found
        }
        let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        session.add(book: found.map { .book($0.text, source: String(localized: "Ton livre · p. \(document.pageLabel($0.page))")) }, for: word)
    }

    private func cardKey(_ term: TermResult) -> String { StudyCard.key(expression: term.expression, reading: term.reading) }

    private func existingCard(_ term: TermResult) -> StudyCard? { card?.key == cardKey(term) ? card : nil }

    private func loadCard(_ term: TermResult) {
        guard let library else { return }
        do { card = try library.review.store.card(key: cardKey(term)) } catch {
            card = nil
            Diagnostics.failure("carte_du_mot_lecture", zone: .cartes, error: error, documentId: nil, once: true)
        }
    }

    private func open(_ card: StudyCard) {
        session.presenting = true
        openedCard = card
    }

    /// Prochaine révision et origine de la carte ; toute la ligne l'ouvre.
    private func cardStatus(_ card: StudyCard) -> some View {
        Button { open(card) } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                Group {
                    if let library, let source = CardTrip.source(of: card, in: library) {
                        Text("Dans tes cartes · \(card.nextReviewLabel) · \(source.document.title), p. \(source.document.pageLabel(source.page))")
                    } else {
                        Text("Dans tes cartes · \(card.nextReviewLabel)")
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
            }
            .font(Atelier.font(13, weight: .semibold))
            // Le vert d'iOS ne se lit pas sur un fond clair.
            .foregroundStyle(Theme.current.colorScheme == .light ? Color(red: 0.12, green: 0.5, blue: 0.23) : .green)
            .padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Feuille fermée : la fiche se ferme, puis le livre va à la page.
    private func leaveCard() {
        session.presenting = false
        guard let library, let target = cardPage, library.openDocumentId != nil else { return }
        cardPage = nil
        close()
        CardTrip.visit(target.documentId, page: target.page, in: library)
    }
    #endif

    private func handle(_ message: LookupMessage) {
        // Second toucher parti de la page que la recherche en cours remplace : il l'annulerait, et Retour tomberait sur
        // une page qui se charge sans fin (relecture Codex).
        if case .loading? = session.current { return }
        switch message {
        case .lookup(let text): session.push(text)
        // Un kanji du mot a déjà son onglet.
        case .kanji(let c): if session.tab == .word, session.availableTabs.contains(.kanji(c)) { session.select(.kanji(c)) } else { session.pushKanji(c) }
        case .open(let term, let reading): session.push(term, preferredReading: reading)
        // Ne capture que le modèle et le message : une lecture audio lente ne garde ni le popup ni le lecteur (revue R2 Codex).
        case .audio(let term, let reading):
            Task { [dictionaryModel, toast = $toast] in
                guard await dictionaryModel.playAudio(term: term, reading: reading) == .notFound else { return }
                // Le mot est nommé : la réponse peut arriver sur la fiche suivante.
                await Self.show(String(localized: "Pas d’audio pour « \(term) »."), in: toast)
            }
        case .page(let row, let rank):
            #if os(iOS) && !targetEnvironment(macCatalyst)
            guard row == session.rowID("l-1-0"), let shelf = bookShelf, let found = session.linksKey.flatMap({ session.links[$0]?.sightings }), found.indices.contains(rank) else { return }
            close()
            shelf.open(found[rank].documentId, found[rank].page)
            #endif
        // Bouton d'une phrase d'exemple, sinon étiquette des traductions du mot.
        case .translate(let row):
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if session.tab == .examples {
                if let rank = row.flatMap({ row in session.examples.indices.first { session.rowID("e-\($0)-0") == row } }) { session.translate(session.examples[rank].text) }
                return
            }
            #endif
            session.menuOpen = true
        case .card(let index):
            let terms = session.currentTerms
            guard terms.indices.contains(index) else { return }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            let term = EnglishSenses.term(terms[index], withFrench: FrenchWords.shared.french(for: terms[index]))
            #else
            let term = terms[index]
            #endif
            guard let message = onAddCard?(term) else { return }
            Task { [toast = $toast] in await Self.show(message, in: toast) }
        }
    }

    @MainActor private static func show(_ message: String, in toast: Binding<String?>) async {
        toast.wrappedValue = message
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if toast.wrappedValue == message { toast.wrappedValue = nil }
    }

    private func translateFrench(_ term: TermResult) async {
        let key = DefinitionTranslations.key(term)
        // Déjà demandée, puis mot quitté et retrouvé : pas de seconde demande au quota.
        guard translating.insert(key).inserted else { return }
        translateErrors[key] = nil
        defer { translating.remove(key) }
        do { try await translations.translate(term) } catch {
            // Demande automatique coupée en changeant de mot : pas une erreur à retrouver au retour.
            guard !Task.isCancelled else { return }
            Diagnostics.failure("traduction_definition", zone: .traduction, error: error, documentId: nil)
            translateErrors[key] = error.localizedDescription
        }
    }
}
