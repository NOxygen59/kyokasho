// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Qwen3-VL 4B, retiré de l'app (décision de NOxygen59 du 17/12/2026) : plus aucun code ne le charge. Ses conversations
/// continuent avec Qwen3.5 sans être réécrites, et son dossier est effacé au lancement.
public enum RetiredModel {
    public static let id = "qwen3vl4b"

    /// Modèle à employer pour un identifiant enregistré autrefois.
    public static func current(_ saved: String) -> String { saved == id ? ModelSpec.qwen35chat4b.id : saved }

    /// Efface son dossier, même incomplet, et rien d'autre. - Returns: `false` s'il n'y avait rien à effacer.
    public static func remove(from store: ModelStore = .shared) throws -> Bool {
        do {
            try FileManager.default.removeItem(at: store.root.appendingPathComponent(id, isDirectory: true))
            return true
        } catch CocoaError.fileNoSuchFile { return false }
    }
}
