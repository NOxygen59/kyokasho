// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import ReaderCore
import ReviewKit
import SwiftUI
#if os(iOS) && !targetEnvironment(macCatalyst)
import GLMOCRKit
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

    let dictionary: DictionaryModel
    @Published private(set) var stack: [Page] = [] {
        didSet {
            stackRevision &+= 1
            let page = pageID
            trail.follow(depth: stack.count)
            if pageID != page { menuOpen = false }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            placesCache = nil
            if !writing.isEmpty { writing = [] }
            // Une réponse ne vaut que pour le mot affiché ; un dictionnaire ajouté à la fiche ne la coupe pas.
            if let asked, headword?.expression != asked.expression { stopFrench() }
            #endif
        }
    }
    private var trail = PageTrail()
    /// Page affichée, la même de « chargement » à ses résultats, retrouvée au retour : la vue web y attache sa position.
    var pageID: Int { trail.current }
    private var requestID = UUID()
    /// Change à chaque modification de la pile : sert de clé au HTML déjà construit.
    private var stackRevision = 0
    private struct HTMLKey: Equatable {
        var revision: Int
        var canAddCards: Bool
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
    /// Menu « Traduire » ouvert ; refermé à chaque nouveau mot. L'ouvrir ne lance rien.
    @Published var menuOpen = false {
        didSet {
            guard !menuOpen else { return }
            if correcting { correcting = false }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if !writing.isEmpty { writing = [] }
            #endif
        }
    }
    /// La traduction DeepL est en cours de correction.
    @Published var correcting = false
    /// Le menu ouvert attend un choix ou une saisie : relâcher Maj, survoler un autre mot ou sortir de la fiche ne la ferme
    /// ni ne la change. Un toucher ailleurs, si. Menu replié, rien ne le montrerait : la fiche redevient libre.
    var held: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return menuOpen && (correcting || senses.contains { french[$0] != nil || writing.contains($0) })
        #else
        return false
        #endif
    }

    init(dictionary: DictionaryModel) {
        self.dictionary = dictionary
    }

    var current: Page? { stack.last }
    var canGoBack: Bool { stack.count > 1 }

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
    private var askTask: Task<Void, Never>?
    private var placesCache: [EnglishSenses.Place]?

    /// Sens anglais de la page affichée, chacun avec sa ligne dans le menu.
    var places: [EnglishSenses.Place] {
        if let placesCache { return placesCache }
        var places: [EnglishSenses.Place] = []
        if case .kanji(let kanji)? = current { places = EnglishSenses.places(in: kanji) }
        else if headword != nil { places = EnglishSenses.places(in: currentTerms) }
        placesCache = places
        return places
    }

    /// Le mot lui-même, quand la fiche n'a aucun sens anglais.
    var wholeWord: KeptWord.Sense? {
        guard let headword, places.isEmpty else { return nil }
        return KeptWord.Sense(expression: headword.expression, reading: currentTerms.first?.reading ?? "")
    }

    /// Tout ce que le menu peut traduire.
    var senses: [KeptWord.Sense] { places.map(\.sense) + [wholeWord].compactMap { $0 } }

    var asking: Bool { asked != nil }

    /// Ce que dit déjà un dictionnaire français.
    var frenchDefinition: String? {
        if case .kanji(let kanji)? = current { return EnglishSenses.french(in: kanji) }
        return headword == nil ? nil : EnglishSenses.french(in: currentTerms)
    }

    /// Version de la page : un geste venu d'une page déjà remplacée est ignoré.
    func rowID(_ place: EnglishSenses.Place) -> String { "\(stackRevision).\(place.id)" }

    func row(for sense: KeptWord.Sense) -> FrenchRow {
        let words = FrenchWords.shared.words
        if let row = french[sense] { return row }
        // Les propositions d'alors restent sous les yeux : changer d'avis ne relance pas l'IA.
        if let kept = words[sense] { return kept.choices.isEmpty ? .ask(old: []) : .choices(kept.choices, note: nil) }
        var old = KeptWord.orphans(of: sense, shown: Set(places.map(\.sense)), in: words.values)
        // Réponses reçues avant l'ajout d'un dictionnaire : elles restent proposées.
        if case .choices(let choices, _)? = french[KeptWord.Sense(expression: sense.expression)] {
            old += choices.map(\.text).filter { !old.contains($0) }
        }
        return .ask(old: old)
    }

    /// Geste sur une ligne. `book` est à la fiche, qui sait ouvrir les dictionnaires.
    func act(_ action: String, _ text: String, on sense: KeptWord.Sense) {
        let kept = FrenchWords.shared.words[sense]
        if action == "pen" { writing.insert(sense) } else { writing.remove(sense) }
        // Propositions sous les yeux, sinon celles gardées avec le mot : garder ou retirer un mot ne les perd pas.
        var choices = kept?.choices ?? []
        if case .choices(let shown, _)? = french[sense] { choices = shown }
        switch action {
        case "go": ask(sense)
        case "stop": stopFrench()
        // Le mot gardé, touché une seconde fois : il ne l'est plus, ses propositions restent.
        // Champ vidé puis validé : pareil. Sans mot gardé, rien à retirer.
        case "write" where text.isEmpty && kept == nil: break
        case "pick" where text == kept?.text, "write" where text.isEmpty: keep(nil, for: sense, choices: choices)
        case "pick", "write":
            if asked == sense { stopFrench() }
            keep(KeptWord(sense: sense, text: text, choices: choices), for: sense, choices: choices)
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
        if let asked, french[asked] == .busy { french[asked] = nil }
        asked = nil
    }

    private func ask(_ sense: KeptWord.Sense) {
        stopFrench()
        guard let word = JapaneseHeadword(sense.expression) else { return }
        let journey = DiagnosticJourney(.traduction, "mot_fr")
        func fail(_ note: String) { french[sense] = .choices([], note: note) }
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
        askTask = Task { [weak self] in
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
        guard let term = currentTerms.first else {
            guard case .terms(let q, _)? = current, stack.count == 1, q == explicitQuery else { return nil }
            return JapaneseHeadword(q)
        }
        return JapaneseHeadword(term.expression)
    }

    /// Dictionnaire ajouté depuis la fiche vide : même mot, même lecture, traduction gardée.
    func refreshAfterInstall() {
        guard !canGoBack else { return }
        switch current {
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
            let results = await Task.detached(priority: .userInitiated) {
                DictionaryOperations.findTerms(translator, word, options: options,
                                               find: { try $0.findFrenchTerms($1, options: $2) })
            }.value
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
        #endif
        stack = []
        push(text, preferredReading: preferredReading)
    }

    /// `refreshing` : la page affichée reste en place jusqu'aux résultats, sans couper une traduction en cours.
    func push(_ text: String, preferredReading: String? = nil, refreshing: Bool = false) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        requestID = UUID()
        let request = requestID
        Diagnostics.log("Recherche dictionnaire démarrée", "lookup")
        if !refreshing { stack.append(.loading(query)) }
        let depth = stack.count
        Task {
            var results = await dictionary.lookup(query)
            guard requestID == request, stack.count == depth else { return }
            if let preferredReading, let index = results.firstIndex(where: {
                $0.expression == query && $0.reading == preferredReading
            }), index != 0 {
                results.insert(results.remove(at: index), at: 0)
            }
            Diagnostics.log("Recherche dictionnaire terminée : \(results.count) résultats", "lookup")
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
                let results = await dictionary.lookup(character)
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
    }

    func clear() {
        requestID = UUID()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        explicitQuery = nil
        startReading = nil
        startQuery = nil
        stopFrench()
        french = [:]
        #endif
        stack = []
        match = nil
    }

    /// HTML de la page affichée. Gardé tant que rien ne change : le popup se redessine souvent
    /// (toast, sélection…) et reconstruire tout le HTML à chaque fois coûtait pour rien.
    func html(canAddCards: Bool) -> String {
        let key = HTMLKey(revision: stackRevision, canAddCards: canAddCards,
                          options: dictionary.profile.display, dictionaries: dictionary.dictionaries)
        if let htmlCache, htmlCache.key == key { return htmlCache.html }
        var renderer = dictionary.renderer(canAddCards: canAddCards)
        renderer.rubies = { Furigana.rubies(for: $0).map { ($0.utf16, $0.reading) } }
        let html: String
        switch current {
        case .terms(let q, let r)?: html = renderer.page(terms: r, dictionaries: dictionary.dictionaries, query: q)
        case .kanji(let k)?: html = renderer.page(kanji: k)
        default: html = renderer.page(terms: [], dictionaries: [], query: nil).replacingOccurrences(of: "Aucun résultat.", with: "…")
        }
        htmlCache = (key, html)
        return html
    }

    var currentTerms: [TermResult] {
        if case .terms(_, let r)? = current { return r }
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
    /// Bulle de la fenêtre OCR : mot et définitions seulement (`GlossaryRenderer.compactCSS`).
    var compact = false
    /// Lecteur : cartes et livres, pour montrer la carte déjà faite d'un mot (iPad). Absent de Dictionnaire et du Lexique.
    var library: AppModel? = nil
    /// Bulle : ouvre la même fiche en grand.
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

    /// Résultats qui ont déjà une carte (✓) : posés sur la page sans la recharger, une saisie en cours reste.
    private var carded: [Int] {
        onAddCard == nil ? [] : session.currentTerms.indices.filter { added.contains(session.currentTerms[$0].id) }
    }

    /// Mots gardés, sous leur sens dans la page. Demander et choisir se fait dans le menu.
    private var keptRows: [String: String] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        Dictionary(uniqueKeysWithValues: session.places.compactMap { place in
            frenchWords.words[place.sense].map { (session.rowID(place), FrenchRow.kept($0.text)) }
        })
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

    private var pageHTML: String {
        let rendered = session.html(canAddCards: onAddCard != nil)
        return compact ? GlossaryRenderer.compact(rendered) : rendered
    }

    private var savedEntry: DictionaryModel.SavedEntry? {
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
            translateRow
            Divider().overlay(Atelier.hairline)
            if session.menuOpen {
                // La hauteur de son contenu, 45 % de la fiche au plus : les définitions restent visibles dessous.
                ScrollView { translateMenu.background(measure($menuHeight)) }
                    .frame(height: min(max(menuHeight, 44), height * 0.45))
                    .background(Atelier.Tint.ai.opacity(0.05))
                Divider().overlay(Atelier.hairline)
            }
            #endif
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
                LookupWebView(html: pageHTML, rows: keptRows, carded: carded, page: session.pageID,
                              mediaRoot: dictionaryModel.database?.mediaRoot) { message in
                    handle(message)
                }
            }
        }
        .background(measure($height))
        // Pas par-dessus le menu : il couvrirait sa dernière ligne.
        .overlay(alignment: .bottomTrailing) {
            if let expand, !session.menuOpen {
                Button(action: expand) {
                    Label("Agrandir", systemImage: "arrow.up.left.and.arrow.down.right").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).tint(Atelier.Tint.japanese).controlSize(.small)
                .padding(8)
            }
        }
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
        .sheet(isPresented: $catalog) {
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
        .sheet(item: $openedCard, onDismiss: leaveCard) { card in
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
        .sheet(isPresented: $manage) {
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

    /// En-tête (maquette VAGUE-139) : le mot, son niveau, puis les actions, petites et nommées. Le grand titre avec ses
    /// furigana est celui de la page. Dans la bulle, le mot se coupe avant les actions.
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
                Text(session.current?.title ?? "").font(.custom("HiraginoSans-W6", size: 16)).lineLimit(1)
                    .foregroundStyle(Atelier.textPrimary)
                if case .loading? = session.current { ProgressView().controlSize(.small).tint(Atelier.Tint.japanese) }
                // Même préférence que les étiquettes des définitions (Réglages du dictionnaire → Étiquettes).
                if !(compact && session.canGoBack), dictionaryModel.profile.display.showTags,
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
            // Un kanji n'a ni carte ni enregistrement à lui.
            if !isKanji {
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
        .padding(.horizontal, 8)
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
        let list = isKanji ? String(localized: "Mes kanji") : String(localized: "Mes mots")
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
        guard session.senses.isEmpty, deepLTerm == nil, case .terms(_, let results)? = session.current else { return nil }
        return results.isEmpty ? String(localized: "Aucun résultat") : String(localized: "Mot sans japonais")
    }

    /// Menu replié : le mot gardé, sinon la traduction DeepL déjà reçue.
    private var translation: (text: String, kept: Bool)? {
        // Sans lecture : un kanji, ou un mot gardé avant qu'un dictionnaire donne la sienne.
        let reading = session.currentTerms.first?.reading ?? ""
        if let word = session.senses.lazy.filter({ $0.reading.isEmpty || $0.reading == reading })
            .compactMap({ frenchWords.words[$0]?.text }).first { return (word, true) }
        return deepLTerm.flatMap(translations.entry(for:)).map { ($0.text, $0.status == .liked || $0.status == .edited) }
    }

    private var deepLBusy: Bool { deepLTerm.map { translating.contains(DefinitionTranslations.key($0)) } ?? false }

    private var translateRow: some View {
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
                if !session.menuOpen, session.asking || deepLBusy { ProgressView().controlSize(.small) }
                Image(systemName: "chevron.down").font(Atelier.font(13, weight: .semibold))
                    .rotationEffect(.degrees(session.menuOpen ? 180 : 0))
            }
            .font(Atelier.font(15, weight: .semibold)).lineLimit(1)
            .foregroundStyle(Atelier.Tint.ai)
            .padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(session.senses.isEmpty && deepLTerm == nil)
    }

    private var translateMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let french = session.frenchDefinition {
                (Text("Ton dictionnaire français dit :") + Text(verbatim: " \(french)").bold().foregroundColor(Atelier.textPrimary)).menuNote()
            }
            // Lu à l'ouverture : le modèle ne s'installe pas pendant que le menu est ouvert.
            let canAsk = PageTranslator.forWord != nil
            if !canAsk, !session.senses.isEmpty {
                Text("Installe Qwen3.5-4B dans Réglages → IA et texte des pages → Traduire.").menuNote()
                Text("Tu peux quand même écrire ta traduction.").menuNote()
            }
            // Deux dictionnaires qui disent la même chose : une seule ligne (recette 1.8.6 (140)).
            let places = EnglishSenses.distinct(session.places) { frenchWords.words[$0] != nil }
            ForEach(Array(places.enumerated()), id: \.element.place.sense) { index, item in
                let place = item.place
                if index > 0 { Divider().overlay(Atelier.hairline) }
                // Même graphie, autre lecture (人気 : にんき, ひとけ) : elle est dite.
                let other = place.sense.reading == session.currentTerms.first?.reading ?? "" ? "" : " \(place.sense.reading)"
                line(place.sense, title: isKanji ? String(localized: "Sens") : String(localized: "Sens \(index + 1)") + other, gloss: place.question, canAsk: canAsk)
            }
            if let word = session.wholeWord { line(word, title: word.expression, canAsk: canAsk) }
            if let term = deepLTerm {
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
        FrenchWordLine(title: title, gloss: gloss, row: session.row(for: sense), kept: frenchWords.words[sense]?.text,
                       canAsk: canAsk) { act($0, $1, on: sense) }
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
        guard let library, let target = cardPage, let current = library.openDocumentId else { return }
        cardPage = nil
        close()
        CardTrip.shared.start(documentId: target.documentId, page: target.page, from: .book(current))
        guard current != target.documentId else { return }
        // La fiche agrandie est elle-même une feuille : elle finit de partir avant que son lecteur soit remplacé.
        let serial = library.openRequestSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if library.openRequestSerial == serial, library.openDocumentId == current { library.openDocumentId = target.documentId }
            else if library.openDocumentId != target.documentId { CardTrip.shared.opened(library.openDocumentId) }
        }
    }
    #endif

    private func handle(_ message: LookupMessage) {
        // Second toucher parti de la page que la recherche en cours remplace : il l'annulerait, et Retour tomberait sur
        // une page qui se charge sans fin (relecture Codex).
        if case .loading? = session.current { return }
        switch message {
        case .lookup(let text): session.push(text)
        case .kanji(let c): session.pushKanji(c)
        // Ne capture que le modèle et le message : une lecture audio lente ne garde ni le popup ni le lecteur (revue R2 Codex).
        case .audio(let term, let reading):
            Task { [dictionaryModel, toast = $toast] in
                guard await dictionaryModel.playAudio(term: term, reading: reading) == .notFound else { return }
                // Le mot est nommé : la réponse peut arriver sur la fiche suivante.
                await Self.show(String(localized: "Pas d’audio pour « \(term) »."), in: toast)
            }
        // Mot gardé touché dans la page.
        case .translate: session.menuOpen = true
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
