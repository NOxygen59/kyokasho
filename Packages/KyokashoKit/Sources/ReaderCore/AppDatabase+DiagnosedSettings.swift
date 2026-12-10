// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Réglages lus et écrits avec un repli visible (PLAN-DIAG-001 E3 tranche 4, sites 1 et 2 des cartes). Le chemin partagé
/// `storedValue` (qui rend `nil` aussi pour un JSON illisible, et sert à `readerDefaults()`) est inchangé.
extension AppDatabase {
    public typealias DiagnosticReport = (DiagnosticEvent) -> Void

    /// Même clé, même requête, même décodeur que `storedValue` ; `nil` **seulement** si la ligne manque. Une lecture SQL ou
    /// un décodage complet qui échoue lève.
    public func storedValueStrictly<T: Decodable>(_ type: T.Type, forKey key: String) throws -> T? {
        try writer.read { db in
            guard let json = try String.fetchOne(db, sql: "SELECT value FROM setting WHERE key = ?", arguments: [key]) else {
                return nil
            }
            return try JSONDecoder().decode(T.self, from: Data(json.utf8))
        }
    }

    /// Réglage enregistré, ou `defaultValue` : clé absente → silence ; lecture ou décodage en échec → `defaultValue` et une
    /// ligne (zone `zone`).
    public func loadSetting<T: Decodable>(_ type: T.Type, forKey key: String, default defaultValue: T, step: StaticString,
                                          zone: DiagnosticZone,
                                          report: DiagnosticReport = { DiagnosticCenter.shared.emit(.erreur, $0) }) -> T {
        do { return try storedValueStrictly(type, forKey: key) ?? defaultValue } catch {
            report(.fallback(step, zone: zone, error: error, ref: nil))
            return defaultValue
        }
    }

    /// Enregistre un réglage ; échec → rien n'est écrit (comme avant) et une ligne.
    public func saveSetting<T: Encodable>(_ value: T, forKey key: String, step: StaticString, zone: DiagnosticZone,
                                          report: DiagnosticReport = { DiagnosticCenter.shared.emit(.erreur, $0) }) {
        do { try setStoredValue(value, forKey: key) } catch { report(.fallback(step, zone: zone, error: error, ref: nil)) }
    }
}
