// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB

/// Paquet de cartes.
public struct Deck: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "deck"

    public var id: Int64?
    public var name: String
    public var createdAt: Date

    public init(id: Int64? = nil, name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// Modèle de carte : liste des champs + recto/verso (syntaxe `CardTemplate`) + CSS.
public struct NoteTemplate: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "noteTemplate"

    public var id: Int64?
    public var name: String
    public var fieldNames: [String]
    public var front: String
    public var back: String
    public var css: String
    public var modifiedAt: Date

    public init(id: Int64? = nil, name: String, fieldNames: [String], front: String, back: String, css: String,
                modifiedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.fieldNames = fieldNames
        self.front = front
        self.back = back
        self.css = css
        self.modifiedAt = modifiedAt
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }

    /// Erreur de syntaxe éventuelle (affichée dans l'éditeur).
    public var validationError: String? {
        do {
            _ = try CardTemplate(front)
            _ = try CardTemplate(back)
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// Recto et verso rendus. Un template invalide est affiché tel quel (pas de plantage). `voiced` : le mot avec son trait d'intonation ; au
    /// dos seulement, il prend la place de `{{furigana:Furigana}}` et du numéro d'accent du modèle d'origine. Les champs restent les mêmes
    /// pour les conditions, le recto repris au dos et les autres filtres.
    public func render(_ fields: [String: String], voiced: String? = nil) -> (front: String, back: String) {
        let front = (try? CardTemplate(self.front))?.render(fields) ?? self.front
        // Un caractère de contrôle dans le nom : aucun champ d'un modèle ne peut s'appeler pareil.
        func back(_ source: String) -> String {
            (try? CardTemplate(source))?.render(fields, extra: ["FrontSide": front, "\u{1}trait": voiced ?? ""]) ?? self.back
        }
        guard let voiced else { return (front, back(self.back)) }
        let source = self.back.replacingOccurrences(of: "{{furigana:Furigana}}", with: "{{\u{1}trait}}")
        // Le numéro ne part que si le trait se voit. Deux accents : les numéros restent, le trait ne montre que le premier.
        let bare = back(source.replacingOccurrences(of: "<span class=\"pitch\">{{Accent}}</span>", with: ""))
        return (front, fields["Accent"]?.contains(" ") != true && bare.contains(voiced) ? bare : back(source))
    }
}

/// État de mémoire d'une carte (algorithme FSRS).
public enum MemoryState: Int, Codable, Sendable, CaseIterable {
    case new = 0, learning = 1, review = 2, relearning = 3

    public var label: String {
        switch self {
        case .new: return String(localized: "Nouvelle", bundle: .main)
        case .learning: return String(localized: "En apprentissage", bundle: .main)
        case .review: return String(localized: "À réviser", bundle: .main)
        case .relearning: return String(localized: "Réapprentissage", bundle: .main)
        }
    }
}

/// Réponse à une révision.
public enum Grade: Int, Codable, Sendable, CaseIterable, Identifiable {
    case again = 1, hard = 2, good = 3, easy = 4

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .again: return String(localized: "À revoir", bundle: .main)
        case .hard: return String(localized: "Difficile", bundle: .main)
        case .good: return String(localized: "Bien", bundle: .main)
        case .easy: return String(localized: "Facile", bundle: .main)
        }
    }
}

/// Une carte : champs (HTML) + planification FSRS + d'où elle vient.
public struct StudyCard: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "card"

    public var id: Int64?
    public var deckId: Int64
    public var templateId: Int64
    /// Identifiant stable (Anki `guid`) : réexporter met à jour les mêmes notes.
    public var guid: String
    /// Clé anti-doublon : « mot|lecture ».
    public var key: String
    public var fields: [String: String]
    public var tags: [String]
    public var sourceDocumentId: String?
    public var sourcePage: Int?
    public var createdAt: Date
    public var modifiedAt: Date
    public var suspended: Bool

    // FSRS
    public var due: Date
    public var stability: Double
    public var difficulty: Double
    public var elapsedDays: Double
    public var scheduledDays: Double
    public var learningSteps: Int
    public var reps: Int
    public var lapses: Int
    public var state: MemoryState
    public var lastReview: Date?

    public init(id: Int64? = nil, deckId: Int64, templateId: Int64, key: String, fields: [String: String],
                tags: [String] = [], sourceDocumentId: String? = nil, sourcePage: Int? = nil, now: Date = Date()) {
        self.id = id
        self.deckId = deckId
        self.templateId = templateId
        self.guid = AnkiGUID.make(key + "|" + UUID().uuidString)
        self.key = key
        self.fields = fields
        self.tags = tags
        self.sourceDocumentId = sourceDocumentId
        self.sourcePage = sourcePage
        self.createdAt = now
        self.modifiedAt = now
        self.suspended = false
        self.due = now
        self.stability = 0
        self.difficulty = 0
        self.elapsedDays = 0
        self.scheduledDays = 0
        self.learningSteps = 0
        self.reps = 0
        self.lapses = 0
        self.state = .new
        self.lastReview = nil
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }

    public static func key(expression: String, reading: String) -> String { expression + "|" + reading }

    /// Le sens propre à une liste a sa carte : 白 « intestin de porc grillé » n'est pas la carte de « blanc ».
    public static func key(expression: String, reading: String, ownSense: String) -> String { key(expression: expression, reading: reading) + senseMark + ownSense }
    private static let senseMark = "|sens:"
    /// La fin de la clé qui porte ce sens, vide pour une carte ordinaire.
    var senseSuffix: String { key.range(of: Self.senseMark).map { String(key[$0.lowerBound...]) } ?? "" }

    /// Clé d'une carte modifiée à la main : celle des champs « Mot » et « Lecture » (texte sans HTML), comme à la
    /// création ; `nil` si le mot est vide (gabarit sans champ « Mot » : la clé ne change pas).
    public static func editedKey(fields: [String: String]) -> String? {
        let plain = { (name: String) in CardTemplate.stripHTML(fields[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let word = plain("Mot")
        guard !word.isEmpty else { return nil }
        return key(expression: word, reading: plain("Lecture"))
    }

    /// Premier champ non vide (titre de la carte dans les listes).
    public func title(fieldNames: [String]) -> String {
        for name in fieldNames {
            let v = CardTemplate.stripHTML(fields[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { return v }
        }
        return key.components(separatedBy: "|").first ?? key
    }

    /// Quand la carte reviendra, en jours du calendrier (« demain » dès minuit passé).
    public enum NextReview: Equatable, Sendable { case suspended, nextSession, now, today, tomorrow, later(Date) }

    public func nextReview(now: Date = Date(), calendar: Calendar = .current) -> NextReview {
        if suspended { return .suspended }
        if state == .new { return .nextSession }
        if due <= now { return .now }
        if calendar.isDate(due, inSameDayAs: now) { return .today }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(due, inSameDayAs: tomorrow) { return .tomorrow }
        return .later(due)
    }
}

/// Historique des révisions (une ligne par réponse).
public struct ReviewEntry: Codable, Identifiable, Hashable, Sendable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "reviewLog"

    public var id: Int64?
    public var cardId: Int64
    public var grade: Grade
    /// État avant la réponse.
    public var state: MemoryState
    public var reviewedAt: Date
    public var elapsedDays: Double
    public var scheduledDays: Double
    public var stability: Double
    public var difficulty: Double
    /// Temps passé sur la carte (secondes).
    public var duration: Double

    public init(id: Int64? = nil, cardId: Int64, grade: Grade, state: MemoryState, reviewedAt: Date,
                elapsedDays: Double, scheduledDays: Double, stability: Double, difficulty: Double, duration: Double) {
        self.id = id
        self.cardId = cardId
        self.grade = grade
        self.state = state
        self.reviewedAt = reviewedAt
        self.elapsedDays = elapsedDays
        self.scheduledDays = scheduledDays
        self.stability = stability
        self.difficulty = difficulty
        self.duration = duration
    }

    public mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

/// `guid` au format d'Anki (base 91 des 8 premiers octets d'un hachage).
enum AnkiGUID {
    static let table = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&()*+,-./:;<=>?@[]^_`{|}~")

    static func make(_ s: String) -> String {
        // FNV-1a 64 bits : stable, rapide, sans dépendance.
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        var out: [Character] = []
        repeat {
            out.append(table[Int(h % UInt64(table.count))])
            h /= UInt64(table.count)
        } while h > 0
        return String(out.reversed())
    }
}
