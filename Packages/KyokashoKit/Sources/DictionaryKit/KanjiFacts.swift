// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Ce qu'une fiche de kanji dit en plus de ses lectures et de ses sens : traits, école, fréquence. Les codes de classement
/// de KANJIDIC (four corner, De Roo, SKIP, numéros de livres…) ne servent pas à apprendre : ils ne sont pas montrés. Le JLPT non
/// plus : KANJIDIC garde l'ancien examen à quatre niveaux.
enum KanjiFacts {
    /// « 11 traits · primaire, année 3 · 36ᵉ plus fréquent » ; le premier dictionnaire qui répond l'emporte.
    static func line(in stats: [[String: String]]) -> String {
        func value(_ keys: [String]) -> String? {
            for one in stats {
                for (key, value) in one.sorted(by: { $0.key < $1.key }) where keys.contains(key.lowercased()) && !value.isEmpty { return value }
            }
            return nil
        }
        return [
            value(["strokes", "stroke_count", "stroke count"]).flatMap(Int.init).map { $0 == 1 ? String(localized: "1 trait", bundle: .main) : String(localized: "\($0) traits", bundle: .main) },
            value(["grade"]).flatMap(school),
            value(["freq", "frequency"]).flatMap(Int.init).map { $0 == 1 ? String(localized: "le plus fréquent", bundle: .main) : String(localized: "\($0)ᵉ plus fréquent", bundle: .main) },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// Classement scolaire japonais tel que KANJIDIC le note.
    private static func school(_ grade: String) -> String? {
        switch Int(grade) {
        case let year? where (1...6).contains(year): return String(localized: "primaire, année \(year)", bundle: .main)
        case 8: return String(localized: "collège", bundle: .main)
        case 9, 10: return String(localized: "prénoms", bundle: .main)
        default: return nil
        }
    }
}
