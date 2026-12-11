// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import SwiftUI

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
        didSet { stackRevision &+= 1 }
    }
    private var requestID = UUID()
    /// Change à chaque modification de la pile : sert de clé au HTML déjà construit.
    private var stackRevision = 0
    private struct HTMLKey: Equatable {
        var revision: Int
        var canAddCards: Bool
        var added: Set<String>
        var options: GlossaryRenderer.Options
        var dictionaries: [DictionaryInfo]
    }
    private var htmlCache: (key: HTMLKey, html: String)?
    /// Mot reconnu sur la page (pour surligner le texte touché).
    @Published private(set) var matchedLength = 0

    init(dictionary: DictionaryModel) {
        self.dictionary = dictionary
    }

    var current: Page? { stack.last }
    var canGoBack: Bool { stack.count > 1 }

    func start(_ text: String, preferredReading: String? = nil) {
        stack = []
        push(text, preferredReading: preferredReading)
    }

    func push(_ text: String, preferredReading: String? = nil) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        requestID = UUID()
        let request = requestID
        Diagnostics.log("Recherche dictionnaire démarrée", "lookup")
        stack.append(.loading(query))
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
            if depth == 1 { matchedLength = results.first?.matchLength ?? 0 }
            if let first = results.first {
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
        stack = []
        matchedLength = 0
    }

    /// HTML de la page affichée. Gardé tant que rien ne change : le popup se redessine souvent
    /// (toast, sélection…) et reconstruire tout le HTML à chaque fois coûtait pour rien.
    func html(canAddCards: Bool, added: Set<String> = []) -> String {
        let key = HTMLKey(revision: stackRevision, canAddCards: canAddCards, added: added,
                          options: dictionary.profile.display, dictionaries: dictionary.dictionaries)
        if let htmlCache, htmlCache.key == key { return htmlCache.html }
        let renderer = dictionary.renderer(canAddCards: canAddCards, added: added)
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
    /// Nouvelle présentation (maquette E0) : grande fiche du premier mot au-dessus des définitions, **seulement** dans
    /// le lecteur et son panneau ; les écrans Dictionnaire et Lexique de l'accueil restent inchangés.
    var showsWordCard = false
    /// Ajoute une carte ; renvoie un petit message à afficher (doublon, erreur…), ou `nil`.
    var onAddCard: ((TermResult) -> String?)? = nil
    /// Bulle de la fenêtre OCR : mot et définitions seulement (`GlossaryRenderer.compactCSS`).
    var compact = false
    var close: () -> Void
    @State private var toast: String?
    @ObservedObject private var translations = DefinitionTranslations.shared
    @ObservedObject private var deepl = DeepLService.shared
    @AppStorage(DefinitionTranslations.autoKey) private var autoTranslate = false
    @State private var translating = false
    @State private var translateError: String?
    @State private var editingFrench = false
    @State private var frenchDraft = ""
    @AppStorage(NewLayout.storageKey) private var newLayoutPreference = NewLayout.defaultEnabled
    private var newLayout: Bool { NewLayout.isAvailable && newLayoutPreference && showsWordCard }
    /// Ajout de carte en cours depuis la fiche : un second toucher n'est pas compté comme doublon (revue R2 Codex).
    @State private var addingCard = false

    /// Premier mot trouvé, s'il n'a que des définitions anglaises (traduction française possible).
    private var englishTerm: TermResult? {
        // Une définition du dictionnaire français → français est déjà en français : pas de traduction DeepL à proposer
        // (le repérage de l'anglais, par lettres ASCII, la prendrait pour de l'anglais ; PLAN-DICO-FR-001).
        guard let term = session.currentTerms.first,
              !FrenchLookup.isFrenchMonolingual(title: term.definitions.first?.dictionaryTitle ?? ""),
              DefinitionTranslations.isEnglish(DefinitionTranslations.source(term)) else { return nil }
        return term
    }

    private var pageHTML: String {
        let rendered = session.html(canAddCards: onAddCard != nil, added: added)
        let html = compact ? GlossaryRenderer.compact(rendered) : rendered
        guard let term = englishTerm else { return html }
        let block = DefinitionTranslationHTML.block(entry: translations.entry(for: term),
                                                    hasKey: deepl.hasKey, busy: translating, error: translateError)
        return DefinitionTranslationHTML.inject(block, into: html)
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
            if newLayout, dictionaryModel.hasLookupDictionaries, let term = session.currentTerms.first {
                wordCard(term)
            }
            if !dictionaryModel.hasLookupDictionaries {
                VStack(spacing: 8) {
                    Text("Aucun dictionnaire").font(.headline).foregroundStyle(Atelier.textPrimary)
                    Text("Importe un dictionnaire Yomitan (.zip) dans Réglages → Japonais et révision → Dictionnaires.")
                        .multilineTextAlignment(.center).foregroundStyle(Atelier.textSecondary)
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LookupWebView(html: pageHTML,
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
        .animation(.easeOut(duration: 0.2), value: toast)
        // Traduction automatique (option) du premier mot anglais pas encore traduit.
        .task(id: englishTerm.map(DefinitionTranslations.key)) {
            translateError = nil
            guard autoTranslate, deepl.hasKey, let term = englishTerm,
                  translations.entry(for: term) == nil else { return }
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
        .overlay(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous).strokeBorder(Atelier.Tint.japanese.opacity(0.35), lineWidth: Atelier.border(1)))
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
            HStack(spacing: 8) {
                if onAddCard != nil {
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
                    // Ne capture que le modèle et les chaînes : jamais le popup ni, par lui, le lecteur.
                    Task { [dictionaryModel, expression = term.expression, reading = term.reading] in
                        await dictionaryModel.playAudio(term: expression, reading: reading)
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NewLayoutInk.accent.opacity(0.09))
    }

    private func handle(_ message: LookupMessage) {
        switch message {
        case .lookup(let text): session.push(text)
        case .kanji(let c): session.pushKanji(c)
        // Ne capture que le modèle : une lecture audio lente ne garde ni le popup ni le lecteur (revue R2 Codex).
        case .audio(let term, let reading): Task { [dictionaryModel] in await dictionaryModel.playAudio(term: term, reading: reading) }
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
        case .card(let index):
            let terms = session.currentTerms
            guard terms.indices.contains(index), let message = onAddCard?(terms[index]) else { return }
            toast = message
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if toast == message { toast = nil }
            }
        }
    }

    private func translateFrench(_ term: TermResult) async {
        translating = true
        translateError = nil
        defer { translating = false }
        do { try await translations.translate(term) } catch { translateError = error.localizedDescription }
    }
}
