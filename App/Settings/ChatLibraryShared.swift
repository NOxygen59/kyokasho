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
        case .readFolders: Diagnostics.failure("chat_dossiers_lecture", zone: .chat, error: error, documentId: nil)
        }
    }

    /// Modèle d'une conversation de livre qui n'en retient pas.
    static var defaultModelID: String { ModelSpec.qwen35chat4b.id }

    static var waitForAnswer: String { String(localized: "Attends la fin de la réponse.") }

    /// Crée, renomme ou supprime un dossier de chats ; rend la raison de l'échec : rien n'a alors changé.
    func editFolders(_ edit: () throws -> Void) -> String? {
        let journey = DiagnosticJourney(.chat, "chat_dossier")
        do {
            try edit()
            _ = journey.succeed("chat_dossier")
            return nil
        } catch {
            _ = journey.fail("chat_dossier_ecriture", error)
            return String(localized: "Dossier pas enregistré : \(error.localizedDescription)")
        }
    }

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

/// Ce qui suit un document renommé : ses conversations, son manuel dans « Ma base ». Porte sans type de `GLMOCRKit` : `PageShift` est aussi compilé par ses tests, sans ce module.
@MainActor enum BookChats {
    static func move(from oldId: String, to newId: String) {
        ChatLibrary.shared.move(from: oldId, to: newId, modelID: ChatLibrary.defaultModelID)
        StudyLibrary.shared.move(from: oldId, to: newId)
    }
}

extension ChatConversation {
    var shownTitle: String { title == Self.untitled ? String(localized: "Nouveau chat") : title }
}
