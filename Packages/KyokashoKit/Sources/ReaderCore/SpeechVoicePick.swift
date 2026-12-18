// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

/// Choix de la voix de lecture à voix haute du chat (PLAN-VOIX-001, option A, validé par NOxygen59 le 18/12/2026).
///
/// iPadOS installe d'office une voix française « compacte », robotique ; les voix « Améliorée » et « Premium »,
/// téléchargées dans les réglages d'iPadOS, marchent aussi hors ligne. Sans choix gardé, la meilleure voix installée
/// de la langue est prise. Logique pure, sans AVFoundation, pour être testée sur Mac.
public enum SpeechVoicePick {
    public struct Voice: Equatable, Sendable {
        public let id: String
        public let name: String
        /// Code BCP 47 de la voix, par exemple `fr-FR` ou `fr-CA`.
        public let language: String
        /// 1 compacte, 2 améliorée, 3 premium (ordre de `AVSpeechSynthesisVoiceQuality`).
        public let quality: Int

        public init(id: String, name: String, language: String, quality: Int) {
            self.id = id
            self.name = name
            self.language = language
            self.quality = quality
        }
    }

    /// Voix de la langue (`fr-FR` : toutes les voix `fr-…`), de la meilleure à la moins bonne : qualité, puis région
    /// exacte, puis nom.
    public static func candidates(_ voices: [Voice], language: String) -> [Voice] {
        let base = language.split(separator: "-").first.map(String.init) ?? language
        return voices
            .filter { $0.language == base || $0.language.hasPrefix(base + "-") }
            .sorted {
                ($0.quality, $0.language == language ? 1 : 0, $1.name) > ($1.quality, $1.language == language ? 1 : 0, $0.name)
            }
    }

    /// La voix gardée si elle est encore installée et de la bonne langue ; sinon la meilleure ; `nil` si aucune voix
    /// de la langue n'est installée (iPadOS choisit alors lui-même).
    public static func choose(_ voices: [Voice], language: String, saved: String?) -> Voice? {
        let list = candidates(voices, language: language)
        if let saved, let kept = list.first(where: { $0.id == saved }) { return kept }
        return list.first
    }
}
