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
            trail.follow(depth: stack.count)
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
    /// Une ligne « FR » attend un choix ou une saisie : relâcher Maj, survoler un autre mot ou sortir de la fiche ne la ferme
    /// ni ne la change. Un toucher ailleurs, si.
    var held: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        return (places.map(\.sense) + [wholeWord].compactMap { $0 }).contains { sense in
            if case .kept? = french[sense] { return false }
            return french[sense] != nil || writing.contains(sense)
        }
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
    /// Lignes « FR » en cours ou ouvertes, tant que la fiche vit ; les mots gardés sont dans `FrenchWords`.
    @Published private(set) var french: [KeptWord.Sense: FrenchRow] = [:]
    /// Lignes où le crayon est ouvert.
    @Published private var writing: Set<KeptWord.Sense> = []
    /// Sens demandé à l'IA : un seul à la fois, comme le modèle.
    private var asked: KeptWord.Sense?
    private var askTask: Task<Void, Never>?
    private var placesCache: [EnglishSenses.Place]?

    /// Sens anglais de la page affichée, chacun avec sa ligne.
    var places: [EnglishSenses.Place] {
        if let placesCache { return placesCache }
        let places = headword == nil ? [] : EnglishSenses.places(in: currentTerms)
        placesCache = places
        return places
    }

    /// Ligne du mot lui-même, sous l'en-tête : seulement si aucun sens n'a la sienne et qu'il n'y a pas de français.
    var wholeWord: KeptWord.Sense? {
        guard let headword, places.isEmpty else { return nil }
        if case .kanji(let kanji)? = current, EnglishSenses.hasFrench(kanji) { return nil }
        if let first = currentTerms.first, EnglishSenses.hasFrench(first) || EnglishSenses.isOnlyName(first) { return nil }
        return KeptWord.Sense(expression: headword.expression, reading: currentTerms.first?.reading ?? "")
    }

    /// Version de la page : un geste venu d'une page déjà remplacée est ignoré.
    func rowID(_ place: EnglishSenses.Place) -> String { "\(stackRevision).\(place.id)" }

    func row(for sense: KeptWord.Sense) -> FrenchRow {
        let words = FrenchWords.shared.words
        if let row = french[sense] { return row }
        if let kept = words[sense] { return .kept(kept.text, lookup: FrenchRow.isSingleWord(kept.text)) }
        var old = KeptWord.orphans(of: sense, shown: Set(places.map(\.sense)), in: words.values)
        // Réponses reçues avant l'ajout d'un dictionnaire : elles restent proposées.
        if case .choices(let choices, _, _)? = french[KeptWord.Sense(expression: sense.expression)] {
            old += choices.map(\.text).filter { !old.contains($0) }
        }
        return .ask(old: old)
    }

    /// Geste sur une ligne. `book` est à la fiche, qui sait ouvrir les dictionnaires.
    func act(_ action: String, _ text: String, on sense: KeptWord.Sense) {
        let kept = FrenchWords.shared.words[sense]
        if action == "pen" { writing.insert(sense) } else { writing.remove(sense) }
        switch action {
        case "go": ask(sense)
        case "stop": stopFrench()
        case "open": french[sense] = .choices(kept?.choices ?? [], selected: kept?.text, note: nil)
        case "pick" where text == kept?.text: french[sense] = nil
        case "pick", "write":
            if asked == sense { stopFrench() }
            var choices = kept?.choices ?? []
            if case .choices(let shown, _, _)? = french[sense] { choices = shown }
            let word = KeptWord(sense: sense, text: String(text.prefix(80)), choices: choices)
            do {
                try FrenchWords.shared.set(word, for: sense)
                french[sense] = nil
            } catch {
                french[sense] = .choices(choices, selected: kept?.text, note: String(localized: "Mot non enregistré : \(error.localizedDescription)"))
            }
        default: break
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
        func fail(_ note: String) { french[sense] = .choices([], selected: nil, note: note) }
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
                self.french[sense] = .choices(choices, selected: nil, note: nil)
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

    func back() {
        if stack.count > 1 { requestID = UUID(); stack.removeLast() }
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
    /// Grande fiche du premier mot (maquette E0) au-dessus des définitions, **seulement** dans
    /// le lecteur et son panneau ; les écrans Dictionnaire et Lexique de l'accueil restent inchangés.
    var showsWordCard = false
    /// Ajoute une carte ; renvoie un petit message à afficher (doublon, erreur…), ou `nil`.
    var onAddCard: ((TermResult) -> String?)? = nil
    /// Bulle de la fenêtre OCR : mot et définitions seulement (`GlossaryRenderer.compactCSS`).
    var compact = false
    /// Lecteur : cartes et livres, pour montrer la carte déjà faite d'un mot (iPad).
    var library: AppModel? = nil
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
    /// Par mot (`DefinitionTranslations.key`) : l'attente ou l'erreur de l'un ne s'affiche pas sur un autre.
    @State private var translating: Set<String> = []
    @State private var translateErrors: [String: String] = [:]
    @State private var editingFrench = false
    @State private var frenchDraft = ""
    /// Ajout de carte en cours depuis la fiche : un second toucher n'est pas compté comme doublon (revue R2 Codex).
    @State private var addingCard = false

    /// Premier mot trouvé, s'il n'a que des définitions anglaises (traduction française possible).
    private var englishTerm: TermResult? {
        // Une définition du dictionnaire français → français est déjà en français : pas de traduction DeepL à proposer
        // (le repérage de l'anglais, par lettres ASCII, la prendrait pour de l'anglais ; PLAN-DICO-FR-001).
        guard let term = session.currentTerms.first,
              !FrenchLookup.isFrenchMonolingual(title: term.definitions.first?.dictionaryTitle ?? ""),
              EnglishSenses.isEnglish(DefinitionTranslations.source(term)) else { return nil }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // Sans clé DeepL ni traduction : rien à montrer, la ligne « FR » s'en charge.
        guard deepl.hasKey || translations.entry(for: term) != nil else { return nil }
        #endif
        return term
    }

    /// Résultats qui ont déjà une carte (✓) : posés sur la page sans la recharger, une saisie en cours reste.
    private var carded: [Int] {
        onAddCard == nil ? [] : session.currentTerms.indices.filter { added.contains(session.currentTerms[$0].id) }
    }

    private var frenchRows: [String: String] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        Dictionary(uniqueKeysWithValues: session.places.map { (session.rowID($0), session.row(for: $0.sense).html) })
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

    private var deeplBlock: String? {
        englishTerm.map {
            let key = DefinitionTranslations.key($0)
            return DefinitionTranslationHTML.block(entry: translations.entry(for: $0), hasKey: deepl.hasKey,
                                                   busy: translating.contains(key), error: translateErrors[key])
        }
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
            HStack(spacing: 8) {
                if session.canGoBack {
                    Button { session.back() } label: { Image(systemName: "chevron.left") }
                        .accessibilityLabel("Retour")
                }
                Text(session.current?.title ?? "").font(.custom("HiraginoSans-W6", size: 16)).lineLimit(1)
                    .foregroundStyle(Atelier.textPrimary)
                if case .loading? = session.current { ProgressView().controlSize(.small).tint(Atelier.Tint.japanese) }
                Spacer()
                if session.stack.count > 1 {
                    Text("\(session.stack.count)").font(Atelier.mono).foregroundStyle(Atelier.textTertiary)
                }
                if let entry = savedEntry {
                    Button { dictionaryModel.toggleSaved(entry) } label: {
                        Image(systemName: dictionaryModel.isSaved(entry) ? "star.fill" : "star")
                            .foregroundStyle(Atelier.Tint.japanese)
                    }
                    .accessibilityLabel(dictionaryModel.isSaved(entry) ? String(localized: "Retirer des mots enregistrés") : String(localized: "Enregistrer"))
                }
                Button(action: close) { Image(systemName: "xmark") }.accessibilityLabel("Fermer")
            }
            .font(Atelier.font(15, weight: .semibold))
            .foregroundStyle(Atelier.textSecondary)
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider().overlay(Atelier.hairline)
            if showsWordCard, dictionaryModel.hasLookupDictionaries, let term = session.currentTerms.first {
                wordCard(term)
            }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if let sense = session.wholeWord {
                FrenchWordLine(row: session.row(for: sense)) { act($0, $1, on: sense) }.id(sense)
            }
            #endif
            if !dictionaryModel.hasLookupDictionaries {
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
                LookupWebView(html: pageHTML, block: deeplBlock, rows: frenchRows, carded: carded, page: session.pageID,
                              mediaRoot: dictionaryModel.database?.mediaRoot) { message in
                    handle(message)
                }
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
        .onChange(of: catalog || importer || manage || editingFrench) { session.presenting = $0 }
        .sheet(isPresented: $manage) {
            NavigationStack {
                DictionaryManagerView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { manage = false } } }
            }.environmentObject(dictionaryModel)
        }
        .onDisappear { session.presenting = false; session.stopFrench() }
        #endif
        .animation(.easeOut(duration: 0.2), value: toast)
        // Traduction automatique (option) du premier mot anglais pas encore traduit.
        .task(id: englishTerm.map(DefinitionTranslations.key)) {
            guard autoTranslate, deepl.hasKey, let term = englishTerm,
                  translations.entry(for: term) == nil else { return }
            guard await session.dwelled() else { return }
            await translateFrench(term)
        }
        .alert("Traduction française", isPresented: $editingFrench) {
            TextField("Ta traduction", text: $frenchDraft)
            Button("Annuler", role: .cancel) {}
            Button("Garder") {
                let text = frenchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if let term = englishTerm, !text.isEmpty {
                    translations.set(DefinitionTranslations.key(term), .init(text: text, status: .edited))
                }
            }
        }
        .background(Atelier.surface)
        .clipShape(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous).strokeBorder(Atelier.Tint.japanese.opacity(0.35), lineWidth: Atelier.border(1)).allowsHitTesting(false))
        .atelierShapeShadow(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous), opacity: 0.55, radius: 24, y: 10)
    }

    /// Grande fiche (maquette E0) : mot, lecture, niveau JLPT s'il est donné par un dictionnaire, puis les deux gestes
    /// les plus fréquents en gros boutons. Mêmes chemins que les liens des définitions (`.card(0)`, `playAudio`).
    private func wordCard(_ term: TermResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(term.expression).font(.custom("HiraginoSans-W6", size: compact ? 24 : 28))
                    .foregroundStyle(Atelier.textPrimary).lineLimit(1).minimumScaleFactor(0.6)
                if !term.reading.isEmpty, term.reading != term.expression {
                    Text(term.reading).font(.custom("HiraginoSans-W3", size: 15)).foregroundStyle(NewLayoutInk.accent)
                }
                Spacer(minLength: 4)
                // Même préférence que les étiquettes des définitions (Réglages du dictionnaire → Étiquettes).
                if dictionaryModel.profile.display.showTags, let level = term.jlptLevel {
                    Text(verbatim: level).font(Atelier.font(12, weight: .bold))
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .foregroundStyle(Atelier.onAccentInk)
                        .background(Atelier.Tint.read, in: Capsule())
                        .accessibilityLabel(Text("Niveau JLPT \(level)"))
                }
            }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if let card = existingCard(term) { cardStatus(card) }
            #endif
            HStack(spacing: 8) {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                if let card = existingCard(term) {
                    NewLayoutPillButton(icon: "rectangle.stack", title: String(localized: "Voir la carte"), active: true,
                                        selectable: false) {
                        session.presenting = true
                        openedCard = card
                    }
                }
                let canAdd = onAddCard != nil && existingCard(term) == nil
                #else
                let canAdd = onAddCard != nil
                #endif
                if canAdd {
                    NewLayoutPillButton(icon: "plus", title: String(localized: "Ajouter aux cartes"), active: true,
                                        selectable: false) {
                        guard !addingCard else { return }
                        addingCard = true
                        handle(.card(index: 0))
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            addingCard = false
                        }
                    }
                    .disabled(addingCard)
                }
                NewLayoutIconButton(icon: "speaker.wave.2", label: String(localized: "Écouter"), filled: true, size: 48) {
                    handle(.audio(term: term.expression, reading: term.reading))
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NewLayoutInk.accent.opacity(0.09))
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // Relue au changement de mot, à l'ajout (l'audio peut le retarder) et au retour de la feuille.
        .task(id: "\(cardKey(term))|\(added.contains(cardKey(term)))|\(openedCard == nil)") { loadCard(term) }
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private func cardKey(_ term: TermResult) -> String { StudyCard.key(expression: term.expression, reading: term.reading) }

    private func existingCard(_ term: TermResult) -> StudyCard? { card?.key == cardKey(term) ? card : nil }

    private func loadCard(_ term: TermResult) {
        guard let library else { return }
        do { card = try library.review.store.card(key: cardKey(term)) } catch {
            card = nil
            Diagnostics.failure("carte_du_mot_lecture", zone: .cartes, error: error, documentId: nil, once: true)
        }
    }

    private func cardStatus(_ card: StudyCard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Dans tes cartes · \(card.nextReviewLabel)", systemImage: "checkmark")
                .font(Atelier.font(13, weight: .semibold)).foregroundStyle(.green)
            if !compact, let library, let source = CardTrip.source(of: card, in: library) {
                Text("Ajoutée depuis \(source.document.title), p. \(source.document.pageLabel(source.page))")
                    .font(.caption).foregroundStyle(Atelier.textSecondary).lineLimit(2)
            }
        }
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
        case .french(let action):
            guard let term = englishTerm else { return }
            let key = DefinitionTranslations.key(term)
            let entry = translations.entry(for: term)
            switch action {
            case "translate": Task { await translateFrench(term) }
            case "like":
                if let entry { translations.set(key, .init(text: entry.text, status: entry.status == .liked ? .machine : .liked, source: entry.source)) }
            case "dislike":
                if let entry { translations.set(key, .init(text: entry.text, status: .disliked, source: entry.source)) }
                frenchDraft = entry?.text ?? ""
                editingFrench = true
            default:
                frenchDraft = entry?.text ?? ""
                editingFrench = true
            }
        case .word(let row, let action, let text):
            #if os(iOS) && !targetEnvironment(macCatalyst)
            guard let place = session.places.first(where: { session.rowID($0) == row }) else { return }
            act(action, text, on: place.sense)
            #endif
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
