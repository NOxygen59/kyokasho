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
        return .init(official: official, importedIDs: diagnosticImportedIDs())
    }

    /// Plafond d'une fiche `local.json` : quelques centaines d'octets en pratique (`LocalModels.Info`).
    public static let diagnosticInfoByteLimit = 64 * 1024

    /// Même sens que `LocalModels.installedReport` (fiche absente : ignorée ; autre identifiant : masqué), mais bornée
    /// pour l'export (revue R2 Codex E5B, B1) : dossier ou fiche non ordinaires, lien, fiche hors plafond, lecture ou
    /// décodage ratés, annulation → `nil` (« inconnu »), jamais une lecture entière ni un blocage du partage.
    private func diagnosticImportedIDs() -> [String]? {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: root.path) } catch {
            return DiagnosticFileError.isMissing(error) ? [] : nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let limit = Self.diagnosticInfoByteLimit
        var ids: [String] = []
        for name in names where name.hasPrefix(LocalModels.prefix) {
            guard !Task.isCancelled else { return nil }
            let folder = root.appendingPathComponent(name, isDirectory: true)
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            let fd = open(folder.appendingPathComponent(LocalModels.infoFile).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { continue }
                return nil
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
                  let data = try? handle.read(upToCount: limit + 1), data.count <= limit,
                  let decoded = try? decoder.decode(LocalModels.Info.self, from: data) else { return nil }
            if decoded.id == name { ids.append(decoded.id) }
        }
        return ids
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
