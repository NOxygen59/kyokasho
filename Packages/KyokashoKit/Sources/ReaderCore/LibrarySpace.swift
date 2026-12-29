// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

public enum LibrarySpace: String, CaseIterable, Hashable, Sendable {
    case study, manga

    public static let storageKey = "library.space"

    public var paletteKey: String { "appearance.ipadLibrary.palette." + rawValue }

    public init(document: LibraryDocument) {
        self = document.isInMangaSpace ? .manga : .study
    }

    public static func paletteID(_ id: String?, available: Set<String>) -> String? {
        guard let id, available.contains(id) else { return nil }
        return id
    }

    public static func effectivePaletteID(general: String, overrides: [Self: String],
                                          library: Self, document: Self?, available: Set<String>,
                                          enabled: Bool) -> String {
        guard enabled else { return general }
        return paletteID(overrides[document ?? library], available: available) ?? general
    }
}

/// Thèmes remplacés le 14/12/2026 : un choix déjà enregistré devient le nouveau thème.
public enum ThemeMigration {
    public static let replacements = [
        "atelier": "chrome",
        "papier": "koi",
        "sepia": "estampe",
        "brutal": "corbeau",
        "synthwave": "overdrive",
        "terre": "aquarelle",
        "washi": "herbier",
        "architecte": "tokyo",
        "encre": "blason",
        "sakura": "rose",
        "sable": "vermillon",
        "lagon": "azur",
        "kokuban": "sceau",
    ]

    /// Clés à réécrire, avec leur nouvelle valeur ; `nil` : clé à retirer. Vide quand rien ne change : on peut l'appeler à
    /// chaque lancement, et une ancienne sauvegarde restaurée plus tard est reprise aussi.
    ///
    /// `spaces` (iPad) : l'espace principal n'a plus son propre thème. S'il en avait un, il devient celui de toute l'app ;
    /// le manga, qui suivait l'ancien thème général, garde alors ce thème comme choix à lui. `available` : thèmes connus ;
    /// un thème retiré n'est pas touché (l'app affiche son thème par défaut).
    public static func changes(available: Set<String>, spaces: Bool, _ value: (String) -> String?) -> [String: String?] {
        let general = "theme.id", study = LibrarySpace.study.paletteKey, manga = LibrarySpace.manga.paletteKey
        var changes: [String: String?] = [:]
        func current(_ key: String) -> String? { changes[key] ?? value(key) }
        for key in [general, study, manga] {
            if let old = value(key), let new = replacements[old] { changes[key] = new }
        }
        guard spaces, let main = current(study) else { return changes }
        if available.contains(main), main != current(general) {
            let kept = LibrarySpace.paletteID(current(manga), available: available)
            // Jamais choisi : l'ancien thème par défaut était Atelier.
            if kept == nil {
                let before: String? = current(general)
                changes[manga] = before ?? "chrome"
            }
            changes[general] = main
        }
        changes[study] = .some(nil)
        return changes
    }
}
