// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Réflexion d'un modèle qui « pense avant de répondre » (Qwen3.5, réglage « Réflexion avant de répondre ») séparée
/// de sa réponse (P-24, demande de NOxygen59 du 12/12/2026). Le gabarit de Qwen3.5 ouvre `<think>` dans l'invite : sa
/// sortie commence par la réflexion, puis `</think>`, puis la réponse. L'app écrit donc elle-même `<think>` devant
/// cette sortie, et `</think>` si la réflexion s'arrête avant (arrêt, longueur maximale) : chaque message dit seul ce
/// qu'il contient, quel que soit le réglage du moment (revue Codex 1 et 2). Seule l'ouverture écrite par l'app
/// (`start` : marque invisible + `<think>`) fait une réflexion ; la marque est ôtée de tout ce qu'écrit le modèle, donc
/// une réponse qui commence par `<think>` ou cite `</think>` reste une réponse ordinaire (relecture finale Codex, B1).
/// Conversations enregistrées avant P-24 (réflexion mêlée à la réponse, sans `<think>`) : affichées telles quelles,
/// comme avant ; rien n'est deviné ni réécrit (revue Codex P-24 passage 2, point A ; confirmé par NOxygen59 le 12/12).
public enum ChatThinking {
    public static let open = "<think>"
    public static let close = "</think>"
    /// Marque invisible (U+2063) de ce qu'écrit l'app (ouverture de réflexion, « pas de réponse ») ; ôtée de la sortie
    /// du modèle à la réception, elle ne peut venir que de l'app (revue Codex P-24 passages 3 à 5, relecture finale B1).
    public static let appMark = "\u{2063}"
    /// Ouverture de réflexion écrite par l'app devant la sortie du modèle.
    public static let start = appMark + open

    /// Gemma 4 écrit `<|channel>thought … <channel|>` là où Qwen3.5 écrit `<think> … </think>` : mêmes balises pour la suite.
    public static func unified(_ chunk: String) -> String {
        chunk.replacingOccurrences(of: "<|channel>", with: open).replacingOccurrences(of: "<channel|>", with: close)
    }

    public struct Parts: Equatable, Sendable {
        /// Réflexion, `nil` s'il n'y en a pas (ou si elle est vide).
        public let thinking: String?
        public let answer: String
        /// `false` tant que la réflexion s'écrit encore (pas encore de `</think>`).
        public let thinkingDone: Bool
    }

    public static func split(_ text: String) -> Parts {
        var body = Substring(text).drop(while: \.isWhitespace)
        guard body.hasPrefix(start) else { return Parts(thinking: nil, answer: text, thinkingDone: true) }
        body = body.dropFirst(start.count).drop(while: \.isWhitespace)
        // Un modèle qui répète la balise du gabarit ne la fait pas apparaître dans la réflexion.
        while body.hasPrefix(open) {
            body = body.dropFirst(open.count)
            // Le canal de Gemma 4 commence par son nom.
            if body.hasPrefix("thought\n") { body = body.dropFirst("thought".count) }
            body = body.drop(while: \.isWhitespace)
        }
        guard let end = body.range(of: close) else {
            let thinking = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return Parts(thinking: thinking.isEmpty ? nil : thinking, answer: "", thinkingDone: false)
        }
        let thinking = body[..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return Parts(thinking: thinking.isEmpty ? nil : thinking,
                     answer: String(body[end.upperBound...].drop(while: \.isNewline)), thinkingDone: true)
    }

    /// Met `prefix` en tête de la réponse (après la réflexion s'il y en a une) : « pas de réponse » avant les avis de l'app.
    public static func prefixingAnswer(_ text: String, with prefix: String) -> String {
        let body = text.drop(while: \.isWhitespace)
        guard body.hasPrefix(start), let end = body.range(of: close) else {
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
