// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import OCRKit
import ReaderCore
import ReviewKit
import StudyKit
import SwiftUI

/// La fiche d'un point : la phrase du livre d'abord, puis le sens, la construction, l'explication, le piège et les exemples.
struct GrammarPointView: View {
    let point: GrammarPoint
    let sightings: [GrammarSighting]
    /// `nil` : on est déjà dans le livre.
    var onOpenPage: ((GrammarSighting) -> Void)?
    var onAddCard: ((TermResult) -> String?)?
    let onOpenPoint: (String) -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var grammar = GrammarModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var shown = 0
    @State private var showsOfficial = false
    @State private var showsAllExamples = false
    @State private var checking: GrammarSighting?
    @State private var looking: LookedUp?
    @State private var busy = false
    @State private var error: String?
    private struct LookedUp: Identifiable { let id = UUID(), text: String }

    private var flagged: Bool { grammar.flagged.contains(point.id) }
    private var inReview: Bool { review.keys.contains(GrammarCard.key(point.id)) }
    private var sighting: GrammarSighting? { sightings.indices.contains(shown) ? sightings[shown] : sightings.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: point.title).font(.custom("HiraMinProN-W6", size: 32)).foregroundStyle(Atelier.textPrimary)
                Spacer()
                tag(String(localized: "environ \(point.level)"))
            }
            Text(verbatim: point.meaning).font(Atelier.font(19)).foregroundStyle(Atelier.textPrimary).padding(.top, 2)
            if let sighting { book(sighting) } else if !point.isSearched {
                note(String(localized: "L'app ne sait pas repérer cette tournure de façon sûre : elle ne la cherche pas dans tes livres."))
            }
            section(String(localized: "Construction")) { tag(point.construction) }
            section(String(localized: "Explication")) { text(point.explanation) }
            if !point.trap.isEmpty { section(String(localized: "Piège")) { text(point.trap) } }
            section(String(localized: "Exemples")) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(point.shownExamples, id: \.ja) { example in
                        VStack(alignment: .leading, spacing: 0) {
                            japanese(example.ja, example.marked ?? GrammarModel.mark(point.id, in: example.ja))
                            Text(verbatim: example.fr).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
                        }
                    }
                }
            }
            if !point.close.isEmpty {
                section(String(localized: "Proche")) {
                    HStack(spacing: 8) {
                        ForEach(point.close.compactMap(GrammarBook.shared.point)) { other in
                            Button { onOpenPoint(other.id) } label: {
                                Text(verbatim: other.title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                                    .padding(.horizontal, 14).frame(minHeight: 44).background(Atelier.surfaceHigh, in: Capsule()).contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            official
            if point.isTranslated { credits }
            buttons.padding(.top, 22)
            if let error { note(error) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // iPadOS coupe l'app si le processeur graphique travaille en arrière-plan.
        .onChange(of: scenePhase) { if $0 == .background { grammar.stopTranslation() } }
        .onDisappear { grammar.stopTranslation() }
        .sheet(item: $checking) { sighting in
            GrammarSentenceSheet(point: point, sighting: sighting, translation: grammar.translations[sighting.sentence] ?? "")
                .environmentObject(app).environmentObject(dictionary).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme)
        }
        .sheet(item: $looking) { word in
            GrammarLookup(text: word.text, dictionary: dictionary, onAddCard: onAddCard, shelf: onOpenPage.map { open in
                BookShelf(app: app) { open(GrammarSighting(documentId: $0, page: $1, sentence: "", mark: 0..<0)) }
            })
                .environmentObject(dictionary).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme).atelierSheet()
        }
    }

    // MARK: - Dans ton livre

    private func book(_ sighting: GrammarSighting) -> some View {
        section(String(localized: "Dans ton livre")) {
            VStack(alignment: .leading, spacing: 4) {
                japanese(sighting.sentence, sighting.mark, size: 24)
                if let translation = grammar.translations[sighting.sentence] {
                    Text("\(translation) (traduction de l'IA)").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
                } else if let note = grammar.translationNote, note.sentence == sighting.sentence { self.note(note.text) }
                HStack(spacing: 4) {
                    if let document = app.documents.first(where: { $0.id == sighting.documentId }) {
                        Text("\(document.title) · p. \(document.pageLabel(sighting.page))").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if sightings.count > 1 {
                        arrow("chevron.left", String(localized: "Phrase précédente"), -1)
                        Text(verbatim: "\(min(shown, sightings.count - 1) + 1) / \(sightings.count)").font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                        arrow("chevron.right", String(localized: "Phrase suivante"), 1)
                    }
                }
                HStack(spacing: 18) {
                    if let onOpenPage { link(String(localized: "Ouvrir la page")) { onOpenPage(sighting) } }
                    if grammar.translating == sighting.sentence {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); link(String(localized: "Arrêter")) { grammar.stopTranslation() } }
                    } else if grammar.translations[sighting.sentence] == nil {
                        link(String(localized: "Traduire")) { grammar.translate(sighting.sentence) }
                    }
                    if !flagged { link(String(localized: "Mettre dans ma carte")) { checking = sighting } }
                }
            }
        }
    }

    private func arrow(_ icon: String, _ label: String, _ step: Int) -> some View {
        Button { shown = (min(shown, sightings.count - 1) + step + sightings.count) % sightings.count } label: {
            Image(systemName: icon).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.textPrimary).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Explication officielle

    /// Maquette acceptée par NOxygen59 le 26/12/2026 : fermée par défaut, en japonais, avec les furigana et la fiche de chaque mot.
    @ViewBuilder
    private var official: some View {
        let senses = GrammarModel.official[point.id]
        if !senses.isEmpty {
            Button { showsOfficial.toggle() } label: {
                HStack(spacing: 6) {
                    Text("Explication officielle").foregroundStyle(Atelier.textPrimary)
                    Text("· en japonais").foregroundStyle(Atelier.textSecondary)
                    Spacer(minLength: 8)
                    Image(systemName: showsOfficial ? "chevron.up" : "chevron.down").foregroundStyle(Atelier.textSecondary)
                }
                .font(Atelier.font(15, weight: .semibold)).padding(.horizontal, 14).frame(minHeight: 48)
                .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(showsOfficial ? String(localized: "Ouvert") : String(localized: "Fermé")).padding(.top, 22)
            if showsOfficial {
                ForEach(senses, id: \.self) { officialSense($0, numbered: senses.count > 1) }
                if senses.contains(where: { $0.examples.count > 1 }) {
                    link(showsAllExamples ? String(localized: "Voir moins d'exemples") : String(localized: "Voir les autres exemples")) { showsAllExamples.toggle() }
                }
                note(String(localized: "V : verbe · i-A : adjectif en い · na-A : adjectif en な · N : nom"))
                if !point.isTranslated { credits }
            }
        }
    }

    /// Mention demandée par la licence CC BY 4.0 : auteurs, source, licence et ce qui a été changé.
    private var credits: some View {
        VStack(alignment: .leading, spacing: 0) {
            note(point.isTranslated ? String(localized: "Fiche traduite et adaptée en français par une IA, d'après la base 日本語文型データベース de Pardeshi et Sunakawa (NINJAL).")
                                    : String(localized: "Extraits de la base 日本語文型データベース de Pardeshi et Sunakawa (NINJAL)."))
            HStack(spacing: 18) {
                Link("Voir la source", destination: URL(string: "https://doi.org/10.15084/0002000610")!)
                Link("Licence CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/deed.fr")!)
            }
            .font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44)
        }
    }

    @ViewBuilder
    private func officialSense(_ sense: OfficialGrammar.Sense, numbered: Bool) -> some View {
        // La fiche reprend les phrases de l'explication : celle gardée pour l'examen se cache aux deux endroits.
        let examples = sense.examples.filter { $0.text != point.reservedExample?.ja }
        if numbered { Text(verbatim: sense.title).font(.custom("HiraMinProN-W6", size: 22)).foregroundStyle(Atelier.textPrimary).padding(.top, 18) }
        section(String(localized: "Sens")) { translatable(sense.usage) }
        if !sense.notes.isEmpty { section(String(localized: "À savoir")) { translatable(sense.notes) } }
        if !sense.style.isEmpty { section(String(localized: "Ton")) { japanese(sense.style, nil) } }
        section(String(localized: "Constructions")) {
            VStack(alignment: .leading, spacing: 6) { ForEach(sense.forms, id: \.self) { tag($0.form) } }
        }
        if !examples.isEmpty {
            section(String(localized: "Exemples")) {
                ForEach(showsAllExamples ? examples : Array(examples.prefix(1)), id: \.self) { japanese($0.text, $0.mark) }
            }
        }
    }

    private func translatable(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(text.components(separatedBy: "\n"), id: \.self) { japanese($0, nil, size: 18) }
            translation(of: text)
        }
    }

    /// Traduction à la demande par l'IA de l'iPad : le résultat, l'attente, ou le bouton et la raison d'un refus.
    @ViewBuilder
    private func translation(of text: String) -> some View {
        if let translation = grammar.translations[text] {
            Text("\(translation) (traduction de l'IA)").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).textSelection(.enabled)
        } else if grammar.translating == text {
            HStack(spacing: 8) { ProgressView().controlSize(.small); link(String(localized: "Arrêter")) { grammar.stopTranslation() } }
        } else {
            if let note = grammar.translationNote, note.sentence == text { self.note(note.text) }
            link(String(localized: "Traduire")) { grammar.translate(text) }
        }
    }

    // MARK: - Boutons

    private var buttons: some View {
        HStack(spacing: 10) {
            if inReview {
                Label("Déjà en révision", systemImage: "checkmark").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).padding(.trailing, 6)
            } else if !flagged {
                Button("À réviser") { add() }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
                let known = grammar.known.contains(point.id)
                NewLayoutPillButton(icon: known ? "checkmark" : nil, title: String(localized: "Je connais déjà"), active: known) { grammar.toggleKnown(point.id) }
            }
            NewLayoutPillButton(icon: flagged ? "flag.fill" : "flag", title: flagged ? String(localized: "Signalée comme fausse") : String(localized: "Signaler une erreur"),
                                active: flagged) { grammar.toggleFlagged(point.id) }
        }
    }

    private func add() {
        busy = true
        error = nil
        Task {
            do { try await grammar.addCard(point, dictionary, review) } catch { self.error = String(localized: "Ajout impossible : \(error.localizedDescription)") }
            busy = false
        }
    }

    // MARK: - Morceaux

    private func japanese(_ text: String, _ mark: Range<Int>?, size: Int = 20) -> some View {
        FuriganaTextView(page: OCRPage(engine: "", lines: [OCRLine(text: text, box: NormBox(x: 0, y: 0, w: 1, h: 1), charBoxes: [], measuredCharBoxes: false,
                                                                   vertical: false, confidence: 1)], durationMs: 0),
                         formatted: false, fontSize: size, marked: mark) { event in
            if case .open(let word, _, false) = event { looking = LookedUp(text: word) }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
            content()
        }
        .padding(.top, 18).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ value: String) -> some View {
        Text(verbatim: value).font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ value: String) -> some View {
        Text(verbatim: value).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
    }

    /// « Ｖ~~ます~~＋たい » : ます est barré, il tombe devant たい.
    private func tag(_ value: String) -> some View {
        value.components(separatedBy: "~~").enumerated().reduce(Text(verbatim: "")) { $0 + Text(verbatim: $1.element).strikethrough($1.offset % 2 == 1) }
            .font(Atelier.font(15)).foregroundStyle(Atelier.textPrimary).padding(.horizontal, 12).padding(.vertical, 6)
            .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
    }
}

/// La fiche d'un mot touché dans une phrase.
private struct GrammarLookup: View {
    @StateObject private var session: LookupSession
    @EnvironmentObject private var review: ReviewModel
    @Environment(\.dismiss) private var dismiss
    let text: String
    var onAddCard: ((TermResult) -> String?)?
    let shelf: BookShelf?

    init(text: String, dictionary: DictionaryModel, onAddCard: ((TermResult) -> String?)?, shelf: BookShelf?) {
        self.shelf = shelf
        _session = StateObject(wrappedValue: LookupSession(dictionary: dictionary))
        self.text = text
        self.onAddCard = onAddCard
    }

    var body: some View {
        LookupPopup(session: session, added: review.keys, onAddCard: onAddCard, shelf: shelf, close: { dismiss() })
            .padding(Atelier.gap)
            .onAppear { session.start(text) }
            .task(id: session.currentTerms.map(\.id).joined(separator: ";")) { review.loadKeys(session.currentTerms.map(\.id)) }
    }
}

/// Une phrase lue par l'OCR peut être fausse : elle n'entre dans une carte qu'après un coup d'œil à sa page.
private struct GrammarSentenceSheet: View {
    let point: GrammarPoint
    let sighting: GrammarSighting
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @Environment(\.dismiss) private var dismiss
    @State private var sentence: String
    @State private var translation: String
    @State private var image: UIImage?
    @State private var imageFailed = false
    @State private var saving = false
    @State private var error: String?

    init(point: GrammarPoint, sighting: GrammarSighting, translation: String) {
        self.point = point
        self.sighting = sighting
        _sentence = State(initialValue: sighting.sentence)
        _translation = State(initialValue: translation)
    }

    private var document: LibraryDocument? { app.documents.first { $0.id == sighting.documentId } }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    TextField("Phrase", text: $sentence, axis: .vertical).font(Atelier.jp)
                    TextField("Traduction (facultative)", text: $translation, axis: .vertical)
                } footer: {
                    Text("Compare avec la page et corrige si besoin : cette phrase reviendra dans tes révisions.")
                }
                if let error { Text(verbatim: error).foregroundStyle(.red) }
                Section {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else if imageFailed {
                        Text("La page ne s'affiche pas : la phrase ne peut pas être comparée.").foregroundStyle(.red)
                        Button("Réessayer") { loadPage() }
                    } else { ProgressView() }
                }
            }
            .navigationTitle("Vérifier la phrase").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Mettre dans ma carte") { save() }.disabled(saving || image == nil || sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .interactiveDismissDisabled(saving)
        }
        .onAppear(perform: loadPage)
    }

    private func loadPage() {
        imageFailed = document == nil
        guard document != nil else { return }
        app.thumbnails.thumbnail(documentId: sighting.documentId, fileURL: app.storage.url(for: sighting.documentId), page: sighting.page, width: 1400) {
            image = $0
            imageFailed = $0 == nil
        }
    }

    private func save() {
        saving = true
        error = nil
        let source = document.map { "\($0.title) · p. \($0.pageLabel(sighting.page))" } ?? ""
        Task {
            do {
                try await GrammarModel.shared.addSentence(sentence.trimmingCharacters(in: .whitespacesAndNewlines), translation: translation.trimmingCharacters(in: .whitespacesAndNewlines),
                                                          of: point, from: sighting, source: source, dictionary, review)
                dismiss()
            } catch {
                self.error = String(localized: "Ajout impossible : \(error.localizedDescription)")
                saving = false
            }
        }
    }
}
