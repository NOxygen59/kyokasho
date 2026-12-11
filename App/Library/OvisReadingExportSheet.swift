// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import OCRKit
import ReaderCore
import SwiftUI

/// « Lectures OvisOCR2… » sur un livre (P-28, décision de NOxygen59 du 12/12/2026) : l'ancienne extraction de
/// Réglages › Diagnostic, rangée à côté d'« Exporter… » et sur le livre déjà choisi. Feuille à part : la feuille
/// d'export (`DocumentExport.swift`) est figée par revue R2 (`test_diagnostic_export_frozen.py`).
struct OvisReadingExportSheet: View {
    let document: LibraryDocument
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var result: URL?
    @State private var message: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if working {
                        ProgressView("Préparation…")
                    } else if let result {
                        Label("Fichier prêt : \(result.lastPathComponent)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        ShareLink(item: result) {
                            Label("Enregistrer ou envoyer le fichier", systemImage: "square.and.arrow.up").font(.headline)
                        }
                    } else {
                        Button { start() } label: { Label("Préparer le fichier", systemImage: "doc.plaintext") }
                    }
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Crée un seul fichier texte avec tout ce qu'OvisOCR2 a lu dans ce livre. Le fichier contient le texte de ton livre : ne le publie pas.")
                }
            }
            .navigationTitle("Lectures OvisOCR2")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .onDisappear { task?.cancel() }
        }
    }

    private func start() {
        working = true
        message = nil
        let document = document, reader = ModelSpec.ovisocr2.id
        let journey = DiagnosticJourney(.export, "lectures_ovis", ref: DiagnosticCenter.shared.ref(document.id))
        task = Task {
            // Hors du fil principal : un gros manuel, c'est des centaines de fichiers à lire.
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<(URL?, Int), Error> in
                Result {
                    let pages = try (0..<document.pageCount).compactMap { page -> AIReadingExport.Page? in
                        try Task.checkCancellation()
                        return DocumentAITextStore.read(documentId: document.id, reader: reader, page: page)
                            .map { AIReadingExport.Page(label: document.pageLabel(page), text: $0) }
                    }
                    guard !pages.isEmpty else { return (nil, 0) }
                    let text = AIReadingExport.text(title: document.title, reader: reader, totalPages: document.pageCount, pages: pages)
                    return (try AIReadingExport.write(text, title: document.title, reader: reader), pages.count)
                }
            }.value
            working = false
            switch outcome {
            case .success((let url?, let count)):
                _ = journey.succeed("lectures_ovis", counts: [DiagnosticCount("pages", count)])
                result = url
            case .success((nil, _)):
                _ = journey.refuse("lectures_ovis_vide")
                message = String(localized: "OvisOCR2 n'a encore lu aucune page de ce livre : rien à extraire.")
            case .failure(let error):
                _ = journey.fail("lectures_ovis", error)
                if !(error is CancellationError) {
                    message = String(localized: "Extraction impossible : \(error.localizedDescription)")
                }
            }
        }
    }
}
