// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GLMOCRKit
import OCRKit
import PDFKit
import PencilKit
import ReaderCore
import ReviewKit
import SwiftUI
import UIKit

/// Événements E3 captés pendant une lecture de l'export (E4 lot L2) : celui qui arrête l'export devient l'issue du
/// parcours ; les autres sont transmis au centre tels quels. Utilisé sur le fil principal seulement.
final class CapturedEvents {
    private var events: [DiagnosticEvent] = []
    func add(_ event: DiagnosticEvent) { events.append(event) }
    /// Conclut un arrêt de lecture : le dernier événement (celui qui a arrêté la lecture) devient l'issue s'il est
    /// transférable (repli E3 en erreur) ; sinon il reste écrit tel quel et le parcours se ferme quand même sur `step`,
    /// avec la cause de l'erreur levée si elle existe (sinon `lecture`). Les autres replis sont transmis tels quels.
    func conclude(_ journey: DiagnosticJourney, step: StaticString, error: Error?) {
        if let last = events.last, journey.transfer(last) { events.removeLast() }
        else if let error { journey.fail(step, error) }
        else { journey.fail(step, cause: .lecture) }
        forwardAll()
    }
    func forwardAll() {
        for event in events { DiagnosticCenter.shared.emit(.erreur, event) }
        events = []
    }
}

/// Exporter un document depuis la bibliothèque (appui long → « Exporter… »), dans le format choisi et pour les pages
/// choisies. Tout est fait hors du fil principal ; le fichier part dans `tmp/Export` puis dans la feuille de partage.
enum DocumentExport {
    enum Format: String, CaseIterable, Identifiable {
        case original, annotated, markdown, images, cards, package
        var id: String { rawValue }
        var title: String {
            switch self {
            case .original: return String(localized: "PDF d'origine")
            case .annotated: return String(localized: "PDF annoté")
            case .markdown: return String(localized: "Texte (Markdown)")
            case .images: return String(localized: "Images PNG (zip)")
            case .cards: return String(localized: "Cartes Anki (.apkg)")
            case .package: return String(localized: "Paquet Kyōkasho (tout le document)")
            }
        }
        var detail: String {
            switch self {
            case .original: return String(localized: "Le fichier importé, tel quel.")
            case .annotated: return String(localized: "Surlignages, dessins au stylet et notes posés sur les pages ; notes en fin de fichier.")
            case .markdown: return String(localized: "Mise en page IA (sinon texte de l'OCR), traductions française et anglaise si elles existent, notes.")
            case .images: return String(localized: "Une image par page (avec annotations), dans un fichier zip.")
            case .cards: return String(localized: "Les cartes de révision créées depuis ce document.")
            case .package: return String(localized: "PDF, notes, surlignages, dessins, OCR et retouches, lectures IA, traductions, analyse et brouillons : à réimporter tel quel dans Kyōkasho sur un autre appareil. Sans cartes, conversations ni réglages de l'app.")
            }
        }
        var icon: String {
            switch self {
            case .original: return "doc"
            case .annotated: return "pencil.tip.crop.circle"
            case .markdown: return "text.alignleft"
            case .images: return "photo.on.rectangle"
            case .cards: return "rectangle.stack"
            case .package: return "shippingbox"
            }
        }
        /// Pas de choix de pages pour le fichier d'origine ni les cartes.
        var usesPages: Bool { self != .original && self != .cards && self != .package }
    }

    /// Ce qu'il faut lire dans la base, pris sur le fil principal (la base est partagée). Type et lecture dans le paquet
    /// (`ExportReads.annotations`, PLAN-DIAG-001 E3 tranche 6) : une lecture de la base qui échoue arrête l'export.
    typealias Annotations = ExportAnnotations

    /// Échec déjà expliqué à l'utilisateur (revue DeepSeek #11) : l'export des cartes repart de ce qui a été lu sur le
    /// fil principal ; si ces cartes ont disparu entre-temps (écran d'export rouvert, cartes supprimées), le message
    /// doit le dire — `CocoaError(.fileWriteUnknown)` n'affichait qu'une phrase système (« The file couldn't be saved »).
    struct CardsUnavailable: LocalizedError {
        var errorDescription: String? { String(localized: "Cartes indisponibles : rouvre l'écran d'export.") }
    }

    /// Dossier propre à chaque export (`tmp/Export/<uuid>`, vidé par le système) : deux exports ne se gênent pas.
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Nom de fichier sûr à partir du titre.
    static func baseName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Kyokasho" : String(cleaned.prefix(80))
    }

    // MARK: PDF annoté / images

    /// Dessine les annotations d'une page dans le repère PDF de la page (y vers le haut), après
    /// `context.concatenate(page.transform(for: .cropBox))`.
    static func drawAnnotations(page index: Int, _ a: Annotations, documentId: String, in ctx: CGContext) {
        for h in a.highlights where h.pageIndex == index {
            ctx.setFillColor(h.color.uiColor.withAlphaComponent(0.35).cgColor)
            for r in h.rects { ctx.fill(CGRect(x: r.x, y: r.y, width: r.width, height: r.height)) }
        }
        if let data = a.ink[index], let drawing = ExportReads.drawing(data, documentId: documentId), !drawing.strokes.isEmpty {
            // Encre en repère de page ; l'image de PencilKit a l'axe y vers le bas : retournée pour le repère PDF.
            let rect = drawing.bounds.insetBy(dx: -2, dy: -2)
            let image = drawing.image(from: rect, scale: 3)
            if let cg = image.cgImage {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(cg, in: rect)
                ctx.restoreGState()
            }
        }
        // Notes ancrées : pastille numérotée sur le mot (le texte des notes est en fin de fichier).
        let notes = a.comments.filter { $0.pageIndex == index }
        for (n, note) in notes.enumerated() {
            guard let r = note.anchorRect else { continue }
            let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
            ctx.setStrokeColor(UIColor.systemOrange.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(rect.insetBy(dx: -1, dy: -1))
            let badge = CGRect(x: rect.maxX - 2, y: rect.maxY - 2, width: 12, height: 12)
            ctx.setFillColor(UIColor.systemOrange.cgColor)
            ctx.fillEllipse(in: badge)
            drawText("\(n + 1)", at: CGPoint(x: badge.midX, y: badge.midY), size: 8, color: .white, in: ctx)
        }
    }

    /// Texte centré sur un point, dans un repère PDF (y vers le haut).
    static func drawText(_ text: String, at point: CGPoint, size: CGFloat, color: UIColor, in ctx: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: point.x - bounds.width / 2, y: point.y - bounds.height / 2 - bounds.minY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// PDF des pages **telles qu'à l'écran** (PLAN-DATA03-001, E2, DEC-01 = A) : les annotations sont enregistrées dans
    /// le repère des pages égalisées (même hauteur) ; les dessiner sur le PDF d'origine les décalait sur les pages
    /// redessinées (enquête D-03). Sans page à égaliser, c'est le PDF d'origine.
    static func displayedPDF(source: URL, documentId: String, database: AppDatabase) throws -> PDFDocument? {
        if let prepared = ReaderController.equalizedDocument(url: source, documentId: documentId, database: database)?.pdf {
            return prepared
        }
        guard let original = PDFDocument(url: source) else { return nil }
        // Revue R2 DATA-03 (n°4) : jamais de repli silencieux. Si une page devait être remise à la hauteur commune et que
        // la préparation a échoué, l'export s'arrête avec un message au lieu de décaler les annotations.
        let pages = (0..<original.pageCount).compactMap { original.page(at: $0) }
        let heights = pages.map { PageEqualization.displayedHeight(box: $0.bounds(for: .cropBox), rotation: $0.rotation) }
        let stored = ExportReads.equalizationReference(database, documentId: documentId).map { CGFloat($0) }
        if let common = stored ?? PageEqualization.commonHeight(heights),
           heights.contains(where: { PageEqualization.factor(height: $0, common: common) != nil }) {
            // E4 lot L2 : cet échec est l'issue du parcours d'export (étape `export_egalisation`), écrite une seule fois.
            throw ExportPreparationFailed()
        }
        return original
    }

    /// Rotation choisie dans Kyōkasho (`PageTransform`), ajoutée à celle du PDF comme dans le lecteur : la page exportée a
    /// l'orientation vue à l'écran (essais Kimi/Hy4 du 14/11/2026 : l'export l'ignorait). Les annotations sont en repère
    /// de page et suivent par `page.transform(for:)`. `PDFPage.rotation` notifie UIKit : posée sur le fil principal.
    static func applyAppRotation(_ page: PDFPage, extra: Int?) {
        guard let extra, PageTransform.normalizedRotation(extra) != 0 else { return }
        let rotation = PageTransform.effectiveRotation(intrinsic: page.rotation, additional: extra)
        if Thread.isMainThread { page.rotation = rotation } else { DispatchQueue.main.sync { page.rotation = rotation } }
    }

    struct ExportPreparationFailed: LocalizedError {
        var errorDescription: String? {
            String(localized: "Les pages n'ont pas pu être préparées comme à l'écran : réessaie l'export (les annotations seraient décalées).")
        }
    }

    static func annotatedPDF(source: URL, documentId: String, database: AppDatabase, pages: ClosedRange<Int>, _ a: Annotations, title: String,
                             labels: [Int: String], rotations: [Int: Int] = [:], to url: URL, progress: (Int) -> Void) throws {
        guard let doc = try displayedPDF(source: source, documentId: documentId, database: database) else { throw CocoaError(.fileReadCorruptFile) }
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: title] as CFDictionary)
        else { throw CocoaError(.fileWriteUnknown) }
        for (k, index) in pages.enumerated() {
            try Task.checkCancellation()
            guard let page = doc.page(at: index) else { continue }
            applyAppRotation(page, extra: rotations[index])
            let bounds = page.bounds(for: .cropBox)
            var media = CGRect(origin: .zero, size: page.rotation % 180 == 0 ? bounds.size
                                                   : CGSize(width: bounds.height, height: bounds.width))
            ctx.beginPage(mediaBox: &media)
            page.draw(with: .cropBox, to: ctx)
            ctx.saveGState()
            ctx.concatenate(page.transform(for: .cropBox))
            drawAnnotations(page: index, a, documentId: documentId, in: ctx)
            ctx.restoreGState()
            ctx.endPage()
            progress(k + 1)
        }
        // Notes en fin de fichier, page par page.
        let notes = a.comments.sorted { ($0.pageIndex, $0.createdAt) < ($1.pageIndex, $1.createdAt) }
        if !notes.isEmpty { notesPages(notes, labels: labels, in: ctx) }
        ctx.closePDF()
    }

    /// Pages A4 de texte : « p. X — n° : note ».
    private static func notesPages(_ notes: [PageComment], labels: [Int: String], in ctx: CGContext) {
        let text = NSMutableAttributedString(string: "Notes\n\n", attributes: [.font: UIFont.boldSystemFont(ofSize: 18)])
        var counter: [Int: Int] = [:]
        for note in notes {
            counter[note.pageIndex, default: 0] += 1
            let label = labels[note.pageIndex] ?? String(note.pageIndex + 1)
            let anchor = note.anchorText.map { " « \($0) »" } ?? ""
            text.append(NSAttributedString(string: "p. \(label) — n° \(counter[note.pageIndex]!)\(anchor)\n",
                                           attributes: [.font: UIFont.boldSystemFont(ofSize: 12)]))
            text.append(NSAttributedString(string: note.body.isEmpty ? String(localized: "(dessin seulement)\n\n") : note.body + "\n\n",
                                           attributes: [.font: UIFont.systemFont(ofSize: 12)]))
        }
        let setter = CTFramesetterCreateWithAttributedString(text)
        var start = 0
        while start < text.length {
            var media = CGRect(x: 0, y: 0, width: 595, height: 842)
            ctx.beginPage(mediaBox: &media)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0),
                                                 CGPath(rect: media.insetBy(dx: 48, dy: 56), transform: nil), nil)
            CTFrameDraw(frame, ctx)
            ctx.endPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            guard shown > 0 else { break }
            start += shown
        }
    }

    static func images(source: URL, documentId: String, database: AppDatabase, pages: ClosedRange<Int>, _ a: Annotations, labels: [Int: String],
                       rotations: [Int: Int] = [:], folder: URL, progress: (Int) -> Void) throws {
        guard let doc = try displayedPDF(source: source, documentId: documentId, database: database) else { throw CocoaError(.fileReadCorruptFile) }
        for (k, index) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = doc.page(at: index) else { return }
                applyAppRotation(page, extra: rotations[index])
                let bounds = page.bounds(for: .cropBox)
                let size = page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
                // ≈ 200 ppp, plafonné (mémoire de l'iPad).
                let scale = min(200 / 72, 3000 / max(size.width, size.height))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let image = UIGraphicsImageRenderer(size: CGSize(width: size.width * scale, height: size.height * scale),
                                                    format: format).image { r in
                    let ctx = r.cgContext
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: r.format.bounds.size))
                    // Repère PDF (y vers le haut) à l'échelle voulue.
                    ctx.translateBy(x: 0, y: size.height * scale)
                    ctx.scaleBy(x: scale, y: -scale)
                    page.draw(with: .cropBox, to: ctx)
                    ctx.concatenate(page.transform(for: .cropBox))
                    drawAnnotations(page: index, a, documentId: documentId, in: ctx)
                }
                let name = String(format: "p%04d", index + 1) + (labels[index].map { "-\($0)" } ?? "") + ".png"
                try image.pngData()?.write(to: folder.appendingPathComponent(baseName(name)))
            }
            progress(k + 1)
        }
    }

    /// Dossier → zip (fonction du système, sans bibliothèque).
    static func zip(_ folder: URL, to url: URL) throws {
        var result: Result<Void, Error> = .failure(CocoaError(.fileWriteUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            result = Result { try FileManager.default.copyItem(at: zipped, to: url) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    // MARK: Markdown

    static func markdown(documentId: String, title: String, pages: ClosedRange<Int>, _ a: Annotations,
                         labels: [Int: String], aiFile: (Int) -> URL, frenchFile: (Int) -> URL,
                         englishFile: ((Int) -> URL)? = nil) -> String {
        var out = "# \(title)\n"
        for index in pages {
            let label = labels[index] ?? String(index + 1)
            out += String(localized: "\n---\n\n## Page \(label)\n\n")
            if let ai = ExportReads.text(aiFile(index), step: "export_lecture_ia_illisible", documentId: documentId), !ai.isEmpty {
                // Images de la mise en page IA : leurs coordonnées n'ont pas de sens hors de l'app.
                out += ai.replacingOccurrences(of: "<img[^>]*>", with: "", options: .regularExpression) + "\n"
            } else if let ocr = a.ocr[index] {
                out += ocr.lines.map(\.text).joined(separator: "\n") + "\n"
            } else {
                out += String(localized: "_(page pas encore lue)_\n")
            }
            if let fr = ExportReads.text(frenchFile(index), step: "export_traduction_fr_illisible", documentId: documentId), !fr.isEmpty {
                out += String(localized: "\n### Traduction\n\n") + fr.replacingOccurrences(of: "<img[^>]*>", with: "", options: .regularExpression) + "\n"
            }
            // Traduction anglaise, si la page en a une (en plus ou à la place de la française).
            if let englishFile, let en = ExportReads.text(englishFile(index), step: "export_traduction_en_illisible", documentId: documentId),
               !en.isEmpty {
                out += String(localized: "\n### Translation (English)\n\n") + en.replacingOccurrences(of: "<img[^>]*>", with: "", options: .regularExpression) + "\n"
            }
            let highlights = a.highlights.filter { $0.pageIndex == index && !$0.text.isEmpty }
            if !highlights.isEmpty {
                out += String(localized: "\n### Surlignages\n\n") + highlights.map { "- \($0.text)" }.joined(separator: "\n") + "\n"
            }
            let notes = a.comments.filter { $0.pageIndex == index && !$0.body.isEmpty }
            if !notes.isEmpty {
                out += String(localized: "\n### Notes\n\n") + notes.map { n in
                    (n.anchorText.map { "- **\($0)** : " } ?? "- ") + n.body.replacingOccurrences(of: "\n", with: " ")
                }.joined(separator: "\n") + "\n"
            }
        }
        return out
    }
}

/// Feuille « Exporter… » : format, pages, puis partage du fichier.
struct DocumentExportSheet: View {
    let document: LibraryDocument
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var review: ReviewModel
    @Environment(\.dismiss) private var dismiss
    @State private var format = DocumentExport.Format.annotated
    @State private var first = 1
    @State private var last = 1
    @State private var working: (done: Int, total: Int)?
    @State private var result: URL?
    @State private var error: String?
    /// Export en cours (annulé si la feuille se ferme) et son numéro : un résultat d'un export remplacé est ignoré.
    @State private var task: Task<Void, Never>?
    @State private var run = UUID()
    /// E4 lot L2 : préparation dont la fenêtre a été fermée (sert seulement au diagnostic : `succes` ou `export_ferme`).
    @State private var closedRun: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    ForEach(DocumentExport.Format.allCases) { f in
                        Button { format = f; result = nil } label: {
                            HStack(spacing: 12) {
                                Image(systemName: f.icon).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.title).foregroundStyle(.primary)
                                    Text(f.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if format == f { Image(systemName: "checkmark").foregroundStyle(Atelier.Tint.read) }
                            }
                        }
                    }
                }
                .disabled(working != nil)
                if format.usesPages {
                    Section("Pages (\(document.pageCount) dans le PDF)") {
                        Stepper("De la page \(first)", value: $first, in: 1...max(1, last))
                        Stepper("À la page \(last)", value: $last, in: first...max(first, document.pageCount))
                        Button("Tout le document") { first = 1; last = document.pageCount }
                    }
                    .disabled(working != nil)
                }
                Section {
                    if let working {
                        ProgressView(value: Double(working.done), total: Double(max(1, working.total))) {
                            Text("Préparation… \(working.done) / \(working.total)")
                        }
                    } else if let result {
                        Label("Fichier prêt : \(result.lastPathComponent)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        ShareLink(item: result) {
                            Label("Enregistrer ou envoyer le fichier", systemImage: "square.and.arrow.up")
                                .font(.headline)
                        }
                    } else {
                        Button { start() } label: { Label("Préparer le fichier", systemImage: "doc.badge.gearshape") }
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                } header: {
                    Text(verbatim: result == nil ? String(localized: "Étape 1 sur 2 : préparer") : String(localized: "Étape 2 sur 2 : enregistrer ou envoyer"))
                } footer: {
                    if working != nil {
                        Text("Garde cette fenêtre ouverte : la fermer annule la préparation.")
                    } else if result != nil {
                        Text("Le fichier n'est pas encore enregistré : touche le bouton ci-dessus pour choisir où le mettre.")
                    } else {
                        Text("Rien n'est enregistré à cette étape. Un bouton apparaîtra ici quand le fichier sera prêt.")
                    }
                }
            }
            .navigationTitle("Exporter « \(document.title) »")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { closedRun = run; dismiss() } } }
            .onAppear { last = max(1, document.pageCount) }
            .onDisappear { closedRun = run; task?.cancel() }
            .onChange(of: first) { _ in result = nil }
            .onChange(of: last) { _ in result = nil }
        }
    }

    private func start() {
        error = nil
        result = nil
        task?.cancel()
        run = UUID()
        let runId = run, doc = document, source = model.storage.url(for: document.id)
        // PLAN-DIAG-001 E4 lot L2 (`E4-CONTRAT-v4.md` § 4) : un parcours par « Préparer le fichier », fermé une seule fois.
        let journey = DiagnosticJourney(.export, "export", ref: DiagnosticCenter.shared.ref(doc.id))
        let pages = (first - 1)...(max(first, last) - 1)
        let name = DocumentExport.baseName(doc.title)
        let labels = Dictionary(uniqueKeysWithValues: pages.map { ($0, doc.pageLabel($0)) })
        let format = format
        // Lu ici (base et cartes partagées avec l'app), écrit hors du fil principal.
        let rotations = ExportReads.pageTransforms(model.database, documentId: doc.id).mapValues(\.rotation)
        // Une lecture de la base qui échoue arrête l'export ici, avant tout fichier (AV-DIAG-007, choix de NOxygen59) :
        // sinon le fichier sortirait sans surlignages, notes, encre ou texte, sans rien dire.
        let annotations: DocumentExport.Annotations
        if format == .annotated || format == .images || format == .markdown {
            // Lecture illisible : l'événement E3 qui arrête l'export devient l'issue du parcours (une seule ligne) ; les
            // replis qui n'arrêtent rien (OCR indécodable) sont écrits comme avant.
            let captured = CapturedEvents()
            do {
                annotations = try ExportReads.annotations(model.database, documentId: doc.id, pages: pages,
                                                          report: { captured.add($0) })
                captured.forwardAll()
            } catch is CancellationError {
                captured.forwardAll()
                journey.cancel("export")
                return
            } catch {
                captured.conclude(journey, step: "export_annotations_lecture", error: error)
                self.error = String(localized: "Les annotations de ce document n'ont pas pu être lues : l'export est arrêté pour ne pas produire un fichier incomplet. Partage le journal de diagnostic.")
                return
            }
        } else {
            annotations = DocumentExport.Annotations()
        }
        var cards: (cards: [StudyCard], template: NoteTemplate, mediaRoot: URL)?
        if format == .cards {
            guard let template = review.defaultTemplate, let templateId = template.id else {
                journey.refuse("export_refus_modele")
                error = String(localized: "Aucun modèle de carte."); return
            }
            let read: [StudyCard]?
            let captured = CapturedEvents()
            do {
                read = try ReviewStoreReads.exportCards(review.store, documentId: doc.id, templateId: templateId,
                                                        report: { captured.add($0) })
            } catch {
                journey.cancel("export")
                return // annulation seulement
            }
            guard let list = read else {
                captured.conclude(journey, step: "export_cartes_lecture", error: nil)
                error = String(localized: "Les cartes de ce document n'ont pas pu être lues. Partage le journal de diagnostic.")
                return
            }
            guard !list.isEmpty else {
                journey.refuse("export_refus_aucune_carte")
                error = String(localized: "Aucune carte créée depuis ce document."); return
            }
            cards = (list, template, review.store.mediaRoot)
        }
        // Paquet complet : valeurs de l'app lues ici, fichier écrit hors du fil principal.
        let database = model.database
        let drafts = NoteDraftStore.shared.drafts(documentId: doc.id)
        let preferences = DocumentPackageService.preferences(documentId: doc.id)
        let dictionaries = model.dictionary.dictionaries.map(\.title)
        let total = format.usesPages ? pages.count : 1
        let lower = pages.lowerBound
        let ai = pages.map { DocumentScan.file(doc.id, $0) }, fr = pages.map { DocumentAnalysisService.rawURL(doc.id, "fr", $0) }
        let en = pages.map { DocumentAnalysisService.rawURL(doc.id, TranslationLanguage.english.rawValue, $0) }
        working = (0, total)
        task = Task.detached(priority: .userInitiated) {
            // Progression ignorée une fois l'export fini ou remplacé (aucun retour à « Préparation… »).
            let report: @Sendable (Int) -> Void = { n in
                Task { @MainActor in if run == runId, working != nil { working = (n, total) } }
            }
            let outcome = Result<URL, Error> {
                let folder = try DocumentExport.folder()
                switch format {
                case .original:
                    let url = folder.appendingPathComponent(name + ".pdf")
                    try FileManager.default.copyItem(at: source, to: url)
                    return url
                case .cards:
                    let url = folder.appendingPathComponent(name + ".apkg")
                    // C1.5 (audit du 09/11/2026) : plus de déballage forcé `cards!`. Revue DeepSeek #11 : l'absence de
                    // cartes préparées reçoit une phrase en français, pas le message système de `CocoaError`.
                    guard let cards else { throw DocumentExport.CardsUnavailable() }
                    try AnkiExport.apkg(cards: cards.cards, template: cards.template, deckName: doc.title,
                                        mediaRoot: cards.mediaRoot, to: url)
                    return url
                case .annotated:
                    let url = folder.appendingPathComponent(name + String(localized: " (annoté).pdf"))
                    try DocumentExport.annotatedPDF(source: source, documentId: doc.id, database: database, pages: pages, annotations, title: doc.title,
                                                    labels: labels, rotations: rotations, to: url, progress: report)
                    return url
                case .images:
                    let dir = folder.appendingPathComponent(name, isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try DocumentExport.images(source: source, documentId: doc.id, database: database, pages: pages, annotations, labels: labels,
                                              rotations: rotations, folder: dir, progress: report)
                    let url = folder.appendingPathComponent(name + " (images).zip")
                    try DocumentExport.zip(dir, to: url)
                    return url
                case .package:
                    return try DocumentPackageService.export(doc, database: database, pdf: source, drafts: drafts,
                                                             preferences: preferences, dictionaries: dictionaries, to: folder)
                case .markdown:
                    let text = DocumentExport.markdown(documentId: doc.id, title: doc.title, pages: pages, annotations,
                                                       labels: labels, aiFile: { ai[$0 - lower] },
                                                       frenchFile: { fr[$0 - lower] }, englishFile: { en[$0 - lower] })
                    let url = folder.appendingPathComponent(name + ".md")
                    try text.write(to: url, atomically: true, encoding: .utf8)
                    return url
                }
            }
            await MainActor.run {
                // E4 lot L2 : l'ancien parcours finit toujours (remplacé, fermé, panne, adopté) ; jamais le nouveau.
                var failure: Error?
                if case .failure(let e) = outcome { failure = e }
                ExportJourneyConclusion.decide(replaced: run != runId, closed: closedRun == runId, error: failure,
                                               preparationFailed: failure is DocumentExport.ExportPreparationFailed).close(journey)
                guard run == runId else { return }
                working = nil
                switch outcome {
                case .success(let url): result = url
                case .failure(is CancellationError): break
                // Déjà une phrase pour l'utilisateur : pas de préfixe « Export impossible : » devant (revue DeepSeek #11).
                case .failure(let e as DocumentExport.CardsUnavailable): error = e.localizedDescription
                case .failure(let e): error = String(localized: "Export impossible : \(e.localizedDescription)")
                }
            }
        }
    }
}
