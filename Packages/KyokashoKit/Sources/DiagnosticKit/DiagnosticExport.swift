// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Seules des données reconstruites par la projection E5 peuvent devenir un fichier de partage.
public struct DiagnosticExportPayload: Sendable {
    public let bytes: Data
    let generation: DiagnosticExportGeneration
    fileprivate init(_ bytes: Data, generation: DiagnosticExportGeneration) {
        self.bytes = bytes
        self.generation = generation
    }
}

/// Agrégats non personnels ; `nil` signifie inconnu et n'est jamais transformé en zéro.
public struct DiagnosticExportState: Sendable {
    public enum ModelCategory: String, CaseIterable, Sendable {
        case ocr = "ocr_officiel", chat = "chat_officiel", layout = "mise_en_page", enhancement = "amelioration", imported = "importes"
    }

    public struct ModelCounts: Sendable {
        private let counts: [ModelCategory: Int]
        public subscript(category: ModelCategory) -> Int? { counts[category] }

        /// Les identifiants servent seulement à dédupliquer ; la première catégorie officielle l'emporte.
        /// Un état inconnu affecte sa catégorie, et un inventaire importé incomplet n'atteste pas un total.
        public init(official: [(id: String, category: ModelCategory, installed: Bool?)], importedIDs: [String]?) {
            var values = Dictionary(uniqueKeysWithValues: ModelCategory.allCases.map { ($0, 0) })
            var seen = Set<String>()
            var unknown = Set<ModelCategory>()
            for item in official where item.category != .imported && seen.insert(item.id).inserted {
                switch item.installed {
                case true?: values[item.category, default: 0] += 1
                case false?: break
                case nil: unknown.insert(item.category)
                }
            }
            for category in unknown { values[category] = nil }
            values[.imported] = importedIDs.map { Set($0).subtracting(seen).count }
            counts = values
        }
    }

    let version, build: String?
    let documents, notes, cards: Int?
    let freeBytes: Int64?
    let models: ModelCounts

    public init(version: String?, build: String?, documents: Int?, notes: Int?, cards: Int?, freeBytes: Int64?, models: ModelCounts) {
        self.version = version
        self.build = build
        self.documents = documents
        self.notes = notes
        self.cards = cards
        self.freeBytes = freeBytes
        self.models = models
    }

    fileprivate var text: String {
        func count<T: BinaryInteger>(_ value: T?) -> String { value.flatMap { $0 >= 0 ? String($0) : nil } ?? "inconnu" }
        func bundleNumber(_ value: String?) -> String {
            guard let value, value.utf8.count <= 32 else { return "inconnu" }
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } })
            else { return "inconnu" }
            return value
        }
        let fields = ["version=\(bundleNumber(version))", "build=\(bundleNumber(build))",
                      "documents_total_corbeille_incluse=\(count(documents))", "notes_total=\(count(notes))",
                      "cartes_total_suspendues_incluses=\(count(cards))", "octets_libres=\(count(freeBytes))"]
            + ModelCategory.allCases.map { "modeles_\($0.rawValue)=\(count(models[$0]))" }
        return fields.joined(separator: "\n") + "\n"
    }
}

package enum DiagnosticExportRow {
    case omitted, header
    case line(String, partial: Bool = false)
}

/// Enveloppe UTF-8 v1. La projection et la construction se font en dehors de la file disque des écrivains.
package enum DiagnosticExport {
    package static func render(_ capture: DiagnosticExportCapture, state: DiagnosticExportState, energyBudget: Int,
                               batteryHeader: String, battery: (String) -> DiagnosticExportRow) throws -> DiagnosticExportPayload {
        try render(capture, state: state, journalBudget: DiagnosticJournalPolicy.rotationBytes,
                   energyBudget: energyBudget, batteryHeader: batteryHeader, battery: battery)
    }

    // Les budgets sont ceux des actifs, pas un nombre de lignes ; chaque section garde sa place même si une autre déborde.
    static func render(_ capture: DiagnosticExportCapture, state: DiagnosticExportState, journalBudget: Int,
                       energyBudget: Int, batteryHeader: String, battery: (String) -> DiagnosticExportRow) throws -> DiagnosticExportPayload {
        let journal = DiagnosticExportJournal()
        var bytes = Data(("KYOKASHO-DIAGNOSTIC 1\n[etat]\n" + state.text).utf8)
        let remaining = journalBudget - bytes.count
        guard remaining >= 0 else { throw ExportError.budget }
        bytes += try section("journal_actuel", capture.current, budget: remaining, project: journal.project)
        bytes += try section("journal_precedent", capture.previous, budget: journalBudget, project: journal.project)
        bytes += try section("batterie", capture.battery, budget: energyBudget, header: batteryHeader, project: battery)
        return DiagnosticExportPayload(bytes, generation: capture.generation)
    }

    enum ExportError: Error { case budget }

    private static func section(_ name: String, _ source: DiagnosticJournalCapture.Section, budget: Int,
                                header: String? = nil, project: (String) -> DiagnosticExportRow) throws -> Data {
        try Task.checkCancellation()
        let bytes = source.bytes
        var start = bytes.startIndex
        if source.offset > 0 { start = bytes.firstIndex(of: 10).map { $0 + 1 } ?? bytes.endIndex }
        let end = bytes.lastIndex(of: 10).map { max(start, $0 + 1) } ?? start
        let inputTruncated = source.status == .truncated || end < bytes.endIndex
        var outputTruncated = false
        var omitted = 0, partial = 0, written = 0
        var rows = Data()
        let heading = "[\(name)]\n"
        let columns = header.map { $0 + "\n" } ?? ""
        // Réserve par section : en-tête, colonnes fixes, compteurs décimaux même au pire cas, et états.
        let capacity = budget - heading.utf8.count - columns.utf8.count - 160
        guard capacity >= 0 else { throw ExportError.budget }
        while start < end {
            try Task.checkCancellation()
            guard let lf = bytes[start..<end].firstIndex(of: 10) else { break }
            let last = lf > start && bytes[lf - 1] == 13 ? lf - 1 : lf
            let lineBytes = bytes[start..<last]
            defer { start = lf + 1 }
            // Un événement démesuré ne reçoit pas un aperçu dont les champs pourraient sembler complets.
            guard lineBytes.count <= 4096, let text = String(bytes: lineBytes, encoding: .utf8) else { omitted += 1; continue }
            switch project(text) {
            case .header: break
            case .omitted: omitted += 1
            case .line(let text, let isPartial):
                let length = text.utf8.count + 1
                if !outputTruncated, length <= capacity - rows.count {
                    rows.append(contentsOf: text.utf8)
                    rows.append(10)
                    written += 1
                    if isPartial { partial += 1 }
                } else {
                    omitted += 1
                    outputTruncated = true
                }
            }
        }
        let status: String
        if inputTruncated || outputTruncated { status = "tronque" }
        else {
            switch source.status {
            case .absent: status = "absent"
            case .blocked, .unreadable: status = "illisible"
            case .empty: status = "vide"
            case .available: status = written > 0 ? "pret" : (omitted > 0 ? "illisible" : "vide")
            case .truncated: status = "tronque"
            }
        }
        let info = "statut=\(status)\nentree_tronquee=\(inputTruncated ? 1 : 0)\nsortie_tronquee=\(outputTruncated ? 1 : 0)\n"
            + "lignes_omises=\(omitted)\nlignes_partielles=\(partial)\n"
        let data = Data((heading + info + columns).utf8) + rows
        guard data.count <= budget else { throw ExportError.budget }
        return data
    }
}
