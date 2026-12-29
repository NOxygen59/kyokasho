// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import ReviewKit
import SwiftUI
import YomitanKit

/// Catégorie « Lexique » de l'accueil : le dictionnaire en cahier (`NotebookView`), et la liste des mots trouvés dès qu'on tape
/// un début de mot (PLAN-LEX-001, étapes E2 et E3). Toucher un mot ouvre sa fiche (la fenêtre du dictionnaire, avec ⭐ et
/// « + carte »).
///
/// Cette vue n'a pas de logique propre : l'état de la liste est `LexiconFeed` (testé sur Mac), la lecture est
/// `DictionaryModel.lexiconPage` (hors du fil principal, annulable). Elle n'écrit rien dans les bases.
///
/// Invariants d'affichage : un sens absent dans une langue s'affiche « — », jamais l'autre langue à sa place
/// (DEC-02) ; la lecture n'est pas affichée quand elle répète le mot (DEC-04) ; les sens sont coupés à deux lignes
/// (DEC-05) ; les dictionnaires désactivés n'apparaissent pas (DEC-06, même règle que la recherche).
struct LexiconView: View {
    @EnvironmentObject private var dictionaryModel: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var catalog = DictionaryCatalogService.shared
    /// Fiche du mot touché : la même pile de recherches que le dictionnaire (`LookupSession`), rien de réécrit.
    @StateObject private var session: LookupSession
    @State private var showEntry = false
    /// Début de mot tapé (DEC-07), en kana ou en kanji.
    @State private var query = ""
    @FocusState private var searching: Bool
    /// Ajoute une carte depuis la fiche ; renvoie un court message (doublon, erreur) ou `nil`.
    var onAddCard: ((TermResult) -> String?)?
    var shelf: BookShelf?
    @State private var feed = LexiconFeed()
    @State private var loadError: String?
    /// Lecture de la page suivante demandée par le défilement ; annulée si l'écran se ferme.
    @State private var moreTask: Task<Void, Never>?
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var notebook = NotebookModel()
    /// Cartes créées depuis une ligne pendant cet écran : ✓ tout de suite, la création finit en tâche de fond.
    @State private var addedNow: Set<String> = []
    @State private var toast: String?
    /// Mots étoilés depuis l'ouverture et absents du cahier : chacun le fait ranger de nouveau.
    @State private var lateStars = 0

    init(dictionary: DictionaryModel, shelf: BookShelf? = nil, onAddCard: ((TermResult) -> String?)? = nil) {
        _session = StateObject(wrappedValue: LookupSession(dictionary: dictionary))
        self.onAddCard = onAddCard
        self.shelf = shelf
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: Atelier.gap) {
                // Ici et pas dans une barre de navigation : les pages du cahier (`UIHostingController`) la font disparaître.
                NewLayoutRoundButton(icon: "books.vertical", label: String(localized: "Bibliothèque")) { dismiss() }
                scopeChips
                searchField
            }
            if updating {
                // État discret : la liste reste utilisable, elle se relit seule à la fin (voir `reloadKey`).
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Atelier.Tint.japanese)
                    Text("Dictionnaires en cours de mise à jour : la liste se rafraîchira à la fin.")
                        .font(.footnote).foregroundStyle(Atelier.textSecondary)
                }
            }
            // Le cahier reste en place sous la liste des mots trouvés : il rouvre où il était.
            ZStack {
                if dictionaryModel.hasTermDictionaries {
                    NotebookView(model: notebook, dictionary: dictionaryModel, review: review) { open($0.expression, $0.reading) }
                        .opacity(isSearching ? 0 : 1).allowsHitTesting(!isSearching)
                }
                if isSearching || !dictionaryModel.hasTermDictionaries { list }
            }
        }
        .padding(Atelier.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { GridBackground() }
        // ← → du clavier tournent les pages ; sans elles, iPadOS allait dans la recherche (vu par NOxygen59 le 26/12/2026).
        .background {
            if !isSearching, !showEntry {
                ReaderArrowKeysHost(owner: notebook) { [weak notebook] left in notebook?.turn(forward: !left) }.frame(width: 0, height: 0)
            }
        }
        // Le clavier ne redécoupe pas les pages : leurs numéros changeraient pendant qu'on en tape un (vu à l'iPad simulé). Faire
        // défiler la liste des mots trouvés le ferme.
        .ignoresSafeArea(.keyboard)
        // Rangé à l'ouverture, puis dès que la liste des dictionnaires consultés change (activation, installation ou mise à jour
        // finie, langue du lexique fourni). La tâche précédente est annulée par SwiftUI.
        .task(id: reloadKey + "\u{1}\(lateStars)") { await notebook.open(dictionaryModel, app: app) }
        // Un nom propre n'est dans le cahier que s'il est étoilé : étoilé ici, il y entre tout de suite.
        .onChange(of: dictionaryModel.notebook.saved.first) { entry in
            guard let entry, entry.kind == .word, let index = notebook.index, index.words([(entry.expression, entry.reading)]).isEmpty else { return }
            lateStars += 1
        }
        .task(id: reloadKey + "\u{1}" + LexiconFeed.cleanPrefix(query)) {
            guard isSearching else { return }
            // Frappe en cours : on attend un court instant avant de relire (la tâche est annulée à la lettre suivante).
            // La liste affichée reste en place pendant l'attente, puis repart du début pour la nouvelle recherche.
            if LexiconFeed.cleanPrefix(query) != feed.prefix {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
            }
            moreTask?.cancel()
            feed.reset(prefix: query)
            await loadNext()
        }
        .onDisappear { moreTask?.cancel() }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .atelierPanel(radius: 14)
                    .padding(.bottom, 24)
                    .transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.easeOut(duration: 0.2), value: toast)
        // Cartes déjà créées pour les mots de la fiche (✓ à la place de « + carte »), comme dans le dictionnaire.
        .task(id: session.currentTerms.map(\.id).joined(separator: ";")) {
            review.loadKeys(session.currentTerms.map(\.id))
        }
        .appSheet(isPresented: $showEntry, size: .framed, onDismiss: { session.clear() }) {
            LookupPopup(session: session, added: review.keys, onAddCard: onAddCard, shelf: shelf, close: { showEntry = false })
                .environmentObject(dictionaryModel).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme)
        }
    }

    /// Champ de recherche simple (DEC-07) : début de mot. En kana, il est comparé à la lecture ; sinon à la forme
    /// écrite (règle de `DictionaryDatabase.lexiconPage`).
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Atelier.Tint.japanese)
            TextField(String(localized: "Début d'un mot, en kana ou en kanji"), text: $query)
                .focused($searching)
                .font(.custom("HiraginoSans-W3", size: 19))
                .submitLabel(.search)
                .onSubmit { searching = false }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button { query = ""; searching = false } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(Atelier.textTertiary)
                    .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(14)
        .atelierPanel(radius: 16)
    }

    private var isSearching: Bool { !LexiconFeed.cleanPrefix(query).isEmpty }

    /// Mots du cahier : tous, ceux que les dictionnaires marquent fréquents, ou ceux de tes livres et de tes étoiles.
    private var scopeChips: some View {
        HStack(spacing: 7) {
            chip(String(localized: "Tous"), on: notebook.scope == .all) { choose(.all) }
            if notebook.index?.common.isEmpty == false {
                chip(String(localized: "Courants"), on: notebook.scope == .common) { choose(.common) }
            }
            chip(String(localized: "Mes livres"), on: notebook.scope == .mine) { choose(.mine) }
        }
        .fixedSize()
    }

    private func choose(_ scope: NotebookModel.Scope) {
        query = ""
        searching = false
        notebook.choose(scope, dictionary: dictionaryModel)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(14, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .foregroundStyle(on ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                .background(on ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func savedEntry(_ word: LexiconWord) -> DictionaryModel.SavedEntry {
        // Même identité que les lignes du dictionnaire : forme et lecture réelle (jamais la lecture masquée, DEC-04).
        .init(kind: .word, expression: word.expression, reading: word.sortReading)
    }

    private func cardKey(_ word: LexiconWord) -> String {
        StudyCard.key(expression: word.expression, reading: word.sortReading)
    }

    /// Étoile et « + carte » d'une ligne : les mêmes actions que dans la fiche, sans l'ouvrir.
    private func rowActions(_ word: LexiconWord) -> some View {
        let entry = savedEntry(word)
        let saved = dictionaryModel.isSaved(entry)
        let hasCard = addedNow.contains(cardKey(word)) || review.keys.contains(cardKey(word))
        return HStack(spacing: 0) {
            Button { dictionaryModel.toggleSaved(entry) } label: {
                Image(systemName: saved ? "star.fill" : "star")
                    .foregroundStyle(Atelier.Tint.japanese).frame(width: 40, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(saved ? String(localized: "Retirer de ma liste") : String(localized: "Enregistrer"))
            if onAddCard != nil {
                Button { addCard(word) } label: {
                    Image(systemName: hasCard ? "checkmark.circle" : "rectangle.stack.badge.plus")
                        .foregroundStyle(hasCard ? Atelier.textTertiary : Atelier.Tint.japanese).frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(hasCard)
                .accessibilityLabel(hasCard ? String(localized: "Déjà dans tes cartes") : String(localized: "Créer une carte"))
            }
        }
    }

    /// Carte créée par le chemin habituel du dictionnaire (`onAddCard`) : la fiche du mot est d'abord relue, pour que
    /// la carte porte les mêmes définitions que si elle venait de la fiche. Rien n'est créé si la fiche est introuvable.
    private func addCard(_ word: LexiconWord) {
        guard let onAddCard else { return }
        Task {
            let results = await dictionaryModel.lookup(word.expression)
            guard let term = results.first(where: { $0.expression == word.expression && $0.reading == word.sortReading }) else {
                show(String(localized: "Fiche introuvable pour ce mot : carte non créée."))
                return
            }
            #if os(iOS) && !targetEnvironment(macCatalyst)
            let message = onAddCard(EnglishSenses.term(term, withFrench: FrenchWords.shared.french(for: term)))
            #else
            let message = onAddCard(term)
            #endif
            if message == nil { addedNow.insert(cardKey(word)) } else { review.loadKeys([cardKey(word)]) }
            show(message ?? String(localized: "Carte ajoutée"))
        }
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toast == message { toast = nil }
        }
    }

    /// Fiche complète du mot : sa lecture passe en premier quand plusieurs mots s'écrivent pareil.
    private func open(_ expression: String, _ reading: String) {
        searching = false
        session.start(expression, preferredReading: reading)
        showEntry = true
    }

    /// Change quand la liste des dictionnaires consultés change : mêmes identifiants, même nombre de termes.
    private var reloadKey: String { NotebookModel.contents(of: dictionaryModel) }

    private var updating: Bool { dictionaryModel.importState != nil || catalog.working != nil }

    @ViewBuilder
    private var list: some View {
        if !dictionaryModel.hasTermDictionaries {
            message(String(localized: "Aucun dictionnaire installé"),
                    String(localized: "Importe un dictionnaire Yomitan dans Réglages → Japonais et révision → Dictionnaires."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(feed.words) { word in
                        HStack(spacing: 2) {
                            Button {
                                open(word.expression, word.sortReading)
                                // Le cahier s'ouvre à ce mot quand on quitte la recherche.
                                notebook.show(expression: word.expression, reading: word.sortReading)
                            } label: { LexiconRow(word: word, accents: dictionaryModel.downsteps(word.expression, word.sortReading)) }
                                .buttonStyle(.plain)
                            rowActions(word)
                        }
                        .onAppear { wordAppeared(word) }
                    }
                    footer
                }
                .padding(14)
            }
            .scrollDismissesKeyboard(.immediately)
            .atelierPanel()
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let loadError {
            VStack(alignment: .leading, spacing: 8) {
                Text("Lecture du dictionnaire impossible : \(loadError)")
                    .font(.subheadline).foregroundStyle(Atelier.textSecondary)
                Button("Réessayer") { startLoadingMore() }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
            }
            .padding(.vertical, 8)
        } else if feed.isLoading {
            HStack { Spacer(); ProgressView().tint(Atelier.Tint.japanese); Spacer() }.padding(.vertical, 12)
        } else if feed.reachedEnd {
            Text(feed.words.isEmpty
                 ? (feed.prefix.isEmpty ? String(localized: "Aucun mot dans les dictionnaires actifs.")
                    : String(localized: "Aucun mot à ce début") + " · " + String(localized: "Essaie la forme de base ou une lecture en kana."))
                 : String(localized: "Fin de la liste · \(feed.words.count) mots"))
                .font(.footnote).foregroundStyle(Atelier.textTertiary)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).foregroundStyle(Atelier.textPrimary)
            Text(detail).font(.subheadline).foregroundStyle(Atelier.textSecondary)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .atelierPanel()
    }

    // MARK: Défilement sans fin

    private func wordAppeared(_ word: LexiconWord) {
        guard feed.shouldLoadMore(appearing: word.id) else { return }
        startLoadingMore()
    }

    private func startLoadingMore() {
        moreTask?.cancel()
        moreTask = Task { await loadNext() }
    }

    /// Lit la page suivante si aucune lecture n'est en cours. Une réponse arrivée après un `reset` est jetée par
    /// `LexiconFeed.accept` (numéro de demande) : jamais de mots d'une ancienne liste dans la nouvelle.
    private func loadNext() async {
        guard let start = feed.beginLoading() else { return }
        let journey = DiagnosticJourney(.dictionnaire, "lexique_liste")
        do {
            let page = try await dictionaryModel.lexiconPage(after: start.after, prefix: start.prefix)
            if feed.accept(page, request: start.request) {
                loadError = nil
                // Cartes déjà créées pour ces mots : ✓ sur la ligne, sans attendre l'ouverture d'une fiche.
                review.loadKeys(page.words.map(cardKey))
                journey.succeed("lexique_liste", counts: [DiagnosticCount("resultats", page.words.count)])
            } else { journey.cancel("lexique_liste") }
        } catch is CancellationError {
            feed.fail(request: start.request)
            journey.cancel("lexique_liste")
        } catch {
            feed.fail(request: start.request)
            journey.fail("lexique_liste", error)
            if feed.request == start.request { loadError = error.localizedDescription }
        }
    }
}

/// Une ligne du Lexique : forme japonaise avec sa lecture au-dessus, puis le sens en français et en anglais.
struct LexiconRow: View {
    let word: LexiconWord
    var accents: [Int] = []

    var body: some View {
        // Large (paysage) : trois colonnes ; étroit (portrait, Split View) : la forme puis les sens dessous.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                form.frame(width: 220, alignment: .leading)
                sense(.french, tag: "FR").frame(maxWidth: .infinity, alignment: .leading)
                sense(.english, tag: "EN").frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minWidth: 620)
            VStack(alignment: .leading, spacing: 4) {
                form
                sense(.french, tag: "FR")
                sense(.english, tag: "EN")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Atelier.surfaceHigh.opacity(0.65), in: RoundedRectangle(cornerRadius: Atelier.smallRadius))
        .accessibilityElement(children: .combine)
    }

    private var form: some View {
        PitchedWord(reading: word.sortReading, downsteps: accents) { FuriganaWord(expression: word.expression, segments: word.furigana) }
    }

    /// DEC-02 : « — » quand la langue n'a pas de sens pour ce mot ; rien n'est recopié ni traduit.
    private func sense(_ language: LexiconLanguage, tag: String) -> some View {
        let text = word.summary(language)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: tag).font(Atelier.font(10, weight: .semibold)).foregroundStyle(Atelier.textTertiary)
            Text(verbatim: text ?? "—").font(.footnote).lineLimit(2)
                .foregroundStyle(text == nil ? Atelier.textTertiary : Atelier.textSecondary)
        }
    }
}

/// Forme japonaise, lecture répartie au-dessus des kanji (`JapaneseText.distributeFurigana`, comme les fiches).
struct FuriganaWord: View {
    let expression: String
    let segments: [JapaneseText.FuriganaSegment]
    var size: CGFloat = 19

    var body: some View {
        let hasReading = segments.contains { !$0.reading.isEmpty }
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                VStack(spacing: 0) {
                    // Ligne de lecture gardée vide sous les kana : toutes les formes restent sur la même ligne de base.
                    if hasReading {
                        Text(verbatim: segment.reading.isEmpty ? " " : segment.reading)
                            .font(.custom("HiraginoSans-W3", fixedSize: size * 0.53)).foregroundStyle(Atelier.textTertiary)
                            .lineLimit(1).fixedSize()
                    }
                    Text(verbatim: segment.text).font(.custom("HiraginoSans-W6", fixedSize: size))
                        .foregroundStyle(Atelier.textPrimary).lineLimit(1).fixedSize()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: expression))
    }
}
