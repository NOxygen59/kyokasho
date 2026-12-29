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
    /// Pages lues par OvisOCR2, comptées à l'ouverture (comme l'ancien écran de Diagnostic) ; nil pendant le compte
    /// ou si le compte a échoué (`countFailed`).
    @State private var readCount: Int?
    @State private var countFailed = false
    @State private var working = false
    @State private var file: SharedFile?
    @State private var message: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    if countFailed {
                        Text("Les lectures de ce livre n'ont pas pu être comptées. Partage le journal de diagnostic.")
                            .foregroundStyle(.secondary)
                    } else if let readCount {
                        Text(readCount == 0 ? String(localized: "Aucune page lue : rien à extraire")
                                            : String(localized: "\(readCount) / \(document.pageCount) pages lues : prêt à extraire"))
                            .foregroundStyle(.secondary)
                    }
                    if working {
                        ProgressView("Préparation…")
                    } else {
                        Button { start() } label: { Label("Extraire et partager", systemImage: "doc.plaintext") }
                            .disabled(readCount == nil || readCount == 0)
                    }
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                } footer: {
                    Text("Crée un seul fichier texte avec tout ce que l'IA a lu dans ce livre, puis ouvre la fenêtre de partage. Le fichier contient le texte de ton livre : ne le publie pas.")
                }
            }
            .navigationTitle("Lectures IA")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .task {
                let id = document.id, total = document.pageCount
                let counted = await Task.detached(priority: .userInitiated) {
                    Result { try DocumentAITextStore.ovisExportablePageCount(documentId: id, pageCount: total) }
                }.value
                switch counted {
                case .success(let count): readCount = count
                case .failure(let error):
                    countFailed = true
                    Diagnostics.failure("lectures_ovis_compte", zone: .export, error: error, documentId: id)
                }
            }
            .onDisappear { task?.cancel() }
        }
        // Comme l'ancien écran : la fenêtre « Exporter » s'ouvre d'elle-même dès que le fichier est prêt.
        .appSheet(item: $file, size: .framed) { ExportWindow(files: [$0.url]) }
    }

    private func start() {
        working = true
        message = nil
        let document = document, reader = ModelSpec.ovisocr2.id
        // Dossier temporaire propre à cette préparation ; ce bloc seul l'efface après un abandon ou une panne.
        let base = AIReadingExport.newFolder()
        let journey = DiagnosticJourney(.export, "lectures_ovis", ref: DiagnosticCenter.shared.ref(document.id))
        task = Task {
            // Hors du fil principal : un gros manuel, c'est des centaines de fichiers à lire. La fermeture de la feuille
            // annule ce travail détaché (revue Codex P-28 E1, point 1).
            let work = Task.detached(priority: .userInitiated) { () -> Result<(URL?, Int), Error> in
                Result {
                    let pages = try (0..<document.pageCount).compactMap { page -> AIReadingExport.Page? in
                        try Task.checkCancellation()
                        return try DocumentAITextStore.ovisReadForExport(documentId: document.id, page: page)
                            .map { AIReadingExport.Page(label: document.pageLabel(page), text: $0) }
                    }
                    guard !pages.isEmpty else { return (nil, 0) }
                    let text = AIReadingExport.text(title: document.title, reader: reader, totalPages: document.pageCount, pages: pages)
                    try Task.checkCancellation()
                    return (try AIReadingExport.write(text, title: document.title, reader: reader, at: base), pages.count)
                }
            }
            let outcome = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            working = false
            // Une vraie panne reste l'issue même si la feuille a été fermée entre-temps ; « annule » seulement sans panne
            // (revue Codex P-28 E1, passage 2).
            var failure: Error?
            var stopped = Task.isCancelled
            if case .failure(let error) = outcome {
                if error is CancellationError { stopped = true } else { failure = error }
            }
            let abandoned = failure == nil && stopped
            if failure != nil || abandoned {
                // Retrait tenté directement : seule l'absence normale est ignorée (`fileExists` répond aussi `false`
                // quand l'existence ne peut pas être déterminée ; revue Codex P-28 E1, passage 3).
                let removal = await Task.detached { Result { () throws -> Void in
                    do { try FileManager.default.removeItem(at: base) } catch where DiagnosticFileError.isMissing(error) {}
                } }.value
                if case .failure(let error) = removal {
                    Diagnostics.failure("lectures_ovis_nettoyage", zone: .export, error: error, documentId: document.id)
                }
            }
            if abandoned {
                _ = journey.cancel("lectures_ovis")
                return
            }
            switch outcome {
            case .success((let url?, let count)):
                _ = journey.succeed("lectures_ovis", counts: [DiagnosticCount("pages", count)])
                file = SharedFile(url: url)
            case .success((nil, _)):
                _ = journey.refuse("lectures_ovis_vide")
                message = String(localized: "L'IA n'a encore lu aucune page de ce livre : rien à extraire.")
            case .failure(let error):
                _ = journey.fail("lectures_ovis", error)
                message = String(localized: "Extraction impossible : \(error.localizedDescription)")
            }
        }
    }
}
