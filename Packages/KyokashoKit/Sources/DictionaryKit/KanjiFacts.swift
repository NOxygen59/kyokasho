// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Ce qu'une fiche de kanji dit en plus de ses lectures et de ses sens : traits, école, JLPT, fréquence. Les codes de classement
/// de KANJIDIC (four corner, De Roo, SKIP, numéros de livres…) ne servent pas à apprendre : ils ne sont pas montrés.
public enum KanjiFacts {
    public struct Fact: Equatable, Sendable {
        public let name: String, value: String
    }

    /// Dans l'ordre d'affichage ; le premier dictionnaire qui répond l'emporte.
    public static func useful(in stats: [[String: String]]) -> [Fact] {
        func value(_ keys: [String]) -> String? {
            for one in stats {
                for (key, value) in one.sorted(by: { $0.key < $1.key }) where keys.contains(key.lowercased()) && !value.isEmpty { return value }
            }
            return nil
        }
        return [
            value(["strokes", "stroke_count", "stroke count"]).map { Fact(name: String(localized: "Traits", bundle: .main), value: $0) },
            value(["grade"]).map { Fact(name: String(localized: "École", bundle: .main), value: school($0)) },
            // KANJIDIC garde l'ancien examen à quatre niveaux : « N3 » serait faux.
            value(["jlpt"]).map { Fact(name: "JLPT", value: Int($0) == nil ? $0 : String(localized: "ancien niveau \($0)", bundle: .main)) },
            value(["freq", "frequency"]).map { Fact(name: String(localized: "Fréquence", bundle: .main), value: Int($0) == nil ? $0 : String(localized: "\($0)ᵉ", bundle: .main)) },
        ].compactMap { $0 }
    }

    /// Classement scolaire japonais tel que KANJIDIC le note.
    private static func school(_ grade: String) -> String {
        switch Int(grade) {
        case let year? where (1...6).contains(year): return String(localized: "primaire, année \(year)", bundle: .main)
        case 8: return String(localized: "collège", bundle: .main)
        case 9, 10: return String(localized: "prénoms", bundle: .main)
        default: return grade
        }
    }
}
