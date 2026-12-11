// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Réflexion d'un modèle qui « pense avant de répondre » (Qwen3.5, réglage « Réflexion avant de répondre ») séparée
/// de sa réponse (P-24, demande de NOxygen59 du 12/12/2026). Le gabarit de Qwen3.5 ouvre `<think>` dans l'invite : sa
/// sortie commence par la réflexion, puis `</think>`, puis la réponse. L'app écrit donc elle-même `<think>` devant
/// cette sortie, et `</think>` si la réflexion s'arrête avant (arrêt, longueur maximale) : chaque message dit seul ce
/// qu'il contient, quel que soit le réglage du moment (revue Codex 1 et 2). Un message sans `<think>` en tête est une
/// réponse ordinaire, même s'il cite `</think>` (revue Codex 3).
/// Conversations enregistrées avant P-24 (réflexion mêlée à la réponse, sans `<think>`) : affichées telles quelles,
/// comme avant ; rien n'est deviné ni réécrit (revue Codex P-24 passage 2, point A ; confirmé par NOxygen59 le 12/12).
public enum ChatThinking {
    public static let open = "<think>"
    public static let close = "</think>"
    /// Marque invisible (U+2063) devant « pas de réponse » écrit par l'app : distingue ce statut d'un texte du modèle
    /// qui commencerait par les mêmes mots (revue Codex P-24 passage 3, C1).
    public static let noAnswerMark = "\u{2063}"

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

    /// Met `prefix` en tête de la réponse (après la réflexion s'il y en a une) : « pas de réponse » avant les avis de l'app.
    public static func prefixingAnswer(_ text: String, with prefix: String) -> String {
        let body = text.drop(while: \.isWhitespace)
        guard body.hasPrefix(open), let end = body.range(of: close) else {
            return text.isEmpty ? prefix : prefix + "\n\n" + text
        }
        let rest = body[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return String(body[..<end.upperBound]) + "\n\n" + prefix + (rest.isEmpty ? "" : "\n\n" + rest)
    }

    /// Ferme une réflexion restée ouverte (arrêt ou longueur maximale avant `</think>`) ; ne touche à rien d'autre.
    public static func closed(_ text: String) -> String {
        let parts = split(text)
        return parts.thinkingDone ? text : text + close
    }
}
