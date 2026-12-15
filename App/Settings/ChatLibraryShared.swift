// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import OCRKit

extension ChatLibrary {
    /// La copie unique des conversations, pour tous les écrans de l'app. Règle diagnostic : une lecture ou une écriture
    /// ratée est signalée, sans titre, texte ni nom de fichier.
    static let shared = ChatLibrary(
        folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kyokasho/Chats")) { operation, error, key in
        switch operation {
        case .read: Diagnostics.failure("chat_conversations_lecture", zone: .chat, error: error, documentId: key.documentId)
        case .write: Diagnostics.failure("chat_conversations_ecriture", zone: .chat, error: error, documentId: key.documentId)
        }
    }

    /// Modèle d'une conversation de livre qui n'en retient pas : Qwen3-VL s'il est installé.
    static var defaultModelID: String {
        ModelDownloads.shared.installed.contains(ModelSpec.qwen3vl4b.id) ? ModelSpec.qwen3vl4b.id : ModelSpec.qwen35chat4b.id
    }

    static var waitForAnswer: String { String(localized: "Attends la fin de la réponse.") }

    /// Supprime des conversations ; rend la raison de l'échec : rien n'a alors été supprimé.
    /// Règle diagnostic : succès = fichier réécrit sans elles.
    func erase(_ ids: Set<UUID>, in key: Key, modelID: String) -> String? {
        let journey = DiagnosticJourney(.chat, "chat_suppression", ref: key.documentId.map { DiagnosticCenter.shared.ref($0) })
        do {
            let removed = try delete(ids, in: key, modelID: modelID)
            _ = journey.succeed("chat_suppression", counts: [DiagnosticCount("conversations", removed)])
            return nil
        } catch {
            _ = journey.fail("chat_suppression_ecriture", error)
            return String(localized: "Suppression impossible : \(error.localizedDescription)")
        }
    }
}

extension ChatConversation {
    var shownTitle: String { title == Self.untitled ? String(localized: "Nouveau chat") : title }
}
