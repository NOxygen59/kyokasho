// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import OCRKit
import ReaderCore
import SwiftUI

/// « Pages en boucle » de la fiche d'analyse (PLAN-OVIS-BOUCLES-001, étape 1) : liste les pages dont la lecture Ovis
/// ou une traduction est partie en boucle. Lecture seule : rien n'est enregistré, la liste est recalculée à chaque
/// recherche. La relecture des pages (étape 2) n'est pas encore là.
struct OvisLoopsSection: View {
    let document: LibraryDocument
    @EnvironmentObject private var model: AppModel
    @State private var result: RepetitionDetector.Scan?
    /// Texte complet affiché (AV-BOUCLES-01, 11/12/2026) : relu à la demande, jamais gardé avec la liste.
    @State private var shown: ShownText?
    @State private var searching: Task<Void, Never>?

    var body: some View {
        Section {
            Button { search() } label: { Label("Chercher les boucles", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(searching != nil)
            if searching != nil {
                ProgressView()
            } else if let result {
                // Revue Codex B1 : une recherche qui n'a pas pu tout lire ne se dit jamais complète.
                if result.unreadable > 0 {
                    Text("Recherche incomplète : \(result.unreadable) texte(s) illisible(s).").foregroundStyle(.orange)
                } else if result.examined == 0 {
                    // Revue Codex B1 (passage 2) : rien à examiner n'est pas « aucune boucle ».
                    Text("Aucun texte à examiner : lance d'abord l'analyse du document.").foregroundStyle(.secondary)
                } else if result.loops.isEmpty {
                    Text("Aucune boucle détectée.").foregroundStyle(.secondary)
                }
                ForEach(result.loops, id: \.page) { loop in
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
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Pages en boucle")
        } footer: {
            Text("Repère les pages où OvisOCR2 ou la traduction a répété le même mot ou la même phrase. Les pages corrigées à la main ne sont pas examinées pour leur lecture.")
        }
        .onDisappear { searching?.cancel() }
        .sheet(item: $shown) { text in
            NavigationStack {
                ScrollView { Text(text.body).font(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .navigationTitle(text.title).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { shown = nil } } }
            }
        }
    }

    static func name(_ reader: String) -> String {
        switch reader {
        case "fr": String(localized: "Traduction française")
        case "en": String(localized: "Traduction anglaise")
        default: String(localized: "Lecture OvisOCR2")
        }
    }

    static func name(_ signal: RepetitionDetector.Signal) -> String {
        switch signal {
        case .motif: String(localized: "motif répété")
        case .ligne: String(localized: "ligne répétée")
        }
    }

    struct ShownText: Identifiable {
        let id = UUID()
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

    private func search() {
        let document = document
        // Règle diagnostic (02/12/2026, RACCORDEMENT-DIAGNOSTIC) : un parcours par recherche ; compteurs seulement.
        let journey = DiagnosticJourney(.analyse, "boucles_recherche", ref: DiagnosticCenter.shared.ref(document.id))
        searching = Task {
            // Lecture hors du fil principal ; fermer la fiche annule aussi cette tâche détachée.
            let scan = Task.detached(priority: .userInitiated) {
                RepetitionDetector.scan(
                    pageCount: document.pageCount, readers: [ModelSpec.ovisocr2.id, "fr", "en"], ocrReader: ModelSpec.ovisocr2.id,
                    // Fichier absent = page pas encore lue ou traduite : absence normale, silencieuse. Texte brut
                    // du lecteur, jamais la correction à la main (revue Codex B2).
                    read: { try DocumentAITextStore.rawRead(documentId: document.id, reader: $1, page: $0) },
                    corrected: { DocumentAITextStore.hasCorrection(documentId: document.id, page: $0) },
                    cancelled: { Task.isCancelled })
            }
            let found = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            if Task.isCancelled {
                _ = journey.cancel("boucles_recherche")
            } else {
                // Revue Codex B2 (passage 2) : une page corrigée pendant la recherche perd sa lecture Ovis à la publication.
                let found = found.dropping(reader: ModelSpec.ovisocr2.id) {
                    DocumentAITextStore.hasCorrection(documentId: document.id, page: $0)
                }
                result = found
                let counts = [DiagnosticCount("pages", document.pageCount), DiagnosticCount("textes", found.examined),
                              DiagnosticCount("suspectes", found.loops.count)]
                if found.unreadable > 0 {
                    _ = journey.fail("boucles_lecture", cause: .lecture, counts: counts + [DiagnosticCount("illisibles", found.unreadable)])
                } else {
                    _ = journey.succeed("boucles_recherche", counts: counts)
                }
            }
            searching = nil
        }
    }
}
