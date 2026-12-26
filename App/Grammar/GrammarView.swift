// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import ReaderCore
import ReviewKit
import SwiftUI

/// La section Grammaire (maquette validée le 26/12/2026) : les points à gauche, la fiche à droite.
struct GrammarView: View {
    private enum Scope: String { case books, levels }

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var grammar = GrammarModel.shared
    @AppStorage("grammar.scope") private var scope = Scope.books
    /// Les filtres restent d'une ouverture à l'autre ; chaque onglet a son ordre.
    @AppStorage("grammar.levels") private var levels = ""
    @AppStorage("grammar.status") private var status = GrammarFilter.Status.all
    @AppStorage("grammar.order.books") private var booksOrder = GrammarFilter.Order.frequent
    @AppStorage("grammar.order.levels") private var levelsOrder = GrammarFilter.Order.level
    @State private var query = ""
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    /// Réviser la grammaire, ou aller voir une page : l'accueil s'en charge une fois cet écran fermé.
    let onReview: () -> Void
    let onOpenPage: (GrammarSighting) -> Void
    var onAddCard: ((TermResult) -> String?)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            HStack(alignment: .top, spacing: Atelier.gap) {
                list.frame(width: 330)
                if let point = grammar.selected.flatMap(GrammarBook.shared.point) {
                    ScrollView {
                        GrammarPointView(point: point, sightings: shownSightings(point), onOpenPage: onOpenPage, onAddCard: onAddCard,
                                         onOpenPoint: { grammar.selected = $0 }).padding(20)
                    }
                    .id(point.id).atelierPanel()
                } else {
                    Text("Touche un point pour ouvrir sa fiche.").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).atelierPanel()
                }
            }
        }
        .padding(Atelier.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { GridBackground() }
        .ignoresSafeArea(.keyboard)
        .task(id: MorphologyService.shared.state == .ready) { await grammar.readBooks(app) }
        .onAppear { review.loadKeys(GrammarBook.shared.points.map { GrammarCard.key($0.id) }) }
    }

    private func shownSightings(_ point: GrammarPoint) -> [GrammarSighting] {
        grammar.flagged.contains(point.id) ? [] : grammar.sightings[point.id] ?? []
    }

    private var header: some View {
        HStack(spacing: Atelier.gap) {
            NewLayoutRoundButton(icon: "books.vertical", label: String(localized: "Bibliothèque")) { dismiss() }
            HStack(spacing: 7) {
                chip(String(localized: "Dans mes livres"), .books)
                chip(String(localized: "Toutes les fiches"), .levels)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Atelier.textSecondary)
                TextField(String(localized: "Tournure ou sens"), text: $query).focused($typing).autocorrectionDisabled().textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Atelier.textTertiary).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Effacer")
                }
            }
            .font(Atelier.font(16)).padding(.leading, 14).padding(.trailing, query.isEmpty ? 14 : 0).frame(height: 48).frame(maxWidth: 340).atelierPanel(radius: 24)
            Spacer(minLength: 0)
        }
    }

    private func chip(_ title: String, _ value: Scope) -> some View {
        let on = scope == value && query.isEmpty
        return Button { scope = value; query = ""; typing = false } label: {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold))
                .padding(.horizontal, 18).frame(minHeight: 44)
                .foregroundStyle(on ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                .background(on ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: - Liste

    private var filter: GrammarFilter {
        GrammarFilter(levels: Set(levels.split(separator: " ").map(String.init)), status: status, order: scope == .books ? booksOrder : levelsOrder)
    }

    /// Une recherche regarde toutes les fiches ; les filtres s'appliquent partout.
    private var shown: [GrammarPoint] {
        let words = query.trimmingCharacters(in: .whitespaces)
        let points = GrammarBook.shared.points.filter { point in
            if !words.isEmpty { return [point.title, point.meaning, point.construction].contains { $0.localizedStandardContains(words) } }
            return scope == .levels || (grammar.pageCounts[point.id] != nil && !grammar.flagged.contains(point.id))
        }
        // Une fiche signalée ne montre pas ses pages : elles ne la font pas remonter non plus.
        let pages = grammar.pageCounts.filter { !grammar.flagged.contains($0.key) }
        return filter.apply(to: points, pages: pages, known: grammar.known) { review.keys.contains(GrammarCard.key($0)) }
    }

    private var list: some View {
        let shown = shown, filter = filter, searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(spacing: 0) {
            filters(count: shown.count)
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !searching, scope == .books { booksNote }
                    if shown.isEmpty, searching || filter.isActive {
                        hint(String(localized: "Aucune fiche ne correspond."))
                    } else if filter.order == .level {
                        if !searching, scope == .levels { hint(String(localized: "Niveaux indicatifs : il n'y a plus de liste officielle.")) }
                        ForEach(GrammarBook.levels, id: \.self) { level in
                            let all = shown.filter { $0.level == level }
                            if !all.isEmpty {
                                title("\(level) · \(all.filter { grammar.known.contains($0.id) || inReview($0) }.count) / \(all.count)")
                                rows(all)
                            }
                        }
                    } else if !searching, scope == .books, filter.status == .all {
                        // Ce qui est connu passe en bas.
                        rows(shown.filter { !grammar.known.contains($0.id) })
                        let known = shown.filter { grammar.known.contains($0.id) }
                        if !known.isEmpty { title(String(localized: "Je connais déjà")); rows(known) }
                    } else {
                        rows(shown)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                // Sans cela, une ligne présente dans les deux listes peut garder son ancien nombre de pages.
                .id([AnyHashable(scope), AnyHashable(filter)])
            }
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            today
        }
        .atelierPanel()
    }

    // MARK: - Filtres

    /// Niveaux (plusieurs à la fois, aucun = tous), état et ordre, puis le nombre de fiches montrées.
    private func filters(count: Int) -> some View {
        let filter = filter
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(GrammarBook.levels, id: \.self) { level in
                    let on = filter.levels.contains(level)
                    Button {
                        levels = GrammarBook.levels.filter { filter.levels.symmetricDifference([level]).contains($0) }.joined(separator: " ")
                    } label: {
                        Text(verbatim: level).font(Atelier.font(15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(on ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                            .background(on ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 6) {
                choice(String(localized: "État"), GrammarFilter.Status.allCases, $status, name: Self.name)
                choice(String(localized: "Tri"), GrammarFilter.Order.allCases, scope == .books ? $booksOrder : $levelsOrder, name: Self.name)
            }
            HStack {
                // Rien à compter tant que les livres ne sont pas lus.
                if count > 0 || filter.isActive { Text(verbatim: count == 1 ? String(localized: "1 fiche") : String(localized: "\(count) fiches")).font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary) }
                Spacer()
                if filter.isActive {
                    Button("Effacer les filtres") { levels = ""; status = .all }
                        .font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese)
                        .buttonStyle(.plain).frame(minHeight: 32).contentShape(Rectangle())
                }
            }
            .frame(minHeight: 32)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
    }

    private func choice<Value: Hashable>(_ title: String, _ values: [Value], _ selection: Binding<Value>, name: @escaping (Value) -> String) -> some View {
        Menu {
            Picker(title, selection: selection) { ForEach(values, id: \.self) { Text(verbatim: name($0)).tag($0) } }
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: title).font(Atelier.font(11)).foregroundStyle(Atelier.textSecondary)
                    Text(verbatim: name(selection.wrappedValue)).font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.textPrimary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(Atelier.font(11)).foregroundStyle(Atelier.textSecondary)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 48)
            .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
            .contentShape(Rectangle())
        }
    }

    private static func name(_ status: GrammarFilter.Status) -> String {
        switch status {
        case .all: return String(localized: "Toutes")
        case .toLearn: return String(localized: "À apprendre")
        case .inReview: return String(localized: "En révision")
        case .known: return String(localized: "Je connais")
        }
    }

    private static func name(_ order: GrammarFilter.Order) -> String {
        switch order {
        case .frequent: return String(localized: "Plus fréquentes")
        case .level: return String(localized: "Par niveau")
        case .kana: return "あいうえお"
        }
    }

    @ViewBuilder private var booksNote: some View {
        if grammar.analyzerMissing {
            hint(String(localized: "Pour chercher la grammaire dans tes livres, installe l'analyseur japonais (Réglages → IA et texte des pages → IA et outils hors ligne → MeCab + UniDic)."))
        } else if let progress = grammar.progress {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Lecture de tes livres… \(Int(progress * 100)) %").font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
            }
            .padding(.vertical, 8)
        } else if grammar.pagesRead == 0 {
            hint(String(localized: "Aucune page lue pour l'instant. Lance la lecture d'un livre, ses tournures apparaîtront ici."))
        } else {
            hint(String(localized: "\(grammar.pagesRead) pages lues par l'app. Une tournure absente d'ici peut exister sur une autre page."))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text).font(Atelier.font(13, weight: .semibold).monospacedDigit()).foregroundStyle(Atelier.textSecondary).padding(.top, 14).padding(.bottom, 4)
    }

    private func inReview(_ point: GrammarPoint) -> Bool { review.keys.contains(GrammarCard.key(point.id)) }

    private func rows(_ points: [GrammarPoint]) -> some View {
        ForEach(points) { point in
            let on = grammar.selected == point.id
            Button { typing = false; grammar.selected = point.id } label: {
                GrammarRow(point: point, pages: grammar.flagged.contains(point.id) ? nil : grammar.pageCounts[point.id],
                           inReview: inReview(point), known: grammar.known.contains(point.id), flagged: grammar.flagged.contains(point.id))
                    .padding(.horizontal, 8)
                    .background(on ? Atelier.Tint.japanese.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    // MARK: - Aujourd'hui

    private var today: some View {
        let counts = grammarCounts
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Aujourd'hui").font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary)
                Text("Nouveaux : \(counts.new) · À revoir : \(counts.learning + counts.review)").font(Atelier.font(14, weight: .semibold).monospacedDigit()).foregroundStyle(Atelier.textPrimary)
            }
            Spacer()
            Button("Réviser") { onReview() }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
                .disabled(counts.total == 0).opacity(counts.total == 0 ? 0.5 : 1)
        }
        .padding(14)
    }

    /// Relu à chaque affichage : une seule lecture légère, et `review` prévient quand les cartes changent.
    private var grammarCounts: ReviewStore.Counts {
        do { return try review.store.counts(grammarOnly: true, settings: review.settings) } catch {
            Diagnostics.failure("cartes_compteurs_lecture", zone: .cartes, error: error, documentId: nil, once: true)
            return ReviewStore.Counts()
        }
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
