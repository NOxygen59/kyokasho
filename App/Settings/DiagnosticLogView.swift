// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import SwiftUI

/// Instantané à la demande : la liste ne matérialise que les lignes de la page filtrée.
struct DiagnosticLogView: View {
    private typealias Journal = DiagnosticJournalAnalysis

    @Environment(\.dismiss) private var dismiss
    @State private var read = DiagnosticReadState<DiagnosticJournalAnalysis>()
    @State private var refreshID = UUID()
    @State private var window: Journal.Window = .day
    @State private var filter = Journal.Filter()
    @State private var pageIndex = 0

    var body: some View {
        NavigationStack {
            ThemedList {
                if let journal = read.value {
                    DiagnosticSessionSummary(session: .init(launchReport: DiagnosticSessionController.shared.launchReport,
                                                            retained: journal.latestSession))
                    errors(journal)
                    filters
                    lines(journal.page(filter: filter, index: pageIndex))
                } else {
                    ProgressView("Chargement du journal…")
                }
            }
            .navigationTitle("Journal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Actualiser", action: refresh) }
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
            .task(id: refreshID) { await load() }
            .onReceive(NotificationCenter.default.publisher(for: .diagnosticJournalErased)) { _ in refresh() }
        }
    }

    private func refresh() {
        read.invalidate()
        pageIndex = 0
        refreshID = UUID()
    }

    private func load() async {
        guard !Task.isCancelled else { return }
        let ticket = read.invalidate()
        guard let journal = await Diagnostics.store.readJournal() else { return }
        read.publish(journal, for: ticket, sourceIsCurrent: journal.revision == Diagnostics.store.journalRevision)
    }

    private func errors(_ journal: Journal) -> some View {
        let summary = journal.summary(window)
        return Section {
            Picker("Fenêtre du bilan", selection: $window) {
                Text("Dernière heure").tag(Journal.Window.hour)
                Text("Dernières 24 h").tag(Journal.Window.day)
            }
            if summary.incomplete {
                Label("Couverture incomplète", systemImage: "exclamationmark.triangle")
            }
            if summary.errors.isEmpty {
                Text("Aucune erreur retenue dans cette fenêtre.")
            } else {
                ForEach(summary.errors) { row in
                    LabeledContent { Text(row.count, format: .number) } label: { zoneLabel(row.id) }
                }
            }
            LabeledContent("Lignes sans date fiable (journaux courant et précédent)") { Text(summary.undated, format: .number) }
            LabeledContent("Lignes non classables dans la fenêtre") { Text(summary.unclassified, format: .number) }
            LabeledContent("Journal courant") { Text(statusLabel(journal.currentStatus)) }
            LabeledContent("Journal précédent") { Text(statusLabel(journal.previousStatus)) }
        } header: {
            Text("Erreurs retenues par zone")
        } footer: {
            Text("Le bilan porte sur les lignes encore lisibles, pas sur toutes les erreurs survenues. Les filtres ci-dessous ne changent pas le bilan.")
        }
    }

    private var filters: some View {
        Section {
            Picker("Niveau", selection: $filter.level) {
                Text("Tous").tag(nil as DiagnosticLevel?)
                ForEach(DiagnosticLevel.allCases, id: \.self) { level in
                    Text(levelLabel(level)).tag(Optional(level))
                }
            }
            Picker("Zone", selection: $filter.zone) {
                Text("Toutes").tag(nil as Journal.Zone?)
                ForEach(DiagnosticZone.allCases, id: \.self) { zone in
                    zoneLabel(.known(zone)).tag(Optional(Journal.Zone.known(zone)))
                }
                zoneLabel(.unrecognized).tag(Optional(Journal.Zone.unrecognized))
            }
        } header: {
            Text("Filtres des lignes")
        }
        .onChange(of: filter) { _ in pageIndex = 0 }
    }

    private func lines(_ page: Journal.Page) -> some View {
        Section {
            if page.rows.isEmpty {
                Text("Aucune ligne à afficher.")
            } else {
                ForEach(page.rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: row.text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if row.previewTruncated { Text("Aperçu de ligne coupé").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        } header: {
            if page.pageCount > 1 {
                ViewThatFits(in: .horizontal) {
                    HStack { pageControls(page) }
                    VStack(alignment: .leading) { pageControls(page) }
                }
                .buttonStyle(.borderless)
            } else {
                Text("Lignes du journal")
            }
        }
    }

    @ViewBuilder private func pageControls(_ page: Journal.Page) -> some View {
        Button("Plus récentes") { pageIndex = page.index - 1 }.disabled(page.index == 0)
        Text("Page \(page.index + 1) sur \(page.pageCount)")
        Button("Plus anciennes") { pageIndex = page.index + 1 }.disabled(page.index + 1 >= page.pageCount)
    }

    @ViewBuilder private func zoneLabel(_ zone: Journal.Zone) -> some View {
        switch zone {
        case .known(let code): Text(verbatim: code.rawValue) // codes machine, identiques à ceux des lignes
        case .unrecognized: Text("Sans zone reconnue")
        }
    }

    private func levelLabel(_ level: DiagnosticLevel) -> LocalizedStringKey {
        switch level {
        case .info: "Information"
        case .alerte: "Alerte"
        case .erreur: "Erreur"
        }
    }

    private func statusLabel(_ status: DiagnosticJournalCapture.Status) -> LocalizedStringKey {
        switch status {
        case .blocked: "Lecture bloquée"
        case .absent: "Fichier absent"
        case .unreadable: "Fichier illisible"
        case .empty: "Fichier vide"
        case .available: "Fichier lu"
        case .truncated: "Lecture tronquée"
        }
    }
}

/// Distingue la session du lancement, un constat ancien et un état inconnu ; aucun de ces textes ne donne de cause.
struct DiagnosticSessionSummary: View {
    let session: DiagnosticJournalAnalysis.Session

    var body: some View {
        switch session {
        case .none:
            Label("Aucun constat de session disponible.", systemImage: "info.circle")
        case .unknown:
            Label("État de la session précédente inconnu.", systemImage: "questionmark.circle")
        case .launch(let evidence):
            Label("Session précédente non clôturée", systemImage: "clock.badge.exclamationmark")
            facts(evidence)
        case .retained(let evidence):
            Label("Dernière session non clôturée conservée", systemImage: "clock.badge.exclamationmark")
            facts(evidence)
        }
    }

    private func facts(_ evidence: DiagnosticJournalAnalysis.SessionEvidence) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let date = evidence.detectedAt {
                Text("Constat du \(date.formatted(date: .abbreviated, time: .shortened))")
            }
            if let age = evidence.ageSeconds {
                Text("Âge du dernier état à la détection (s) : \(age)")
            } else {
                Text("Âge du dernier état à la détection : inconnu")
            }
            if let memory = evidence.memoryMB {
                Text("Mémoire du dernier état (Mo) : \(memory)")
            } else {
                Text("Mémoire du dernier état : inconnue")
            }
            Text("Travaux suivis : inconnus")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
