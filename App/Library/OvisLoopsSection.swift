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
    @State private var loops: [RepetitionDetector.PageLoop]?
    @State private var searching: Task<Void, Never>?

    var body: some View {
        Section {
            Button { search() } label: { Label("Chercher les boucles", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(searching != nil)
            if searching != nil {
                ProgressView()
            } else if let loops {
                if loops.isEmpty {
                    Text("Aucune page en boucle.").foregroundStyle(.secondary)
                }
                ForEach(loops, id: \.page) { loop in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("p. \(document.pageLabel(loop.page))").font(.headline)
                        ForEach(loop.sources, id: \.reader) { source in
                            Text("\(Self.name(source.reader)) : « \(source.finding.excerpt) »")
                                .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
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
    }

    static func name(_ reader: String) -> String {
        switch reader {
        case "fr": String(localized: "Traduction française")
        case "en": String(localized: "Traduction anglaise")
        default: String(localized: "Lecture OvisOCR2")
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
                    // Fichier absent = page pas encore lue ou traduite : absence normale, silencieuse.
                    read: { DocumentAITextStore.read(documentId: document.id, reader: $1, page: $0) },
                    corrected: { DocumentAITextStore.hasCorrection(documentId: document.id, page: $0) },
                    cancelled: { Task.isCancelled })
            }
            let found = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            if Task.isCancelled {
                _ = journey.cancel("boucles_recherche")
            } else {
                loops = found
                _ = journey.succeed("boucles_recherche", counts: [DiagnosticCount("pages", document.pageCount),
                                                                    DiagnosticCount("suspectes", found.count)])
            }
            searching = nil
        }
    }
}
