// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

#if os(iOS) && !targetEnvironment(macCatalyst)
import DiagnosticKit
import ReaderCore
import ReviewKit
import SwiftUI

/// Aller voir la page d'origine d'une carte, puis revenir (maquette E5, validée le 22/12/2026).
///
/// Invariant : tant que le trajet dure, la page montrée n'est jamais enregistrée comme position de lecture du livre
/// (`holds`). Rien n'est donc à réparer si l'app s'arrête ou si le livre se ferme en route. En mémoire seulement.
@MainActor
final class CardTrip: ObservableObject {
    static let shared = CardTrip()

    enum Origin: Equatable { case review, study, home, book(String) }
    struct Trip: Equatable { let documentId: String, page: Int, origin: Origin }

    @Published private(set) var trip: Trip?
    /// Séance quittée pour voir une page : l'écran de révision la reprend à sa prochaine ouverture.
    var session: ReviewSession?
    /// « Reprendre la révision » : l'accueil rouvre l'écran une fois le livre fermé.
    var reopensReview = false
    /// « Revenir à Étudier » : de même.
    var reopensStudy = false
    /// Une racine par trajet : `succes` au retour ou si on choisit de rester, `annule` si le livre est quitté autrement.
    private var journey: DiagnosticJourney?

    /// Livre et page d'origine, s'ils existent encore (ni corbeille, ni page retirée).
    static func source(of card: StudyCard, in model: AppModel) -> (document: LibraryDocument, page: Int)? {
        guard let id = card.sourceDocumentId, let page = card.sourcePage,
              let document = model.documents.first(where: { $0.id == id }), (0..<document.pageCount).contains(page) else { return nil }
        return (document, page)
    }

    func holds(_ documentId: String) -> Bool { trip?.documentId == documentId }

    /// Vraie position de lecture : celle d'avant le trajet.
    static func readingPage(of documentId: String, in model: AppModel) -> Int? {
        model.latestReadingPage[documentId] ?? model.documents.first { $0.id == documentId }?.lastPageIndex
    }

    /// Une seconde carte ouverte en route garde le premier départ.
    func start(documentId: String, page: Int, from origin: Origin) {
        journey?.cancel("carte_page")
        journey = DiagnosticJourney(.cartes, "carte_page", ref: DiagnosticCenter.shared.ref(documentId))
        trip = Trip(documentId: documentId, page: page, origin: trip?.origin ?? origin)
    }

    /// Depuis une fiche ouverte dans le lecteur, déjà en train de se fermer.
    static func visit(_ documentId: String, page: Int, in library: AppModel) {
        guard let current = library.openDocumentId else { return }
        shared.start(documentId: documentId, page: page, from: .book(current))
        guard current != documentId else { return }
        // La fiche agrandie est elle-même une feuille : elle finit de partir avant que son lecteur soit remplacé.
        let serial = library.openRequestSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if library.openRequestSerial == serial, library.openDocumentId == current { library.openDocumentId = documentId }
            else if library.openDocumentId != documentId { shared.opened(library.openDocumentId) }
        }
    }

    /// Livre affiché changé (onglet, fermeture) : le trajet ne vaut que pour le livre visité.
    func opened(_ documentId: String?) {
        guard trip?.documentId != documentId else { return }
        journey?.cancel("carte_page")
        journey = nil
        trip = nil
    }

    /// Un onglet fermé entre-temps n'est pas rouvert.
    func canReturn(in model: AppModel) -> Bool {
        switch trip?.origin {
        case .review?, .study?, .home?: return true
        case .book(let id)?: return model.tabs.ids.contains(id) && model.documents.contains { $0.id == id }
        case nil: return false
        }
    }

    func goBack(_ reader: ReaderController, model: AppModel) {
        guard let trip else { return }
        finish("carte_page_retour")
        switch trip.origin {
        case .review:
            reopensReview = true
            model.openDocumentId = nil
        case .study:
            reopensStudy = true
            model.openDocumentId = nil
        case .home:
            model.openDocumentId = nil
        case .book(let id) where id == trip.documentId:
            let page = Self.readingPage(of: id, in: model)
            self.trip = nil
            if let page { reader.go(toSource: page) }
        case .book(let id):
            model.openDocumentId = id
        }
    }

    private func finish(_ step: StaticString) {
        journey?.succeed(step)
        journey = nil
    }

    /// ✕ : rester ici ; la page affichée devient la position de lecture.
    func stay(_ reader: ReaderController) {
        finish("carte_page_gardee")
        trip = nil
        reader.scheduleSavePosition()
    }
}

/// Bouton de retour posé au-dessus du livre pendant le trajet.
struct CardTripPill: View {
    let reader: ReaderController
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var trips = CardTrip.shared

    var body: some View {
        if let trip = trips.trip, trip.documentId == reader.document.id {
            HStack(spacing: 4) {
                if trips.canReturn(in: model) {
                    Button { trips.goBack(reader, model: model) } label: {
                        Label(trip.origin == .review ? String(localized: "Reprendre la révision")
                              : trip.origin == .study ? String(localized: "Revenir à Étudier")
                              : trip.origin == .home ? String(localized: "Revenir à l'accueil") : String(localized: "Revenir à ma page"),
                              systemImage: "arrow.uturn.backward")
                            .font(Atelier.font(15, weight: .semibold)).frame(minHeight: 44)
                    }
                }
                Button { trips.stay(reader) } label: {
                    Image(systemName: "xmark").font(Atelier.font(13, weight: .bold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Rester sur cette page")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Atelier.textPrimary)
            .padding(.leading, 16).padding(.trailing, 4)
            .atelierPanel(radius: 24)
        }
    }
}

/// Séance de révision mise de côté le temps d'aller voir une page.
struct ReviewSession {
    let card: StudyCard
    let showAnswer: Bool
    let undoStack: [ReviewScreen.Undo]
    let reviewed: Int
    let again: Int
    let grammarOnly: Bool
    let isFromStudy: Bool
    /// Ce qu'il a écrit, à revoir à côté du modèle ; jamais enregistré.
    let pad: WritingPad
}

/// Texte d'une carte modifié sans être enregistré. `base` : la carte au moment du brouillon ; différente de la carte
/// actuelle, le brouillon n'est pas appliqué sans demander.
enum CardDrafts {
    struct Draft: Codable, Equatable { let base: [String: String], fields: [String: String] }
    static let key = "review.cardDrafts"
    /// Brouillons illisibles, gardés tels quels : la prochaine écriture de `key` repart d'une liste vide.
    static let unreadableKey = "review.cardDraftsUnreadable"

    static func all(_ defaults: UserDefaults = .standard) -> [String: Draft] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        do { return try JSONDecoder().decode([String: Draft].self, from: data) } catch {
            Diagnostics.failure("carte_brouillon_lecture", zone: .cartes, error: error, documentId: nil, once: true)
            let kept = defaults.array(forKey: unreadableKey) as? [Data] ?? []
            if !kept.contains(data) { defaults.set(kept + [data], forKey: unreadableKey) }
            return [:]
        }
    }

    static func set(_ draft: Draft?, for guid: String, _ defaults: UserDefaults = .standard) {
        var drafts = all(defaults)
        guard drafts[guid] != draft else { return }
        drafts[guid] = draft
        do { defaults.set(try JSONEncoder().encode(drafts), forKey: key) } catch {
            Diagnostics.failure("carte_brouillon_ecriture", zone: .cartes, error: error, documentId: nil)
        }
    }
}

extension StudyCard {
    /// « à revoir demain », « prochaine séance »…
    var nextReviewLabel: String {
        switch nextReview() {
        case .suspended: return String(localized: "suspendue")
        case .nextSession: return String(localized: "prochaine séance")
        case .now: return String(localized: "à revoir maintenant")
        case .today: return String(localized: "à revoir aujourd'hui")
        case .tomorrow: return String(localized: "à revoir demain")
        case .later(let date): return String(localized: "à revoir le \(date.formatted(date: .abbreviated, time: .omitted))")
        }
    }
}

/// La carte d'un mot, au-dessus du livre : la lire, la modifier, aller voir sa page.
struct CardSheet: View {
    @State var card: StudyCard
    let model: AppModel
    /// Aller à la page : l'appelant ferme d'abord cette feuille.
    let showPage: (String, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var notes: [PageComment] = []

    private var names: [String] { model.review.templates.first { $0.id == card.templateId }?.fieldNames ?? [] }
    private func field(_ name: String) -> String { CardTemplate.oneLine(card.fields[name] ?? "") }

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(verbatim: card.title(fieldNames: names)).font(.custom("HiraginoSans-W6", size: 28))
                            Text(verbatim: field("Lecture")).font(.custom("HiraginoSans-W3", size: 15)).foregroundStyle(NewLayoutInk.accent)
                        }
                        if !field("Sens").isEmpty { Text(verbatim: field("Sens")).foregroundStyle(.secondary) }
                        if !field("Phrase").isEmpty { Text(verbatim: field("Phrase")).font(Atelier.jp) }
                    }
                }
                Section {
                    LabeledContent("Prochaine révision", value: card.nextReviewLabel)
                    LabeledContent("Révisions", value: String(localized: "\(card.reps) · oublis \(card.lapses)"))
                    if let source = CardTrip.source(of: card, in: model) {
                        Button { showPage(source.document.id, source.page) } label: {
                            LabeledContent {
                                Text("Voir la p. \(source.document.pageLabel(source.page))")
                            } label: {
                                Text("Page d'origine")
                                Text(verbatim: source.document.title)
                            }
                        }
                        if !notes.isEmpty {
                            NavigationLink {
                                List(notes) { note in
                                    Text(note.body.isEmpty ? String(localized: "(note sans texte)") : note.body)
                                }
                                .navigationTitle("Notes de cette page")
                            } label: {
                                LabeledContent("Notes de cette page", value: "\(notes.count)")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Carte").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Revenir au livre") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink("Modifier") { CardEditor(card: card) { reload() } }
                }
            }
        }
        .environmentObject(model.review)
        .task { loadNotes() }
    }

    /// Après « Modifier » : la carte enregistrée, ou plus de carte du tout.
    private func reload() {
        guard let id = card.id else { return }
        do {
            guard let saved = try model.review.store.card(id: id) else { return dismiss() }
            card = saved
        } catch {
            Diagnostics.failure("carte_relecture", zone: .cartes, error: error, documentId: nil)
        }
    }

    private func loadNotes() {
        guard let source = CardTrip.source(of: card, in: model) else { return }
        do {
            notes = try model.database.comments(documentId: source.document.id).filter { $0.pageIndex == source.page }
        } catch {
            Diagnostics.failure("carte_notes_lecture", zone: .notes, error: error, documentId: source.document.id)
        }
    }
}
#endif
