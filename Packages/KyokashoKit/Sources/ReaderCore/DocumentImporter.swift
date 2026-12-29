// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
import CryptoKit
import DiagnosticKit
import Foundation

/// Replis de l'import et du stockage devenus visibles (PLAN-DIAG-001 E3 tranche 3, inventaire
/// `E3-T3-INVENTAIRE-IMPORT-v2.md`) : l'événement est construit avec l'erreur du `catch`, admis par le filtre si le site
/// est plafonné, puis transmis. Aucun titre, nom de fichier ni chemin : seulement l'étape, la cause et, si l'identifiant
/// est déjà en main, sa référence salée.
enum ImportDiagnostics {
    typealias Report = @Sendable (DiagnosticEvent) -> Void
    typealias Fault = @Sendable (String) throws -> Void
    static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    static func fallback(_ step: StaticString, _ zone: DiagnosticZone, _ error: Error, ref documentId: String?,
                         filter: DiagnosticOnceFilter?, report: Report) {
        let event = DiagnosticEvent.fallback(step, zone: zone, error: error, ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }
}

/// Emplacement des PDF importés : `<racine>/<sha256>.pdf`. Les fichiers ne sont jamais modifiés.
public struct DocumentStorage: Sendable {
    public let root: URL
    /// E3 : point d'injection et récepteur réservés aux tests (nil et centre de diagnostic dans l'app), plafond partagé
    /// par lancement pour les sites lus en boucle.
    let fault: ImportDiagnostics.Fault?
    let report: ImportDiagnostics.Report
    let filter: DiagnosticOnceFilter

    public init(root: URL) {
        self.init(root: root, fault: nil, report: ImportDiagnostics.center, filter: .shared)
    }

    init(root: URL, fault: ImportDiagnostics.Fault?, report: @escaping ImportDiagnostics.Report, filter: DiagnosticOnceFilter) {
        self.root = root
        self.fault = fault
        self.report = report
        self.filter = filter
    }

    public func url(for documentId: String) -> URL {
        root.appendingPathComponent(documentId).appendingPathExtension("pdf")
    }

    /// Retrait du PDF d'un document. Déjà absent : silence ; échec réel : le PDF reste, une ligne (E3 site 1).
    public func remove(documentId: String) {
        do {
            try fault?("stockage.retrait")
            try FileManager.default.removeItem(at: url(for: documentId))
        } catch {
            if !DiagnosticFileError.isMissing(error) {
                ImportDiagnostics.fallback("stockage_pdf_non_efface", .bibliotheque, error, ref: documentId, filter: nil, report: report)
            }
        }
    }

    /// Fichiers d'un import interrompu par un arrêt brutal (`<UUID>.partial`, `<UUID>.page`). Seuls ces noms privés, assez
    /// anciens pour ne pas être en cours d'écriture ; jamais un PDF, ni un dossier, ni un autre nom.
    @discardableResult
    public func removeAbandonedTemporaries(olderThan age: TimeInterval = 3600, now: Date = Date()) -> Int {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        let files: [URL]
        do { // E3 site 2 : racine absente = rien à nettoyer
            try fault?("import.temporaires_liste")
            files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))
        } catch {
            if !DiagnosticFileError.isMissing(error) {
                ImportDiagnostics.fallback("import_temporaires_liste", .importation, error, ref: nil, filter: nil, report: report)
            }
            return 0
        }
        var removed = 0
        for file in files where ["partial", "page"].contains(file.pathExtension)
            && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            let values: URLResourceValues
            do { // E3 site 3, plafonné : fichier sauté
                try fault?("import.temporaire_attributs")
                values = try file.resourceValues(forKeys: keys)
            } catch {
                ImportDiagnostics.fallback("import_temporaire_attributs", .importation, error, ref: nil, filter: filter, report: report)
                continue
            }
            guard values.isRegularFile == true, let date = values.contentModificationDate, now.timeIntervalSince(date) >= age else { continue }
            do { // E3 site 4, plafonné : fichier gardé, non compté ; déjà absent = silence
                try fault?("import.temporaire_retrait")
                try fm.removeItem(at: file)
                removed += 1
            } catch {
                if !DiagnosticFileError.isMissing(error) {
                    ImportDiagnostics.fallback("import_temporaire_non_efface", .importation, error, ref: nil, filter: filter, report: report)
                }
            }
        }
        return removed
    }
}

public enum ImportError: LocalizedError, Equatable {
    case notAPDF
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notAPDF: return String(localized: "Ce fichier n'est pas un PDF lisible.", bundle: .main)
        case .unreadable(let reason): return String(localized: "Lecture du fichier impossible : \(reason)", bundle: .main)
        }
    }
}

public struct ImportResult: Equatable, Sendable {
    public var document: LibraryDocument
    /// `false` si le même fichier était déjà dans la bibliothèque.
    public var isNew: Bool
    /// Comics : images illisibles ou trop lourdes laissées de côté.
    public var skippedPages = 0
}

/// Importe un PDF : empreinte SHA-256 (lue par blocs, mémoire constante), copie dans le stockage
/// de l'app, lecture du nombre de pages et du titre, enregistrement en base.
public struct DocumentImporter: Sendable {
    public let storage: DocumentStorage
    public let database: AppDatabase
    /// E3 : point d'injection et récepteur réservés aux tests (nil et centre de diagnostic dans l'app).
    let fault: ImportDiagnostics.Fault?
    let report: ImportDiagnostics.Report

    public init(storage: DocumentStorage, database: AppDatabase) {
        self.init(storage: storage, database: database, fault: nil, report: ImportDiagnostics.center)
    }

    init(storage: DocumentStorage, database: AppDatabase, fault: ImportDiagnostics.Fault?,
         report: @escaping ImportDiagnostics.Report) {
        self.storage = storage
        self.database = database
        self.fault = fault
        self.report = report
    }

    /// Empreinte SHA-256 du fichier, lu par blocs de 1 Mo.
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 1 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Taille du fichier, relue par le chemin le plus robuste disponible (revue R2, N6) : la
    /// resource `fileSize` peut être indisponible sur un fichier pourtant lisible ; une seconde
    /// lecture par les attributs évite de confondre « taille inconnue » et « PDF illisible ».
    /// `0` : le fichier n'est pas accessible du tout (les gardes des appelants concluront).
    public static func fileSize(of url: URL) -> Int64 {
        fileSize(of: url, firstValue: { try $0.resourceValues(forKeys: [.fileSizeKey]).fileSize },
                 attributes: { try FileManager.default.attributesOfItem(atPath: $0) }, report: ImportDiagnostics.center)
    }

    /// Même calcul, appels injectables pour les tests (E3 site 7). Première voie indisponible : seconde voie, conçue
    /// ainsi (silence) ; seconde voie absente : 0, silence ; seconde voie en vraie panne : 0 et une ligne.
    static func fileSize(of url: URL, firstValue: (URL) throws -> Int?, attributes: (String) throws -> [FileAttributeKey: Any],
                         report: ImportDiagnostics.Report) -> Int64 {
        if let size = try? firstValue(url), size > 0 { return Int64(size) }
        do {
            if let value = try attributes(url.path)[.size] as? NSNumber { return value.int64Value }
        } catch {
            if !DiagnosticFileError.isMissing(error) {
                ImportDiagnostics.fallback("taille_fichier_lecture", .importation, error, ref: nil, filter: nil, report: report)
            }
        }
        return 0
    }

    /// Nombre de pages et titre (métadonnées), via CoreGraphics (léger, pas de rendu).
    public static func inspect(_ url: URL) throws -> (pageCount: Int, title: String?) {
        guard let pdf = CGPDFDocument(url as CFURL), pdf.numberOfPages > 0 else { throw ImportError.notAPDF }
        var title: String?
        if let info = pdf.info {
            var raw: CGPDFStringRef?
            if CGPDFDictionaryGetString(info, "Title", &raw), let raw,
               let value = CGPDFStringCopyTextString(raw) as String? {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { title = trimmed }
            }
        }
        return (pdf.numberOfPages, title)
    }

    /// `base`, ou `base (2)`, `base (3)`… : le premier titre absent de `taken`.
    public static func uniqueTitle(_ base: String, taken: Set<String>) -> String {
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) (\(n))") { n += 1 }
        return "\(base) (\(n))"
    }

    /// Importe le fichier `source` (déjà téléchargé et lisible).
    /// - Parameter preferFileNameTitle: utilise le nom du fichier plutôt que le titre des métadonnées
    ///   (souvent vide ou générique, ex. « Microsoft PowerPoint - … »).
    @discardableResult
    public func importFile(at source: URL, displayName: String? = nil, preferFileNameTitle: Bool = true,
                           driveFileId: String? = nil, driveRevision: String? = nil) throws -> ImportResult {
        let hash: String
        do {
            hash = try Self.sha256(of: source)
        } catch {
            throw ImportError.unreadable(error.localizedDescription)
        }
        if var existing = try database.document(id: hash) {
            if let driveFileId, existing.driveFileId == nil {
                existing.driveFileId = driveFileId
                existing.driveRevision = driveRevision
                try database.save(existing)
            }
            return ImportResult(document: existing, isNew: false)
        }

        let (pageCount, metadataTitle) = try Self.inspect(source)
        let fileName = displayName ?? source.lastPathComponent
        let baseName = (fileName as NSString).deletingPathExtension
        // Retour d'usage du 24/11/2026 : deux PDF différents de même nom (« Images — Photo 1 ») se confondaient dans la
        // bibliothèque. Un titre déjà pris reçoit « (2) », « (3) »… ; rien n'est jamais remplacé (identifiant = contenu).
        let existingTitles: [String]
        do { // E3 site 8 : lecture impossible = aucun titre pris (repli d'origine)
            try fault?("import.titres")
            existingTitles = try database.allDocuments().map(\.title)
        } catch {
            ImportDiagnostics.fallback("import_titres_lecture_base", .importation, error, ref: hash, filter: nil, report: report)
            existingTitles = []
        }
        let taken = Set(existingTitles)
        let title = Self.uniqueTitle(preferFileNameTitle ? baseName : (metadataTitle ?? baseName), taken: taken)

        try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
        let destination = storage.url(for: hash)
        if !FileManager.default.fileExists(atPath: destination.path) {
            // Copie dans un fichier temporaire puis renommage : jamais de PDF à moitié copié.
            let temp = storage.root.appendingPathComponent(UUID().uuidString + ".partial")
            try FileManager.default.copyItem(at: source, to: temp)
            try FileManager.default.moveItem(at: temp, to: destination)
        }
        let size = destinationSize(destination, point: "import.taille", step: "import_taille_lecture", ref: hash) // E3 site 9
        let document = LibraryDocument(id: hash, title: title, originalFileName: fileName, pageCount: pageCount,
                                fileSize: size, driveFileId: driveFileId, driveRevision: driveRevision)
        try database.save(document)
        return ImportResult(document: document, isNew: true)
    }

    /// Remplace un document par une nouvelle version (même cours mis à jour) en gardant
    /// annotations, signets, commentaires et position de lecture.
    /// - Parameters:
    ///   - replacingInto: identifiant attendu du nouveau PDF (lot C2.3). Le remplacement est
    ///     journalé avant lui (`PageShift.withDriveReplacement`) ; si le fichier téléchargé a changé
    ///     depuis la préparation (nouvelle révision arrivée entre-temps), l'import s'arrête au lieu de
    ///     créer un document que le journal ne décrit pas.
    ///   - asideCorrections: DEC-C3 — remis à `rekeyDocument`, voir sa fiche ; l'app passe
    ///     `PageShift.asideCorrections` pour mettre de côté les lignes corrigées à la main.
    ///   - asideInk: N2 (revue R2) — fusion seulement : le dessin du survivant sur une page
    ///     disputée, mis de côté par l'app (`PageShift.asideInkDrawing`) avant d'être remplacé.
    @discardableResult
    public func replace(documentId oldId: String, withFileAt source: URL, driveRevision: String? = nil,
                        replacingInto expectedId: String? = nil,
                        asideCorrections: AppDatabase.AsideCorrections? = nil,
                        asideInk: AppDatabase.AsideInk? = nil) throws -> LibraryDocument {
        guard var old = try database.document(id: oldId) else { throw ImportError.unreadable(String(localized: "document inconnu", bundle: .main)) }
        let hash = try Self.sha256(of: source)
        if let expectedId, hash != expectedId {
            throw ImportError.unreadable(String(localized: "Le fichier a changé depuis la préparation du remplacement.", bundle: .main))
        }
        if hash == oldId {
            if let driveRevision { old.driveRevision = driveRevision; try database.save(old) }
            return old
        }
        // Après une édition de pages, l'identifiant reste celui du PDF initial : ce livre-là n'est pas celui de Drive.
        let destination = storage.url(for: hash)
        if FileManager.default.fileExists(atPath: destination.path), try Self.sha256(of: destination) != hash {
            throw ImportError.unreadable(String(localized: "Cette version du cours est déjà dans ta bibliothèque, avec des pages modifiées : mise à jour refusée.", bundle: .main))
        }
        let (pageCount, _) = try Self.inspect(source)
        if !FileManager.default.fileExists(atPath: destination.path) {
            let temp = storage.root.appendingPathComponent(UUID().uuidString + ".partial")
            try FileManager.default.copyItem(at: source, to: temp)
            try FileManager.default.moveItem(at: temp, to: destination)
        }
        let size = destinationSize(destination, point: "remplacement.taille", step: "remplacement_taille_lecture", ref: hash) // E3 site 10
        var updated = old
        updated.id = hash
        updated.pageCount = pageCount
        updated.fileSize = size
        updated.lastPageIndex = min(old.lastPageIndex, max(0, pageCount - 1))
        updated.driveRevision = driveRevision ?? old.driveRevision
        try database.rekeyDocument(from: oldId, to: updated, asideCorrections: asideCorrections, asideInk: asideInk)
        storage.remove(documentId: oldId)
        return updated
    }

    /// Taille du PDF de destination (copié à l'instant, ou déjà présent) ; 0 si la lecture lève (repli d'origine), avec une
    /// ligne : son absence n'est pas normale. Taille non numérique sans exception : 0, silence.
    private func destinationSize(_ destination: URL, point: String, step: StaticString, ref: String) -> Int64 {
        do {
            try fault?(point)
            return Self.sizeValue(try FileManager.default.attributesOfItem(atPath: destination.path))
        } catch {
            ImportDiagnostics.fallback(step, .importation, error, ref: ref, filter: nil, report: report)
            return 0
        }
    }

    /// Taille lue dans des attributs : `.size` absente ou non numérique → 0, sans erreur (repli d'origine des sites 9-10).
    static func sizeValue(_ attributes: [FileAttributeKey: Any]) -> Int64 {
        (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Supprime le document, ses annotations (cascade) et son fichier.
    public func delete(documentId: String) throws {
        try database.deleteDocument(id: documentId)
        storage.remove(documentId: documentId)
    }
}
