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
    /// Choisis mais jamais exportés d'ici (mangas CBZ) : dits dans la feuille.
    let skipped: Int
}

/// « Sélectionner » → « Exporter » : plusieurs documents, un fichier chacun, partagés ensemble (demande de NOxygen59 du 27/12/2026).
/// Un seul document garde sa feuille habituelle, avec le choix des pages. Feuille à part : `DocumentExport.swift` est figé par
/// revue R2, ses fonctions sont reprises telles quelles.
///
/// Invariants : un document qui échoue n'arrête pas les autres et il est nommé ; un parcours de diagnostic par document.
struct BatchExportSheet: View {
    let documents: [LibraryDocument]
    let skipped: Int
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
                            Button { discard(files); format = choice; files = []; failed = [] } label: { row(choice) }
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
                            + (skipped > 0 ? Text(verbatim: " ") + Text("Mangas CBZ laissés de côté : \(skipped).") : Text(verbatim: ""))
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
        HStack(spacing: 12) {
            Image(systemName: choice.icon).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.title(for: documents[0])).foregroundStyle(.primary)
                Text(choice.detail(for: documents[0])).font(.caption).foregroundStyle(.secondary)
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
                switch await prepare(document, as: format, taken: taken) {
                // Compté avant de regarder l'annulation : un fichier fini juste à la fermeture est effacé lui aussi.
                case .success(let file)?:
                    made.append(file)
                    taken.insert(file.lastPathComponent.lowercased())
                case .failure(let error)?: missed.append("\(document.title) (\(error.localizedDescription))")
                case nil: missed.append(document.title)
                }
                guard !Task.isCancelled else { break }
            }
            working = nil
            guard !Task.isCancelled else { return discard(made) }
            files = made
            failed = missed
        }
    }

    /// Un document, lu et écrit hors du fil principal ; `nil` : lecture de la base refusée, parcours déjà fermé.
    /// `taken` : noms déjà pris dans ce lot, en minuscules, deux livres pouvant avoir le même titre.
    private func prepare(_ document: LibraryDocument, as format: DocumentExport.Format, taken: Set<String>) async -> Result<URL, Error>? {
        let journey = DiagnosticJourney(.export, "export", ref: DiagnosticCenter.shared.ref(document.id))
        let pages = 0...max(0, document.pageCount - 1), source = model.storage.url(for: document.id), database = model.database
        let labels = Dictionary(uniqueKeysWithValues: pages.map { ($0, document.pageLabel($0)) })
        let drafts = NoteDraftStore.shared.drafts(documentId: document.id)
        let preferences = DocumentPackageService.preferences(documentId: document.id)
        let dictionaries = model.dictionary.dictionaries.map(\.title)
        let ai = pages.map { DocumentScan.file(document.id, $0) }, fr = pages.map { DocumentAnalysisService.rawURL(document.id, "fr", $0) }
        let en = pages.map { DocumentAnalysisService.rawURL(document.id, TranslationLanguage.english.rawValue, $0) }
        let work = Task.detached(priority: .userInitiated) { () -> Result<URL, Error>? in
            // Lue ici : sur un gros livre, cette lecture fige l'écran plusieurs secondes (3,3 s relevées à la 1.6.8).
            let rotations = ExportReads.pageTransforms(database, documentId: document.id).mapValues(\.rotation)
            var annotations = DocumentExport.Annotations()
            if [.annotated, .images, .markdown].contains(format) {
                let forward: ExportPreflight.Capture = { DiagnosticCenter.shared.emit($0.level, $0) }
                guard case .ready(let read) = ExportPreflight.annotations(journey: journey, forward: forward, read: { capture in
                    try ExportReads.annotations(database, documentId: document.id, pages: pages, includingOCR: format == .markdown, report: capture)
                }) else { return nil }
                annotations = read
            }
            var folder: URL?
            let outcome = Result<URL, Error> {
                try Self.check(source, pages: document.pageCount, format)
                let made = try DocumentExport.folder(), title = DocumentExport.baseName(document.title)
                // « .. » désignerait le dossier commun des exports, « .x » un fichier caché.
                let name = title.hasPrefix(".") ? "_" + title : title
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
                let first = url.lastPathComponent
                var unique = first, rank = 2
                while taken.contains(unique.lowercased()) { unique = "\(rank) \(first)"; rank += 1 }
                guard unique != first else { return url }
                let other = made.appendingPathComponent(unique)
                try FileManager.default.moveItem(at: url, to: other)
                return other
            }
            if case .failure = outcome, let folder { Self.remove(folder) }
            return outcome
        }
        guard let outcome = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() }) else { return nil }
        var failure: Error?
        if case .failure(let error) = outcome { failure = error }
        ExportJourneyConclusion.decide(replaced: false, closed: Task.isCancelled, error: failure,
                                       preparationFailed: failure is DocumentExport.ExportPreparationFailed).close(journey)
        return outcome
    }

    /// Livre vide ou effacé entre-temps, iPad presque plein : dit avant d'écrire quoi que ce soit.
    nonisolated private static func check(_ source: URL, pages: Int, _ format: DocumentExport.Format) throws {
        guard pages > 0, let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize else { throw CocoaError(.fileReadNoSuchFile) }
        // shortcut: large estimation (images et zip coexistent, 3 Mo par page chacun) plus 500 Mo laissés libres, à affiner si un export est refusé à tort.
        let needed = 500_000_000 + Int64(format == .images ? pages * 6_000_000 : size * 2)
        let free = try FileManager.default.temporaryDirectory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free < needed { throw CocoaError(.fileWriteOutOfSpace) }
    }

    /// Fichiers qui ne seront plus proposés : fenêtre fermée pendant la préparation, ou autre format choisi.
    private func discard(_ files: [URL]) {
        Task.detached { files.forEach { Self.remove($0.deletingLastPathComponent()) } }
    }

    nonisolated private static func remove(_ folder: URL) {
        do { try FileManager.default.removeItem(at: folder) } catch {
            Diagnostics.failure("export_nettoyage", zone: .export, error: error, documentId: nil, once: true)
        }
    }
}
