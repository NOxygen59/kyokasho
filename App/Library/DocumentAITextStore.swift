// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import OCRKit

/// Un seul emplacement pour les lectures IA d'un document. Le texte enregistré reste celui du
/// modèle ; les corrections de présentation sont appliquées à la lecture, sans modifier l'original.
enum DocumentAITextStore {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Analysis", isDirectory: true)
    }

    static func url(documentId: String, reader: String, page: Int) -> URL {
        folder.appendingPathComponent(documentId, isDirectory: true)
            .appendingPathComponent("\(reader)-\(page).md")
    }

    /// Lecture OvisOCR2 corrigée par l'utilisateur, à côté du fichier du modèle, qui n'est jamais réécrit :
    /// même forme de nom, donc suivie par les décalages de pages, les sauvegardes et les paquets.
    static let correctedReader = "ovisedit"

    /// Pages exportables par « Lectures OvisOCR2… » : lues par OvisOCR2 ou corrigées à la main (une correction reste
    /// exportable même sans le fichier du modèle ; revue Codex de P-28 E1, relecture finale B3). Erreurs comme `pageCount`.
    static func ovisExportablePageCount(documentId: String, pageCount: Int) throws -> Int {
        let directory = folder.appendingPathComponent(documentId, isDirectory: true)
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch where DiagnosticFileError.isMissing(error) {
            names = []
        }
        // Seuls les noms que l'export lira (`<lecteur>-<page>.md`, page du livre) comptent : pas « -01 » ni hors bornes.
        let pages = names.compactMap { name -> Int? in
            for reader in [ModelSpec.ovisocr2.id, correctedReader] where name.hasPrefix(reader + "-") && name.hasSuffix(".md") {
                guard let page = Int(name.dropFirst(reader.count + 1).dropLast(3)), (0..<pageCount).contains(page),
                      name == "\(reader)-\(page).md" else { return nil }
                return page
            }
            return nil
        }
        return Set(pages).count
    }

    static func hasCorrection(documentId: String, page: Int) -> Bool {
        FileManager.default.fileExists(atPath: url(documentId: documentId, reader: correctedReader, page: page).path)
    }

    static func writeCorrection(_ text: String, documentId: String, page: Int) throws {
        let target = url(documentId: documentId, reader: correctedReader, page: page)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
        // C3.1 (audit du 09/11/2026, décision A de NOxygen59) : texte corrigé = traductions à refaire, comme une relecture.
        removeTranslations(documentId: documentId, page: page)
    }

    /// Retour à la lecture d'OvisOCR2, sans rien relancer.
    static func removeCorrection(documentId: String, page: Int) {
        guard hasCorrection(documentId: documentId, page: page) else { return }
        do {
            try FileManager.default.removeItem(at: url(documentId: documentId, reader: correctedReader, page: page))
        } catch {
            // La correction est toujours là, donc toujours affichée : ses traductions restent aussi.
            Diagnostics.failure("correction_effacement", zone: .analyse, error: error, documentId: documentId)
            return
        }
        // C3.1 : la traduction suivait le texte corrigé ; elle ne correspond plus à la lecture retrouvée.
        removeTranslations(documentId: documentId, page: page)
    }

    /// Traductions de la page (toutes langues) effacées : elles ne correspondent plus au texte japonais.
    private static func removeTranslations(documentId: String, page: Int) {
        for language in AIPageFile.translationReaders {
            do {
                try FileManager.default.removeItem(at: url(documentId: documentId, reader: language, page: page))
            } catch {
                if !DiagnosticFileError.isMissing(error) {
                    Diagnostics.failure("traduction_effacement", zone: .analyse, error: error, documentId: documentId)
                }
            }
        }
    }

    /// Langues dans lesquelles la page est traduite.
    static func translations(documentId: String, page: Int) -> Set<String> {
        AIPageFile.translationReaders.filter {
            FileManager.default.fileExists(atPath: url(documentId: documentId, reader: $0, page: page).path)
        }
    }

    /// Relance d'une page en boucle (AV-BOUCLES-02) : comme `write`, mais seulement si le nouveau texte est bon
    /// (`LoopRetry.replace`). Faux : rien n'a changé, traductions comprises.
    static func replaceLoop(_ text: String, documentId: String, reader: String, page: Int) throws -> Bool {
        let japanese = reader == ModelSpec.ovisocr2.id && OCRTargetLanguage.forDocument(documentId) == .japanese
        let translations = reader != ModelSpec.ovisocr2.id ? [] : AIPageFile.translationReaders.map {
            url(documentId: documentId, reader: $0, page: page)
        }
        return try LoopRetry.replace(at: url(documentId: documentId, reader: reader, page: page), with: text,
                                     dropping: translations, normalize: japanese ? JapaneseOCRText.normalize : { $0 },
                                     leftover: { Diagnostics.failure("traduction_effacement", zone: .analyse, error: $0, documentId: documentId) })
    }

    /// Pages qui ont une lecture IA ou une correction, dans l'ordre : un seul parcours du dossier, pas une ouverture de fichier par page.
    static func readPages(documentId: String) throws -> [Int] {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(documentId, isDirectory: true).path) } catch CocoaError.fileReadNoSuchFile {
            return [] // aucune page lue
        }
        return Set(names.compactMap { name -> Int? in
            guard name.hasSuffix(".md"), let dash = name.lastIndex(of: "-"),
                  [ModelSpec.ovisocr2.id, correctedReader].contains(String(name[..<dash])) else { return nil }
            return Int(name[name.index(after: dash)...].dropLast(3))
        }).sorted()
    }

    /// Change dès qu'une page lue par l'IA ou corrigée à la main s'ajoute, se refait ou s'efface, sans en ouvrir une seule. Les
    /// traductions n'y comptent pas.
    static func stamp(documentId: String) throws -> String {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder.appendingPathComponent(documentId, isDirectory: true), includingPropertiesForKeys: [.contentModificationDateKey])
        } catch where DiagnosticFileError.isMissing(error) { return "" } // aucune page lue
        return try files.filter { file in [ModelSpec.ovisocr2.id, correctedReader].contains { file.lastPathComponent.hasPrefix($0 + "-") } }.map { file in
            "\(file.lastPathComponent) \(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)"
        }.sorted().joined(separator: "\n")
    }

    static func read(documentId: String, reader: String, page: Int) -> String? {
        if reader == ModelSpec.ovisocr2.id,
           let corrected = try? String(contentsOf: url(documentId: documentId, reader: correctedReader, page: page), encoding: .utf8) {
            return corrected
        }
        guard let text = try? String(contentsOf: url(documentId: documentId, reader: reader, page: page), encoding: .utf8) else { return nil }
        // Une traduction (français, anglais) n'est pas du japonais : jamais normalisée comme tel.
        return !AIPageFile.translationReaders.contains(reader) && OCRTargetLanguage.forDocument(documentId) == .japanese
            ? JapaneseOCRText.normalize(text) : text
    }

    /// Traduction d'une page pour le chat du livre (PLAN-CHAT-LIVRE-001 E4, revue Codex B5) : fichier absent = page
    /// pas traduite, silencieux ; toute autre erreur (permission, texte illisible) est signalée, sans chemin ni texte.
    static func readTranslation(documentId: String, language: String, page: Int) -> String? {
        do {
            return try String(contentsOf: url(documentId: documentId, reader: language, page: page), encoding: .utf8)
        } catch {
            if !DiagnosticFileError.isMissing(error) {
                Diagnostics.failure("chat_traduction_lecture", zone: .chat, error: error, documentId: documentId, once: true)
            }
            return nil
        }
    }

    /// Lecture OvisOCR2 d'une page pour l'extraction du livre (P-28 E1) : correction à la main en priorité, comme `read`.
    /// nil si la page n'a pas été lue (absence normale) ; toute autre erreur est levée, pour qu'un fichier illisible ne
    /// passe ni pour une page non lue ni pour un succès partiel (revue Codex P-28 E1, point 3).
    static func ovisReadForExport(documentId: String, page: Int) throws -> String? {
        do {
            return try String(contentsOf: url(documentId: documentId, reader: correctedReader, page: page), encoding: .utf8)
        } catch where DiagnosticFileError.isMissing(error) {}
        return try rawRead(documentId: documentId, reader: ModelSpec.ovisocr2.id, page: page)
    }

    /// Texte japonais à traduire : celui de `read` (correction d'abord), mais un fichier illisible est levé, pas pris pour absent.
    static func sourceForTranslation(documentId: String, page: Int) throws -> String? {
        hasCorrection(documentId: documentId, page: page) ? try ovisReadForExport(documentId: documentId, page: page)
            : try rawRead(documentId: documentId, reader: ModelSpec.ovisocr2.id, page: page)
    }

    /// Texte brut d'un lecteur pour la recherche des boucles (P-23) : jamais la correction à la main (contrairement à
    /// `read`), même normalisation. nil si le fichier n'existe pas (absence normale) ; toute autre erreur est levée,
    /// pour qu'une lecture illisible ne passe pas pour une page sans boucle (revue Codex B1).
    /// `language` : une recherche lit tout le livre dans la langue relevée à son départ, même si le réglage change entre-temps.
    static func rawRead(documentId: String, reader: String, page: Int, language: OCRTargetLanguage? = nil) throws -> String? {
        let text: String
        do {
            text = try String(contentsOf: url(documentId: documentId, reader: reader, page: page), encoding: .utf8)
        } catch where DiagnosticFileError.isMissing(error) {
            return nil
        }
        return !AIPageFile.translationReaders.contains(reader) && (language ?? .forDocument(documentId)) == .japanese
            ? JapaneseOCRText.normalize(text) : text
    }

    /// Pages dont un texte (lecture, traduction, correction) a été écrit depuis `date`, et nombre de textes où chercher une
    /// boucle dans tout le livre. Livre jamais lu : aucun.
    static func pagesWritten(since date: Date, documentId: String) throws -> (pages: Set<Int>, texts: Int) {
        let directory = folder.appendingPathComponent(documentId, isDirectory: true)
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        } catch where DiagnosticFileError.isMissing(error) {
            return ([], 0)
        }
        let pages = Set(try files.compactMap { file -> Int? in
            guard let page = file.deletingPathExtension().lastPathComponent.split(separator: "-").last.flatMap({ Int($0) }),
                  let written = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  written >= date else { return nil }
            return page
        })
        return (pages, LoopCheck.examinable(files: files.map(\.lastPathComponent), ocrReader: ModelSpec.ovisocr2.id,
                                            correctedReader: correctedReader, translations: AIPageFile.translationReaders))
    }

    static func write(_ text: String, documentId: String, reader: String, page: Int) throws {
        let target = url(documentId: documentId, reader: reader, page: page)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: target, atomically: true, encoding: .utf8)
        if reader == ModelSpec.ovisocr2.id, !hasCorrection(documentId: documentId, page: page) {
            // Page relue : ses traductions ne correspondent plus, quelle que soit leur langue. Sauf sous une correction à
            // la main : c'est elle qui est affichée et traduite, et elle n'a pas changé.
            removeTranslations(documentId: documentId, page: page)
        }
    }

    /// Le texte de la page a changé pendant que l'IA y travaillait : son résultat ne lui correspond plus, rien n'est écrit.
    struct SourceChanged: LocalizedError {
        var errorDescription: String? { String(localized: "La page a été modifiée entre-temps : ton texte est gardé.") }
    }

    /// Traduction de `japanese` (texte rendu par `read`). Refusée si ce texte n'est plus celui de la page, ou si elle boucle
    /// alors que celle qu'elle remplacerait ne boucle pas.
    static func writeTranslation(_ text: String, of japanese: String, documentId: String, language: String, page: Int) throws {
        guard read(documentId: documentId, reader: ModelSpec.ovisocr2.id, page: page) == japanese else { throw SourceChanged() }
        if RepetitionDetector.find(in: text) != nil, let old = read(documentId: documentId, reader: language, page: page),
           RepetitionDetector.find(in: old) == nil { throw TruncatedOutput() }
        try write(text, documentId: documentId, reader: language, page: page)
    }

    /// Une rotation change l'image donnée aux modèles : toutes les lectures et traductions de ces pages sont périmées.
    static func removePages(documentId: String, pages: Set<Int>) throws {
        guard !pages.isEmpty else { return }
        let directory = folder.appendingPathComponent(documentId, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let suffixes = pages.map { "-\($0).md" }
        // Les corrections de l'utilisateur ne se recalculent pas : elles restent, comme celles de l'OCR.
        for name in names where suffixes.contains(where: name.hasSuffix) && !name.hasPrefix(correctedReader + "-") {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Supprime toutes les traductions d'un document dans une langue (`fr` ou `en`), et seulement elles : les
    /// lectures des modèles et l'autre langue restent. Renvoie le nombre de pages supprimées.
    @discardableResult
    static func removeTranslation(documentId: String, reader: String) throws -> Int {
        guard AIPageFile.translationReaders.contains(reader) else { return 0 }
        let directory = folder.appendingPathComponent(documentId, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var removed = 0
        for name in names where AIPageFile.page(of: name, reader: reader) != nil {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            removed += 1
        }
        return removed
    }
}
