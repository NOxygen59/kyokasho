// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI

/// Documents choisis, figés à l'ouverture de la feuille.
struct ExportBatch: Identifiable {
    let id = UUID()
    let documents: [LibraryDocument]
}

/// « Sélectionner » → « Exporter » : plusieurs documents, un fichier chacun, partagés ensemble (demande de NOxygen59 du 27/12/2026).
/// Un seul document garde sa feuille habituelle, avec le choix des pages. Feuille à part : `DocumentExport.swift` est figé par
/// revue R2, ses fonctions sont reprises telles quelles.
///
/// Invariants : un document qui échoue n'arrête pas les autres et il est nommé ; un parcours de diagnostic par document.
struct BatchExportSheet: View {
    let documents: [LibraryDocument]
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var format = DocumentExport.Format.annotated
    @State private var working: (rank: Int, title: String)?
    @State private var files: [URL] = []
    @State private var failed: [String] = []
    @State private var task: Task<Void, Never>?

    /// Les cartes d'un livre s'exportent depuis ses cartes.
    private func formats(_ group: DocumentExport.Format.Group) -> [DocumentExport.Format] { group.formats.filter { $0 != .cards } }

    var body: some View {
        NavigationStack {
            ThemedForm {
                ForEach(DocumentExport.Format.Group.allCases.filter { !formats($0).isEmpty }) { group in
                    Section(group.title) {
                        ForEach(formats(group)) { choice in
                            Button { format = choice; files = []; failed = [] } label: { row(choice) }
                        }
                    }
                    .disabled(working != nil)
                }
                Section {
                    if let working {
                        ProgressView(value: Double(working.rank), total: Double(documents.count)) {
                            Text("Document \(working.rank + 1) sur \(documents.count) : \(working.title)").lineLimit(2)
                        }
                    } else if !files.isEmpty {
                        Label("Fichiers prêts : \(files.count)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        ShareLink(items: files) {
                            Label("Enregistrer ou envoyer les fichiers", systemImage: "square.and.arrow.up").font(.headline)
                        }
                    } else {
                        Button { start() } label: { Label("Préparer les fichiers", systemImage: "doc.badge.gearshape") }
                    }
                    ForEach(Array(failed.enumerated()), id: \.offset) { _, title in
                        Text("Pas exporté : \(title)").font(.caption).foregroundStyle(.red)
                    }
                } header: {
                    Text(verbatim: files.isEmpty ? String(localized: "Étape 1 sur 2 : préparer") : String(localized: "Étape 2 sur 2 : enregistrer ou envoyer"))
                } footer: {
                    if working != nil {
                        Text("Garde cette fenêtre ouverte : la fermer annule la préparation.")
                    } else if files.isEmpty {
                        Text("Un fichier par document, toutes ses pages. Rien n'est enregistré à cette étape.")
                    }
                }
            }
            .navigationTitle("Exporter \(documents.count) documents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
            .onDisappear { task?.cancel() }
        }
    }

    private func row(_ choice: DocumentExport.Format) -> some View {
        // Un CBZ se dit autrement ; dans un lot mélangé, la description habituelle.
        let sample = documents.first { !$0.isComicArchive } ?? documents[0]
        return HStack(spacing: 12) {
            Image(systemName: choice.icon).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.title(for: sample)).foregroundStyle(.primary)
                Text(choice.detail(for: sample)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if format == choice { Image(systemName: "checkmark").foregroundStyle(Atelier.Tint.read) }
        }
    }

    private func start() {
        failed = []
        let format = format
        task = Task {
            var made: [URL] = [], missed: [String] = [], taken: Set<String> = []
            for (rank, document) in documents.enumerated() {
                working = (rank, document.title)
                let file = await prepare(document, as: format, taken: taken)
                guard !Task.isCancelled else { break }
                if let file {
                    made.append(file)
                    taken.insert(file.lastPathComponent)
                } else {
                    missed.append(document.title)
                }
            }
            working = nil
            guard !Task.isCancelled else { return discard(made) }
            files = made
            failed = missed
        }
    }

    /// Un document, écrit hors du fil principal comme dans `DocumentExportSheet` ; `nil` : échec, déjà au journal.
    /// `taken` : noms déjà pris dans ce lot, deux livres pouvant avoir le même titre.
    private func prepare(_ document: LibraryDocument, as format: DocumentExport.Format, taken: Set<String>) async -> URL? {
        let journey = DiagnosticJourney(.export, "export", ref: DiagnosticCenter.shared.ref(document.id))
        let pages = 0...max(0, document.pageCount - 1), source = model.storage.url(for: document.id), database = model.database
        let labels = Dictionary(uniqueKeysWithValues: pages.map { ($0, document.pageLabel($0)) })
        let rotations = ExportReads.pageTransforms(database, documentId: document.id).mapValues(\.rotation)
        var annotations = DocumentExport.Annotations()
        if [.annotated, .images, .markdown].contains(format) {
            let forward: ExportPreflight.Capture = { DiagnosticCenter.shared.emit($0.level, $0) }
            guard case .ready(let read) = ExportPreflight.annotations(journey: journey, forward: forward, read: { capture in
                try ExportReads.annotations(database, documentId: document.id, pages: pages, includingOCR: format == .markdown, report: capture)
            }) else { return nil }
            annotations = read
        }
        let drafts = NoteDraftStore.shared.drafts(documentId: document.id)
        let preferences = DocumentPackageService.preferences(documentId: document.id)
        let dictionaries = model.dictionary.dictionaries.map(\.title)
        let ai = pages.map { DocumentScan.file(document.id, $0) }, fr = pages.map { DocumentAnalysisService.rawURL(document.id, "fr", $0) }
        let en = pages.map { DocumentAnalysisService.rawURL(document.id, TranslationLanguage.english.rawValue, $0) }
        let work = Task.detached(priority: .userInitiated) { [annotations] () -> Result<URL, Error> in
            var folder: URL?
            let outcome = Result<URL, Error> {
                let made = try DocumentExport.folder(), name = DocumentExport.baseName(document.title)
                folder = made
                var url: URL
                switch format {
                case .original:
                    url = made.appendingPathComponent(name + ".pdf")
                    try FileManager.default.copyItem(at: source, to: url)
                case .annotated:
                    url = made.appendingPathComponent(name + String(localized: " (annoté).pdf"))
                    try DocumentExport.annotatedPDF(source: source, documentId: document.id, database: database, pages: pages, annotations,
                                                    title: document.title, labels: labels, rotations: rotations, to: url, progress: { _ in })
                case .images:
                    let images = made.appendingPathComponent(name, isDirectory: true)
                    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
                    try DocumentExport.images(source: source, documentId: document.id, database: database, pages: pages, annotations, labels: labels,
                                              rotations: rotations, folder: images, progress: { _ in })
                    url = made.appendingPathComponent(name + " (images).zip")
                    try DocumentExport.zip(images, to: url)
                    try FileManager.default.removeItem(at: images)
                case .markdown:
                    url = made.appendingPathComponent(name + ".md")
                    try DocumentExport.markdown(documentId: document.id, title: document.title, pages: pages, annotations, labels: labels,
                                                aiFile: { ai[$0] }, frenchFile: { fr[$0] }, englishFile: { en[$0] })
                        .write(to: url, atomically: true, encoding: .utf8)
                case .package:
                    url = try DocumentPackageService.export(document, database: database, pdf: source, drafts: drafts, preferences: preferences,
                                                            dictionaries: dictionaries, to: made)
                case .cards: throw CocoaError(.featureUnsupported) // jamais proposé ici
                }
                try Task.checkCancellation()
                if taken.contains(url.lastPathComponent) {
                    let other = made.appendingPathComponent("\(document.id.prefix(6)) \(url.lastPathComponent)")
                    try FileManager.default.moveItem(at: url, to: other)
                    url = other
                }
                return url
            }
            if case .failure = outcome, let folder { Self.remove(folder) }
            return outcome
        }
        let outcome = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        var failure: Error?
        if case .failure(let error) = outcome { failure = error }
        ExportJourneyConclusion.decide(replaced: false, closed: Task.isCancelled, error: failure,
                                       preparationFailed: failure is DocumentExport.ExportPreparationFailed).close(journey)
        return try? outcome.get() // l'échec est dans le parcours ci-dessus
    }

    /// Fenêtre fermée pendant la préparation : ses fichiers ne seront jamais proposés.
    private func discard(_ files: [URL]) {
        Task.detached { files.forEach { Self.remove($0.deletingLastPathComponent()) } }
    }

    nonisolated private static func remove(_ folder: URL) {
        do { try FileManager.default.removeItem(at: folder) } catch {
            Diagnostics.failure("export_nettoyage", zone: .export, error: error, documentId: nil, once: true)
        }
    }
}
