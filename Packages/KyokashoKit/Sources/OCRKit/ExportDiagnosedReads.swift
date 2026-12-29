// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import PencilKit
import ReaderCore

/// Ce qu'il faut lire dans la base pour exporter des pages, pris sur le fil principal (la base est partagée).
/// Déplacé tel quel depuis `DocumentExport.Annotations` (app) ; l'app garde ce nom par un alias.
public struct ExportAnnotations: Sendable {
    public var highlights: [Highlight] = []
    public var comments: [PageComment] = []
    public var ink: [Int: Data] = [:]
    public var ocr: [Int: OCRPage] = [:]

    public init() {}
}

/// Lectures de l'export à repli silencieux, **déplacées telles quelles** depuis `App/Library/DocumentExport.swift` pour
/// être testées (PLAN-DIAG-001 E3 tranche 6, avenant AV-DIAG-007, inventaire `E3-T6-INVENTAIRE-EXPORT.md`).
///
/// Chaque fonction garde l'appel d'origine et le même repli ; seule une vraie erreur émet un événement `repli` (zone
/// `export`, référence courte du document quand l'identifiant est en main ; jamais un titre, un texte de page, une note,
/// un chemin ni un nom de fichier). Exceptions voulues (classe c, choix de NOxygen59) : une lecture **dans la base** des
/// surlignages, notes, encre ou OCR qui échoue arrête l'export (`AnnotationsUnreadable`) au lieu de produire un fichier
/// incomplet. Les paramètres `read…` valent l'appel réel ; un test les remplace par une fermeture qui compte puis appelle
/// ce même appel.
public enum ExportReads {
    public typealias Report = (DiagnosticEvent) -> Void
    public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    /// Marqueur sans texte : l'app affiche son propre message traduit dans l'alerte d'export.
    public struct AnnotationsUnreadable: Error, Equatable {
        public init() {}
    }

    /// Construit l'événement avec l'erreur du `catch`, l'admet par le filtre s'il y en a un (clé : étape et cause de
    /// **cet** événement), puis le transmet. L'annulation n'est jamais un repli.
    static func fallback(_ step: StaticString, _ error: Error, documentId: String?, filter: DiagnosticOnceFilter?,
                         report: Report) {
        if error is CancellationError { return }
        let event = DiagnosticEvent.fallback(step, zone: .export, error: error,
                                             ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }

    /// Lectures de la base utilisées par `annotations` ; chacune vaut l'appel réel par défaut.
    public struct AnnotationSources {
        public var highlights: (AppDatabase, String) throws -> [Highlight] = { try $0.highlights(documentId: $1) }
        public var comments: (AppDatabase, String) throws -> [PageComment] = { try $0.comments(documentId: $1) }
        public var ink: (AppDatabase, String, Int) throws -> InkDrawing? = { try $0.inkDrawing(documentId: $1, pageIndex: $2) }
        public var ocr: (AppDatabase, String) throws -> [OCRResultRecord] = { try $0.ocrResults(documentId: $1) }
        public var decode: (Data) throws -> OCRPage = { try JSONDecoder().decode(OCRPage.self, from: $0) }

        public init() {}
    }

    /// Sites 1 à 5. Mêmes lectures, mêmes filtres de pages, même ordre (OCR le plus récent de chaque page, version
    /// corrigée à la main d'abord). Une lecture de la base qui lève → événement non plafonné (une fois par export demandé) puis
    /// `AnnotationsUnreadable`, sans lire la suite. Une annulation est relancée telle quelle (ni événement, ni message).
    /// Un OCR enregistré indécodable est sauté comme avant (un plus ancien valide de la même page reste), avec un
    /// événement plafonné.
    ///
    /// `includingOCR` : seul le Markdown écrit le texte OCR. Les autres formats ne le lisent pas : sur un gros livre, cette
    /// lecture sur le fil principal figeait l'écran (3,3 s à l'export PNG, recette 1.6.8) sans rien apporter au fichier.
    public static func annotations(_ database: AppDatabase, documentId: String, pages: ClosedRange<Int>,
                                   includingOCR: Bool = true,
                                   sources: AnnotationSources = AnnotationSources(),
                                   filter: DiagnosticOnceFilter = .shared, report: Report = center) throws -> ExportAnnotations {
        func required<T>(_ step: StaticString, _ body: () throws -> T) throws -> T {
            do { return try body() } catch {
                if error is CancellationError { throw error }
                fallback(step, error, documentId: documentId, filter: nil, report: report)
                throw AnnotationsUnreadable()
            }
        }
        var a = ExportAnnotations()
        a.highlights = try required("export_surlignages_lecture") { try sources.highlights(database, documentId) }
            .filter { pages.contains($0.pageIndex) }
        a.comments = try required("export_notes_lecture") { try sources.comments(database, documentId) }
            .filter { pages.contains($0.pageIndex) }
        for page in pages {
            if let ink = try required("export_encre_lecture", { try sources.ink(database, documentId, page) }) {
                a.ink[page] = ink.data
            }
        }
        guard includingOCR else { return a }
        let records = try required("export_ocr_lecture") { try sources.ocr(database, documentId) }
            .filter { pages.contains($0.pageIndex) }
        // Correction d'un ancien format, que l'écran ne montre plus : pas de priorité.
        func corrected(_ page: OCRPage) -> Bool { page.hasManualEdits && page.version >= OCRPage.unrotatedMinimumVersion }
        for record in records.sorted(by: { $0.createdAt < $1.createdAt }) {
            let page: OCRPage
            do { page = try sources.decode(record.json) } catch {
                fallback("export_ocr_illisible", error, documentId: documentId, filter: filter, report: report)
                continue
            }
            // La plus récente, sauf devant une version corrigée à la main : elle passe toujours d'abord, comme à l'écran.
            if !page.lines.isEmpty, corrected(page) || a.ocr[record.pageIndex].map(corrected) != true { a.ocr[record.pageIndex] = page }
        }
        return a
    }

    /// Site 6 : dessin enregistré indécodable → encre non dessinée sur cette page (comme avant), événement plafonné.
    /// Appelé au rendu (PDF annoté, images), jamais pour le Markdown.
    public static func drawing(_ data: Data, documentId: String, filter: DiagnosticOnceFilter = .shared,
                               report: Report = center) -> PKDrawing? {
        do { return try PKDrawing(data: data) } catch {
            fallback("export_encre_illisible", error, documentId: documentId, filter: filter, report: report)
            return nil
        }
    }

    /// Site 7 : hauteur de référence illisible → `nil`, la hauteur commune est recalculée comme avant (l'arrêt DATA-03
    /// de l'appelant reste inchangé). Une valeur absente est un `nil` normal, sans événement.
    public static func equalizationReference(_ database: AppDatabase, documentId: String,
                                             filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                             read: (AppDatabase, String) throws -> Double? = {
                                                 try $0.equalizationReference(documentId: $1)
                                             }) -> Double? {
        do { return try read(database, documentId) } catch {
            fallback("export_reference_egalisation", error, documentId: documentId, filter: filter, report: report)
            return nil
        }
    }

    /// Sites 8 à 10 : texte d'une lecture IA ou d'une traduction. Fichier absent (`DiagnosticFileError.isMissing`) →
    /// `nil` silencieux, cas normal d'une page pas encore lue ; toute autre panne (permission, encodage…) → `nil` comme
    /// avant, avec un événement plafonné.
    public static func text(_ url: URL, step: StaticString, documentId: String,
                            filter: DiagnosticOnceFilter = .shared, report: Report = center,
                            read: (URL) throws -> String = { try String(contentsOf: $0, encoding: .utf8) }) -> String? {
        do { return try read(url) } catch {
            if !DiagnosticFileError.isMissing(error) {
                fallback(step, error, documentId: documentId, filter: filter, report: report)
            }
            return nil
        }
    }

    /// Site 11 : rotations choisies dans Kyōkasho illisibles → `[:]` (pages exportées sans elles, comme avant), avec un
    /// événement plafonné (lu à chaque export, quel que soit le format).
    public static func pageTransforms(_ database: AppDatabase, documentId: String,
                                      filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                      read: (AppDatabase, String) throws -> [Int: PageTransform] = {
                                          try $0.pageTransforms(documentId: $1)
                                      }) -> [Int: PageTransform] {
        do { return try read(database, documentId) } catch {
            fallback("export_rotations_lecture", error, documentId: documentId, filter: filter, report: report)
            return [:]
        }
    }
}
