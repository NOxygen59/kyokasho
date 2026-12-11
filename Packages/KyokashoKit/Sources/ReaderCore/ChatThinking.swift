// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Réflexion d'un modèle qui « pense avant de répondre » (Qwen3.5, réglage « Réflexion avant de répondre ») séparée
/// de sa réponse (P-24, demande de NOxygen59 du 12/12/2026). Le gabarit de Qwen3.5 ouvre `<think>` dans l'invite : sa
/// sortie commence par la réflexion, puis `</think>`, puis la réponse. L'app écrit donc elle-même `<think>` devant
/// cette sortie, et `</think>` si la réflexion s'arrête avant (arrêt, longueur maximale) : chaque message dit seul ce
/// qu'il contient, quel que soit le réglage du moment (revue Codex 1 et 2). Un message sans `<think>` en tête est une
/// réponse ordinaire, même s'il cite `</think>` (revue Codex 3).
public enum ChatThinking {
    public static let open = "<think>"
    public static let close = "</think>"

    public struct Parts: Equatable, Sendable {
        /// Réflexion, `nil` s'il n'y en a pas (ou si elle est vide).
        public let thinking: String?
        public let answer: String
        /// `false` tant que la réflexion s'écrit encore (pas encore de `</think>`).
        public let thinkingDone: Bool
    }

    public static func split(_ text: String) -> Parts {
        var body = Substring(text).drop(while: \.isWhitespace)
        guard body.hasPrefix(open) else { return Parts(thinking: nil, answer: text, thinkingDone: true) }
        // Un modèle qui répète la balise du gabarit ne la fait pas apparaître dans la réflexion.
        while body.hasPrefix(open) { body = body.dropFirst(open.count).drop(while: \.isWhitespace) }
        guard let end = body.range(of: close) else {
            let thinking = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return Parts(thinking: thinking.isEmpty ? nil : thinking, answer: "", thinkingDone: false)
        }
        let thinking = body[..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return Parts(thinking: thinking.isEmpty ? nil : thinking,
                     answer: body[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines), thinkingDone: true)
    }

    /// Ferme une réflexion restée ouverte (arrêt ou longueur maximale avant `</think>`) ; ne touche à rien d'autre.
    public static func closed(_ text: String) -> String {
        let parts = split(text)
        return parts.thinkingDone ? text : text + close
    }
}
