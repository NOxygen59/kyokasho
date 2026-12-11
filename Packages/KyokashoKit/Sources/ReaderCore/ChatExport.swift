// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Export d'une conversation du chat en texte Markdown (PLAN-CHAT-LIVRE-001, avenant AV-CHAT-01) : lisible tel quel
/// dans Fichiers ou Notes, et collable ailleurs. Le texte des messages est recopié sans réécriture.
public enum ChatExport {
    public struct Turn: Sendable {
        public let fromUser: Bool
        public let text: String
        /// Le modèle n'a pas répondu : seuls l'état et les avis de l'app, rangés sous « Avis de l'app » (P-24).
        public let appNotice: Bool
        public init(fromUser: Bool, text: String, appNotice: Bool = false) {
            self.fromUser = fromUser
            self.text = text
            self.appNotice = appNotice
        }
    }

    public static func markdown(title: String, document: String?, date: Date, turns: [Turn]) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        var lines = ["# \(title)", ""]
        if let document, !document.isEmpty { lines.append("Document : \(document)  ") }
        lines += ["Exporté le \(formatter.string(from: date))", ""]
        for turn in turns where !turn.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines += ["## " + (turn.fromUser ? "Question" : turn.appNotice ? "Avis de l'app" : "Réponse"), "",
                      turn.appNotice && turn.text.hasPrefix(ChatThinking.noAnswerMark)
                          ? String(turn.text.dropFirst(ChatThinking.noAnswerMark.count)) : turn.text, ""]
        }
        return lines.joined(separator: "\n")
    }

    /// Nom de fichier sûr : sans séparateur de chemin ni caractère réservé, 60 caractères au plus.
    public static func fileName(title: String) -> String {
        let cleaned = title.map { "/\\:?*\"<>|\n\r".contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "Chat - \(String((cleaned.isEmpty ? "conversation" : cleaned).prefix(60))).md"
    }
}
