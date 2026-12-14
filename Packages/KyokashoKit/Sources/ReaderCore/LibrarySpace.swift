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

    /// Clés à réécrire, avec leur nouvelle valeur. Vide quand rien ne change : on peut l'appeler à chaque lancement, et une
    /// ancienne sauvegarde restaurée plus tard est reprise aussi. Un thème inconnu ou retiré n'est pas touché (l'app affiche
    /// alors son thème par défaut).
    public static func changes(_ value: (String) -> String?) -> [String: String] {
        var changes: [String: String] = [:]
        for key in ["theme.id"] + LibrarySpace.allCases.map(\.paletteKey) {
            if let old = value(key), let new = replacements[old] { changes[key] = new }
        }
        return changes
    }
}
