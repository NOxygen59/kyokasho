// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import GLMOCRKit
import GrammarKit
import OCRKit
import ReaderCore
import ReviewKit
import SwiftUI

/// « Grammaire de la page » : les points trouvés sur la page de travail, chacun avec sa phrase.
struct GrammarPageSheet: View {
    @ObservedObject var reader: ReaderController
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var grammar = GrammarModel.shared
    @Environment(\.dismiss) private var dismiss
    /// `nil` : analyse en cours.
    @State private var found: [(point: GrammarPoint, sightings: [GrammarSighting])]?
    @State private var note: String?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ThemedList {
                if let note { Text(verbatim: note).foregroundStyle(Atelier.textSecondary) }
                if let found {
                    ForEach(found.filter { !grammar.flagged.contains($0.point.id) }, id: \.point.id) { item in
                        NavigationLink(value: item.point.id) {
                            GrammarRow(point: item.point, pages: nil, inReview: review.keys.contains(GrammarCard.key(item.point.id)),
                                       known: grammar.known.contains(item.point.id), flagged: false)
                        }
                    }
                } else if note == nil { ProgressView() }
            }
            .navigationTitle("Grammaire de la page").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                if let point = GrammarBook.shared.point(id) {
                    ScrollView {
                        GrammarPointView(point: point, sightings: found?.first { $0.point.id == id }?.sightings ?? [], onAddCard: { term in
                            reader.model.review.add(term, sentence: nil, source: nil, image: nil, documentId: nil, page: nil, dictionary: reader.model.dictionary)
                        }, onOpenPoint: { path.append($0) }).padding(20)
                    }
                    .background(Atelier.canvas)
                }
            }
        }
        .task { await load() }
    }

    /// Texte déjà lu de la page, jamais une nouvelle lecture : elle peut prendre une minute.
    private func load() async {
        review.loadKeys(GrammarBook.shared.points.map { GrammarCard.key($0.id) })
        let journey = DiagnosticJourney(.dictionnaire, "grammaire_page")
        guard let mecab = MorphologyService.shared.mecab else {
            journey.refuse("grammaire_page")
            note = String(localized: "Pour chercher la grammaire dans tes livres, installe l'analyseur japonais (Réglages → IA et texte des pages → Comprendre le japonais → MeCab + UniDic).")
            return
        }
        let id = reader.document.id, page = reader.focusSource
        let ai = await Task.detached(priority: .userInitiated) { DocumentAITextStore.read(documentId: id, reader: ModelSpec.ovisocr2.id, page: page).map(AILayout.plainText) }.value
        var text = ai
        if text == nil { text = await reader.cachedOCR(source: page).map(OCRLayout.plainText) }
        guard !Task.isCancelled else { journey.cancel("grammaire_page"); return }
        guard let text else {
            journey.refuse("grammaire_page")
            note = String(localized: "Cette page n'a pas encore été lue. Ouvre le panneau Texte, puis reviens ici.")
            return
        }
        let matches = await Task.detached(priority: .userInitiated) { GrammarBook.shared.matches(in: ReservedSentences.hide(text, documentId: id, page: page), mecab.tokens) }.value
        guard !Task.isCancelled else { journey.cancel("grammaire_page"); return }
        var order: [String] = [], byPoint: [String: [GrammarSighting]] = [:]
        for match in matches {
            guard let sighting = GrammarModel.sighting(match, documentId: id, page: page) else { continue }
            if byPoint[match.point] == nil { order.append(match.point) }
            byPoint[match.point, default: []].append(sighting)
        }
        found = order.compactMap { id in GrammarBook.shared.point(id).map { ($0, byPoint[id] ?? []) } }
        if order.isEmpty { note = String(localized: "Aucune tournure du recueil n'a été reconnue sur cette page.") }
        journey.succeed("grammaire_page")
    }
}

/// Une ligne de la liste : tournure, sens, niveau, pages.
struct GrammarRow: View {
    let point: GrammarPoint
    let pages: Int?
    let inReview: Bool
    let known: Bool
    let flagged: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: point.title).font(.custom("HiraginoSans-W6", size: 17)).foregroundStyle(Atelier.textPrimary)
                Text(verbatim: point.meaning).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if flagged { Image(systemName: "flag.fill").font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary).accessibilityLabel("Signalée") }
            if inReview { Image(systemName: "rectangle.stack.fill").font(Atelier.font(12)).foregroundStyle(Atelier.Tint.japanese).accessibilityLabel("En révision") }
            if known { Image(systemName: "checkmark").font(Atelier.font(12, weight: .bold)).foregroundStyle(Atelier.Tint.japanese).accessibilityLabel("Connu") }
            Group {
                if let pages { Text("\(point.level) · \(pages) p.") } else { Text(verbatim: point.level) }
            }
            .font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
    }
}
