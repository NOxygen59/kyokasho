// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Réflexion d'un modèle qui « pense avant de répondre » (Qwen3.5, réglage « Réflexion avant de répondre ») séparée
/// de sa réponse (P-24, demande de NOxygen59 du 12/12/2026). Le gabarit de Qwen3.5 ouvre `<think>` dans l'invite : la
/// sortie commence par la réflexion, puis `</think>`, puis la réponse. Le texte enregistré n'est jamais réécrit.
public enum ChatThinking {
    public struct Parts: Equatable, Sendable {
        /// Réflexion, `nil` s'il n'y en a pas (ou si elle est vide).
        public let thinking: String?
        public let answer: String
        /// `false` tant que la réflexion s'écrit encore (pas encore de `</think>`).
        public let thinkingDone: Bool
    }

    /// - Parameter thinkingStarted: le modèle réfléchit avant de répondre (réglage actif) ; sans `</think>`, tout le
    ///   texte est alors de la réflexion en cours. Sinon, un texte sans balise est une réponse ordinaire.
    public static func split(_ text: String, thinkingStarted: Bool) -> Parts {
        var body = Substring(text)
        var started = thinkingStarted
        if let open = body.range(of: "<think>"), body[..<open.lowerBound].allSatisfy(\.isWhitespace) {
            body = body[open.upperBound...]
            started = true
        }
        if let close = body.range(of: "</think>") {
            let thinking = body[..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            return Parts(thinking: thinking.isEmpty ? nil : thinking,
                         answer: body[close.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines), thinkingDone: true)
        }
        guard started else { return Parts(thinking: nil, answer: text, thinkingDone: true) }
        let thinking = body.trimmingCharacters(in: .whitespacesAndNewlines)
        return Parts(thinking: thinking.isEmpty ? nil : thinking, answer: "", thinkingDone: false)
    }
}
