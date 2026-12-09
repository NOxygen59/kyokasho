// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

extension ModelStore {
    /// Même catalogue et mêmes fichiers attendus que l'inventaire des réglages. Aucune ouverture du moteur et
    /// aucun signal de diagnostic pendant cette lecture ; la fiche importée illisible invalide le total importé.
    public func diagnosticModelCounts() -> DiagnosticExportState.ModelCounts {
        typealias Category = DiagnosticExportState.ModelCategory
        let chat: ModelSpec = .qwen35chat4b
        let catalog: [(ModelSpec, Category)] = [(chat, .chat), (.degan, .enhancement)]
            + ModelSpec.layoutModels.map { ($0, .layout) }
            + ModelSpec.all.filter { $0.id != chat.id }.map { ($0, .ocr) }
        let official = catalog.map { spec, category in
            (id: spec.id, category: category, installed: diagnosticInstallation(spec))
        }
        let imported = LocalModels.installedReport(in: root, filter: DiagnosticOnceFilter(), report: { _ in })
        return .init(official: official, importedIDs: imported.unreadable ? nil : imported.infos.map(\.id))
    }

    /// `fileExists` confondrait absence et refus d'accès. Ne renvoyer `false` que pour une absence constatée.
    private func diagnosticInstallation(_ spec: ModelSpec) -> Bool? {
        var missing = false
        for file in spec.files {
            do {
                let properties = try url(spec, file.name).resourceValues(forKeys: [.isRegularFileKey])
                guard properties.isRegularFile == true else { return nil }
            } catch {
                guard DiagnosticFileError.isMissing(error) else { return nil }
                missing = true
            }
        }
        return !missing
    }
}
