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
        let catalog: [(ModelSpec, Category)] = [(chat, .chat)]
            + ModelSpec.layoutModels.map { ($0, .layout) }
            + ModelSpec.all.filter { $0.id != chat.id }.map { ($0, [ModelSpec.hymt3.id, ModelSpec.gemma4e4bheretic.id].contains($0.id) ? .chat : .ocr) }
        let official = catalog.map { spec, category in
            (id: spec.id, category: category, installed: diagnosticInstallation(spec))
        }
        return .init(official: official, importedIDs: diagnosticImportedIDs())
    }

    /// Plafond d'une fiche `local.json` : quelques centaines d'octets en pratique (`LocalModels.Info`).
    public static let diagnosticInfoByteLimit = 64 * 1024

    /// Même sens que `LocalModels.installedReport` (fiche absente : ignorée ; autre identifiant : masqué), mais bornée
    /// pour l'export (revue R2 Codex E5B, B1, passages 1 et 2) : tout est ouvert depuis le descripteur de `Models`, sans
    /// suivre de lien à aucun niveau ; dossier ou fiche non ordinaires, fiche hors plafond, lecture ou décodage ratés,
    /// annulation → `nil` (« inconnu »), jamais une lecture entière ni un blocage du partage. Parcours incrémental.
    private func diagnosticImportedIDs() -> [String]? {
        let base = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard base >= 0 else { return errno == ENOENT ? [] : nil }
        guard let stream = fdopendir(base) else { close(base); return nil }
        defer { closedir(stream) }   // ferme aussi `base`
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let limit = Self.diagnosticInfoByteLimit
        var ids: [String] = []
        while true {
            guard !Task.isCancelled else { return nil }
            errno = 0
            guard let entry = readdir(stream) else { return errno == 0 ? ids : nil }
            var record = entry.pointee
            let name = withUnsafeBytes(of: &record.d_name) {
                String(decoding: $0.prefix(Int(record.d_namlen)), as: UTF8.self)
            }
            guard name.hasPrefix(LocalModels.prefix) else { continue }
            let folder = openat(base, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard folder >= 0 else { return nil }
            defer { close(folder) }
            let fd = openat(folder, LocalModels.infoFile, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { continue }
                return nil
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            // Lien physique refusé (passage 3) : une autre entrée du même fichier pourrait être hors de `Models`.
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= limit,
                  let data = try? handle.read(upToCount: limit + 1), data.count <= limit,
                  let decoded = try? decoder.decode(LocalModels.Info.self, from: data) else { return nil }
            if decoded.id == name { ids.append(decoded.id) }
        }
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
