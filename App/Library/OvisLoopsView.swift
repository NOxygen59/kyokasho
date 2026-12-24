// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import OCRKit
import ReaderCore
import SwiftUI

/// « Pages en boucle » (PLAN-OVIS-BOUCLES-001, AV-BOUCLES-02) : pages dont la lecture Ovis ou une traduction est partie en
/// boucle, à relancer une par une ou toutes. La dernière recherche est gardée avec le livre (R-9) ; la croix écarte une page
/// signalée à tort (R-10). Chercher ne touche à aucun texte. La relance vit dans `DocumentAnalysisService`.
struct OvisLoopsView: View {
    let document: LibraryDocument
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var service = DocumentAnalysisService.shared
    /// Aucun texte lu : rien à garder, ce n'est pas « aucune boucle » (revue Codex B1, passage 2).
    @State private var nothingToRead = false
    /// Texte complet affiché (AV-BOUCLES-01, 11/12/2026) : relu à la demande, jamais gardé avec la liste.
    @State private var shown: ShownText?
    @State private var searching: Task<Void, Never>?

    private static let paneWidth: CGFloat = 360

    private var report: DocumentAnalysis? {
        _ = service.revision  // relu à chaque enregistrement
        return service.report(for: document.id)
    }

    private var running: DocumentAnalysisService.Progress? {
        service.progress?.documentId == document.id ? service.progress : nil
    }

    private var outcomes: [Int: DocumentAnalysisService.LoopOutcome] {
        service.loopOutcomes?.documentId == document.id ? service.loopOutcomes?.pages ?? [:] : [:]
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 720
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    bar
                    Divider().overlay(Atelier.hairline)
                    list
                }
                .padding(.trailing, wide && shown != nil ? Self.paneWidth : 0)
                if let shown {
                    NotePane(title: shown.title, close: { self.shown = nil }) {
                        ScrollView { Text(shown.body).font(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    }
                    .frame(maxWidth: wide ? Self.paneWidth : .infinity)
                    .overlay(alignment: .leading) { if wide { Divider().overlay(Atelier.hairline) } }
                }
            }
        }
        .background(Atelier.surface)
        .onAppear {
            guard running == nil else { return }
            if report?.loopCheck == nil { search() } else { Task { await service.refreshLoops(document.id) } }
        }
        .onChange(of: running == nil) { idle in
            if !idle {
                searching?.cancel(); searching = nil; shown = nil
            } else if report?.loopCheck == nil {
                // Fenêtre ouverte pendant la première analyse : la première recherche attendait sa fin (relecture finale Codex).
                // Avec un résultat gardé, le service réexamine lui-même les pages touchées.
                search()
            }
        }
        .onDisappear { searching?.cancel() }
    }

    /// Dans le contenu : une barre de navigation d'iOS perd ses boutons dans la fenêtre de l'app.
    @ViewBuilder private var bar: some View {
        if let running {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(running.phase).font(Atelier.font(14, weight: .semibold))
                    ProgressView(value: Double(running.done), total: Double(max(1, running.total)))
                    Text("Page \(running.done) sur \(running.total)").font(.caption).foregroundStyle(.secondary)
                }
                if running.cancelling {
                    Text("Arrêt après la page en cours…").font(.footnote)
                } else {
                    Button("Arrêter", role: .destructive) { service.cancel() }.buttonStyle(.bordered).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        } else {
            HStack {
                Button { search() } label: { Label("Chercher à nouveau", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(searching != nil)
                Spacer()
                if let loops = report?.loops, !loops.isEmpty {
                    Button("Tout relancer (\(loops.count))") { service.retryLoops(loops, in: document, model: model) }
                        .buttonStyle(.borderedProminent)
                        .disabled(service.progress != nil || searching != nil)
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 16).padding(.vertical, 6)
        }
    }

    private var list: some View {
        let loops = report?.loops ?? [], rejected = report?.rejectedLoops ?? []
        return ThemedList {
            Section {
                if let error = service.lastError, service.errorDocumentId == document.id { Text(error).foregroundStyle(.red) }
                history
                if !outcomes.isEmpty { summary }
                if searching != nil {
                    ProgressView()
                } else if let check = report?.loopCheck {
                    // Revue Codex B1 : une recherche qui n'a pas pu tout lire ne se dit jamais complète.
                    if check.unreadable > 0 {
                        Text("Recherche incomplète : \(check.unreadable) texte(s) illisible(s).").foregroundStyle(.orange)
                    } else if check.late == true {
                        Text("Vérification incomplète : des textes n'ont pas pu être relus. Le résultat affiché peut dater.").foregroundStyle(.orange)
                    } else if check.examined == 0 {
                        // Revue Codex B1 (passage 2) : rien à examiner n'est pas « aucune boucle ».
                        Text("Aucun texte à examiner : lance d'abord l'analyse du document.").foregroundStyle(.secondary)
                    } else if loops.isEmpty {
                        Text("Aucune boucle détectée.").foregroundStyle(.secondary)
                    }
                } else if nothingToRead {
                    Text("Aucun texte à examiner : lance d'abord l'analyse du document.").foregroundStyle(.secondary)
                }
                ForEach(loops, id: \.page) { row($0) }
            } footer: {
                Text("Repère les pages où l'IA ou la traduction a répété le même mot ou la même phrase. Les pages corrigées à la main ne sont pas examinées pour leur lecture. L'ancien texte est gardé si le nouveau ne vaut pas mieux. Pendant une relance, laisse l'app ouverte.")
            }
            if !rejected.isEmpty {
                Section {
                    DisclosureGroup("Signalées à tort (\(rejected.count))") {
                        ForEach(rejected, id: \.page) { loop in
                            HStack {
                                Text("p. \(document.pageLabel(loop.page))")
                                Text(loop.sources.first?.finding.excerpt ?? "").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 8)
                                Button("Remettre") { change { $0.restoreLoops(page: loop.page) } }
                                    .buttonStyle(.bordered)
                                    .disabled(running != nil || searching != nil)
                            }
                        }
                    }
                } footer: {
                    Text("Elles ne reviennent dans la liste que si leur texte change et boucle à nouveau.")
                }
            }
        }
    }

    /// « Dernière vérification », fiabilité du livre et historique des recherches et relances (R-8).
    @ViewBuilder private var history: some View {
        if let report, let check = report.loopCheck {
            VStack(alignment: .leading, spacing: 4) {
                Text("Dernière vérification : \(Self.when(check.date))").font(.subheadline)
                if report.isMeasured {
                    LabeledContent("Fiabilité du texte") { Text("\(report.reliabilityPercent, specifier: "%.1f") %") }.font(.footnote)
                }
            }
            if let events = report.loopEvents, events.count > 1 {
                DisclosureGroup("Historique") {
                    ForEach(Array(events.reversed().enumerated()), id: \.offset) { _, event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.when(event.date)).font(.caption).foregroundStyle(.secondary)
                            switch event.kind {
                            case .search: Text("Recherche : \(event.pages) page(s) en boucle").font(.footnote)
                            case .retry: Text("Relance : \(event.fixed) page(s) corrigée(s) sur \(event.pages)").font(.footnote)
                            }
                        }
                    }
                }
            }
        }
    }

    /// « lundi 14 décembre 2026 à 00:21 ».
    private static func when(_ date: Date) -> String { date.formatted(date: .complete, time: .shortened) }

    /// Bilan de la dernière relance ; les pages à retraduire ne bouclent plus, donc ne sont plus dans la liste.
    @ViewBuilder private var summary: some View {
        let fixed = outcomes.values.filter { $0 == .fixed }.count
        // Retraduites depuis par « Texte du livre » : leurs fichiers sont là, plus rien à demander.
        let translate = outcomes.filter { page, outcome in
            guard case .needsTranslation(let languages) = outcome else { return false }
            return !languages.isSubset(of: DocumentAITextStore.translations(documentId: document.id, page: page))
        }.keys.sorted().map { document.pageLabel($0) }
        Text("Dernière relance : \(fixed) page(s) corrigée(s) sur \(outcomes.count).")
        if !translate.isEmpty, running == nil {
            Text("À retraduire (« Texte du livre ») : p. \(translate.joined(separator: ", "))").foregroundStyle(.orange)
        }
    }

    private func row(_ loop: RepetitionDetector.PageLoop) -> some View {
        // AV-BOUCLES-01 : miniature de la page (cache existant) ; toucher une source montre son texte entier.
        HStack(alignment: .top, spacing: 12) {
            FilmstripCell(thumbnails: model.thumbnails, documentId: document.id, fileURL: model.storage.url(for: document.id),
                          page: loop.page, label: document.pageLabel(loop.page), visible: false)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(loop.sources, id: \.reader) { source in
                    Button { open(page: loop.page, reader: source.reader) } label: {
                        // Revue Codex A5 : le type de signal, l'extrait seul pouvant ne pas montrer la répétition.
                        Text("\(Self.name(source.reader)), \(Self.name(source.finding.signal)) : « \(source.finding.excerpt) »")
                            .font(.footnote).multilineTextAlignment(.leading).lineLimit(2)
                    }
                    // Revue Codex (passage 3) : dans une ligne de List, un bouton de style automatique prend
                    // toute la ligne ; sans bordure, chaque source ne répond qu'à son propre toucher.
                    .buttonStyle(.borderless)
                    // Pendant une relance, le texte ouvert en pleine largeur couvrirait « Arrêter ».
                    .disabled(running != nil)
                }
                switch outcomes[loop.page] {
                case .stillLooping: Text("Boucle encore : ancien texte gardé.").font(.caption).foregroundStyle(.orange)
                case .failed(let reason): Text(reason).font(.caption).foregroundStyle(.red)
                case .fixed, .needsTranslation, nil: EmptyView()
                }
            }
            Spacer(minLength: 0)
            // Lecture en boucle : la relire refait aussi ses traductions. Une traduction seule n'en partirait que mal.
            Button(loop.sources.contains { $0.reader == ModelSpec.ovisocr2.id } ? String(localized: "Relire") : String(localized: "Retraduire")) {
                service.retryLoops([loop], in: document, model: model)
            }
            .buttonStyle(.bordered)
            .disabled(service.progress != nil || searching != nil)
            Button { change { $0.rejectLoops(page: loop.page) } } label: {
                Image(systemName: "xmark").frame(width: 44, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(running != nil || searching != nil)
            .accessibilityLabel("Signalée à tort : retirer de la liste")
        }
    }

    static func name(_ reader: String) -> String {
        switch reader {
        case "fr": String(localized: "Traduction française")
        case "en": String(localized: "Traduction anglaise")
        default: String(localized: "Lecture IA")
        }
    }

    static func name(_ signal: RepetitionDetector.Signal) -> String {
        switch signal {
        case .motif: String(localized: "motif répété")
        case .ligne: String(localized: "ligne répétée")
        }
    }

    struct ShownText {
        let title: String
        let body: String
    }

    /// Relit le texte brut de la source (lecture seule). Disparu depuis la recherche : dit ; illisible : dit et journalisé.
    private func open(page: Int, reader: String) {
        let title = "p. \(document.pageLabel(page)) — \(Self.name(reader))"
        do {
            let text = try DocumentAITextStore.rawRead(documentId: document.id, reader: reader, page: page)
            shown = ShownText(title: title, body: text ?? String(localized: "Ce texte n'existe plus : relance la recherche."))
        } catch {
            Diagnostics.failure("boucles_texte_lecture", zone: .analyse, error: error, documentId: document.id)
            shown = ShownText(title: title, body: String(localized: "Ce texte n'a pas pu être lu."))
        }
    }

    /// Pages en cours d'ajout ou de suppression : leurs numéros changent, rien ne s'écrit dans le rapport entre-temps.
    private func change(_ edit: (inout DocumentAnalysis) -> Void) {
        guard !PageShift.isBusy(document.id) else { return }
        service.update(document.id, edit)
    }

    private func search() {
        searching?.cancel()
        let document = document
        // Règle diagnostic (02/12/2026, RACCORDEMENT-DIAGNOSTIC) : un parcours par recherche ; compteurs seulement.
        let journey = DiagnosticJourney(.analyse, "boucles_recherche", ref: DiagnosticCenter.shared.ref(document.id))
        let search = service.beginLoopSearch(document.id)
        searching = Task {
            let started = Date(), language = OCRTargetLanguage.forDocument(document.id)
            let found = await DocumentAnalysisService.scanLoops(Array(0..<document.pageCount), documentId: document.id, language: language)
            // Arrêtée pour une relance ou par une nouvelle recherche : `searching` n'est plus la sienne.
            if Task.isCancelled {
                _ = journey.cancel("boucles_recherche")
                return
            }
            nothingToRead = found.examined == 0 && found.unreadable == 0
            guard service.recordLoopSearch(found, started: started, language: language, search: search, documentId: document.id) else {
                // Livre effacé ou pages déplacées : recherche périmée. Sinon le rapport refuse l'écriture, déjà dit à l'écran.
                if service.loopSearches[document.id] == search, !PageShift.isBusy(document.id) {
                    _ = journey.fail("boucles_enregistrement", cause: .ecriture)
                } else {
                    _ = journey.cancel("boucles_recherche")
                }
                searching = nil
                return
            }
            let counts = [DiagnosticCount("pages", document.pageCount), DiagnosticCount("textes", found.examined),
                          DiagnosticCount("suspectes", found.loops.count)]
            if found.unreadable > 0 {
                _ = journey.fail("boucles_lecture", cause: .lecture, counts: counts + [DiagnosticCount("illisibles", found.unreadable)])
            } else {
                _ = journey.succeed("boucles_recherche", counts: counts)
            }
            searching = nil
        }
    }
}

/// La même fenêtre à l'accueil et dans le lecteur.
struct OvisLoopsWindow: View {
    let document: LibraryDocument
    let area: CGSize
    var onFront: () -> Void = {}
    let onClose: () -> Void

    @ObservedObject private var window = ChatWindow.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Intercepte aussi les touches pendant la présentation du plein écran commun aux deux écrans.
            if window.retryID != nil {
                Color.clear.ignoresSafeArea().contentShape(Rectangle())
            }
            AppWindow(key: "window.loops", title: String(localized: "Pages en boucle") + " · " + document.title, area: area,
                      initial: CGSize(width: 860, height: 780), onFront: onFront, onClose: {
                          if window.retryID == nil { onClose() }
                      }) { OvisLoopsView(document: document) }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }
}
