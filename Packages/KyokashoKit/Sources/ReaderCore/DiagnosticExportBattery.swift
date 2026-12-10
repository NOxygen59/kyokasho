// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Projection dédiée au partage : le parseur tolérant du résumé Batterie n'est jamais utilisé ici.
public enum DiagnosticExportReport {
    public static func render(_ capture: DiagnosticExportCapture, state: DiagnosticExportState) throws -> DiagnosticExportPayload {
        let battery = BatteryProjection()
        return try DiagnosticExport.render(capture, state: state, energyBudget: DiagnosticFiles.energyRotationBytes,
                                           batteryHeader: BatteryProjection.columns, battery: battery.project)
    }
}

private struct BatteryProjection {
    static let columns = "date,batterie,en_charge,chaleur,economie,luminosite,cpu_s,memoire_mo,activite,cpu_pct,ecran,teinte"
    private static let legacyHeader = EnergyLog.header.split(separator: ",").prefix(EnergyLog.legacyColumnCount).joined(separator: ",")
    private enum Tone: String { case normal, cream, dim, dark, sepiaNight }
    private enum Activity: String { case lecture, bibliotheque, analyse, ia, ia_et_analyse, autre }
    private let dates = ISO8601DateFormatter()
    private let posix = Locale(identifier: "en_US_POSIX")

    func project(_ line: String) -> DiagnosticExportRow {
        if line == EnergyLog.header || line == Self.legacyHeader { return .header }
        let c = line.split(separator: ",", omittingEmptySubsequences: false)
        guard c.count == EnergyLog.legacyColumnCount || c.count == EnergyLog.columnCount,
              let date = dates.date(from: String(c[0])), dates.string(from: date) == String(c[0]),
              let charge = Self.flag(c[2]), let economy = Self.flag(c[4]),
              let thermal = Int(c[3]), (0...3).contains(thermal), String(thermal) == String(c[3]),
              let brightness = decimal(c[5], maximum: 1, digits: 2), let cpu = decimal(c[6], digits: 2),
              let memory = decimal(c[7], digits: 0) else { return .omitted }
        let level: String
        if c[1].isEmpty || c[1] == "-1" { level = "" }
        else if let value = decimal(c[1], maximum: 1, digits: 3) { level = value }
        else { return .omitted }
        let activity: Activity
        switch c[8] {
        case "Lecture": activity = .lecture
        case "Bibliothèque ou réglages": activity = .bibliotheque
        case "Analyse du document": activity = .analyse
        case let value where value.hasPrefix("IA : "):
            activity = value.hasSuffix(" · Analyse du document") ? .ia_et_analyse : .ia
        default: activity = .autre
        }
        var usage = "", screen = "", tone = ""
        var partial = activity == .autre
        if c.count == EnergyLog.columnCount {
            if !c[9].isEmpty {
                if let value = decimal(c[9], digits: 1) { usage = value } else { partial = true }
            }
            if let kind = EnergyScreen(rawValue: String(c[10])) { screen = kind.rawValue } else { partial = true }
            if c[11] != Substring(EnergyLog.thermalToken(thermal)) { partial = true }
            if !c[12].isEmpty {
                if let kind = Tone(rawValue: String(c[12])) { tone = kind.rawValue } else { partial = true }
            }
            // Ces colonnes ne font partie d'aucune sortie. Ne jamais recopier même une valeur officielle.
            // D-2 : `version_app` (c[16]) est toujours remplie et déjà donnée dans `[etat]` ; son retrait n'omet rien.
            // Seules `ia_chargees`, `taches_ia` et `document` (c[13...15]) signalent une ligne partielle.
            if c[13...15].contains(where: { !$0.isEmpty }) { partial = true }
        }
        let row = [dates.string(from: date), level, charge, String(thermal), economy, brightness, cpu, memory,
                   activity.rawValue, usage, screen, tone].joined(separator: ",")
        return .line(row, partial: partial)
    }

    private static func flag(_ token: Substring) -> String? {
        switch token { case "0": return "0"; case "1": return "1"; default: return nil }
    }

    private func decimal(_ token: Substring, maximum: Double = Double(Int32.max), digits: Int) -> String? {
        guard !token.isEmpty, token.utf8.count <= 20 else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let value = Double(token), value.isFinite, value <= maximum else { return nil }
        return String(format: "%.*f", locale: posix, digits, value)
    }
}
