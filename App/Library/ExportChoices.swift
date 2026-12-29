// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore

/// Choix de la feuille « Exporter… », rangés par usage, avec ce que chaque fichier contient **et** ce qui n'y est pas.
extension DocumentExport.Format {
    enum Group: CaseIterable, Identifiable {
        case read, review, reimport
        var id: Self { self }
        var title: String {
            switch self {
            case .read: return String(localized: "Pour lire ailleurs")
            case .review: return String(localized: "Pour réviser ailleurs")
            case .reimport: return String(localized: "Pour le remettre dans Kyōkasho")
            }
        }
        var formats: [DocumentExport.Format] { DocumentExport.Format.allCases.filter { $0.group == self } }
    }

    private var group: Group {
        switch self {
        case .original, .annotated, .markdown, .images: return .read
        case .cards: return .review
        case .package: return .reimport
        }
    }

    /// Jamais « d'origine » : des pages ont pu être ajoutées ou retirées, et un CBZ est gardé en PDF.
    func title(for document: LibraryDocument) -> String {
        guard self == .original else { return title }
        return document.isComicArchive ? String(localized: "PDF créé depuis le CBZ") : String(localized: "PDF sans les annotations de Kyōkasho")
    }

    func detail(for document: LibraryDocument) -> String {
        switch self {
        case .original where document.isComicArchive: return String(localized: "Les pages actuelles, sans les notes, dessins et surlignages ajoutés dans Kyōkasho. Le fichier CBZ lui-même n'est pas gardé.")
        case .original: return String(localized: "Les pages actuelles, sans les notes, dessins et surlignages ajoutés dans Kyōkasho.")
        case .images: return String(localized: "Une image par page dans un fichier zip, avec surlignages et dessins. Seuls les repères des notes ancrées apparaissent, pas le texte des notes.")
        case .cards: return String(localized: "Les cartes créées depuis ce document, sans leur historique de révision.")
        case .annotated, .markdown, .package: return detail
        }
    }
}
