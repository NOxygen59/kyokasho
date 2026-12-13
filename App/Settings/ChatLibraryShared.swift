// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GLMOCRKit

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
}

extension ChatConversation {
    var shownTitle: String { title == Self.untitled ? String(localized: "Nouveau chat") : title }
}
