// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Langue du traducteur. Le nom affiché vient d'iPadOS, dans la langue de l'app ; `englishName` sert à la consigne du modèle.
public struct SpokenLanguage: Identifiable, Hashable, Sendable {
    /// Code BCP-47, gardé dans les réglages.
    public let id: String
    public let englishName: String
    /// Niveau mesuré par modèle (`ModelSpec.id`), sur 100. Modèle absent : il ne parle pas cette langue.
    let levels: [String: Int]

    /// Niveaux mesurés sur Mac le 26/12/2026 : dix phrases traduites vers chaque langue avec la consigne de `TextTranslation`,
    /// notées de 0 à 2 par un modèle, pas par un locuteur. Sous 40, le modèle
    /// ne propose pas la langue. Phrases et notes : banc `kyokasho-ocr-comparatif/banc-traduction/langues`.
    public static let all: [SpokenLanguage] = [
        SpokenLanguage(id: "fr", englishName: "French", levels: ["hymt3": 90, "qwen35chat4b": 70]),
        SpokenLanguage(id: "ja", englishName: "Japanese", levels: ["hymt3": 95, "qwen35chat4b": 80]),
        SpokenLanguage(id: "en", englishName: "English", levels: ["hymt3": 100, "qwen35chat4b": 95]),
        SpokenLanguage(id: "zh-Hans", englishName: "Chinese (Simplified)", levels: ["hymt3": 95, "qwen35chat4b": 90]),
        SpokenLanguage(id: "zh-Hant", englishName: "Chinese (Traditional)", levels: ["hymt3": 95, "qwen35chat4b": 80]),
        SpokenLanguage(id: "yue", englishName: "Cantonese", levels: ["hymt3": 85, "qwen35chat4b": 60]),
        SpokenLanguage(id: "ko", englishName: "Korean", levels: ["hymt3": 90, "qwen35chat4b": 40]),
        SpokenLanguage(id: "es", englishName: "Spanish", levels: ["hymt3": 100, "qwen35chat4b": 75]),
        SpokenLanguage(id: "pt", englishName: "Portuguese", levels: ["hymt3": 90, "qwen35chat4b": 75]),
        SpokenLanguage(id: "it", englishName: "Italian", levels: ["hymt3": 90, "qwen35chat4b": 70]),
        SpokenLanguage(id: "de", englishName: "German", levels: ["hymt3": 85, "qwen35chat4b": 70]),
        SpokenLanguage(id: "nl", englishName: "Dutch", levels: ["hymt3": 85, "qwen35chat4b": 55]),
        SpokenLanguage(id: "ca", englishName: "Catalan", levels: ["hymt3": 90, "qwen35chat4b": 40]),
        SpokenLanguage(id: "ro", englishName: "Romanian", levels: ["hymt3": 95, "qwen35chat4b": 70]),
        SpokenLanguage(id: "sv", englishName: "Swedish", levels: ["hymt3": 85]),
        SpokenLanguage(id: "da", englishName: "Danish", levels: ["hymt3": 75, "qwen35chat4b": 65]),
        SpokenLanguage(id: "nb", englishName: "Norwegian", levels: ["hymt3": 85]),
        SpokenLanguage(id: "fi", englishName: "Finnish", levels: ["hymt3": 50]),
        SpokenLanguage(id: "pl", englishName: "Polish", levels: ["hymt3": 95]),
        SpokenLanguage(id: "cs", englishName: "Czech", levels: ["hymt3": 85, "qwen35chat4b": 40]),
        SpokenLanguage(id: "uk", englishName: "Ukrainian", levels: ["hymt3": 90]),
        SpokenLanguage(id: "ru", englishName: "Russian", levels: ["hymt3": 100, "qwen35chat4b": 85]),
        SpokenLanguage(id: "el", englishName: "Greek", levels: ["hymt3": 70, "qwen35chat4b": 45]),
        SpokenLanguage(id: "hu", englishName: "Hungarian", levels: ["hymt3": 70]),
        SpokenLanguage(id: "tr", englishName: "Turkish", levels: ["hymt3": 90, "qwen35chat4b": 60]),
        SpokenLanguage(id: "ar", englishName: "Arabic", levels: ["hymt3": 95, "qwen35chat4b": 50]),
        SpokenLanguage(id: "he", englishName: "Hebrew", levels: ["hymt3": 85]),
        SpokenLanguage(id: "fa", englishName: "Persian", levels: ["hymt3": 95]),
        SpokenLanguage(id: "hi", englishName: "Hindi", levels: ["hymt3": 90]),
        SpokenLanguage(id: "th", englishName: "Thai", levels: ["hymt3": 95, "qwen35chat4b": 65]),
        SpokenLanguage(id: "vi", englishName: "Vietnamese", levels: ["hymt3": 95, "qwen35chat4b": 80]),
        SpokenLanguage(id: "id", englishName: "Indonesian", levels: ["hymt3": 95, "qwen35chat4b": 70]),
    ]

    public var title: String { Locale.current.localizedString(forIdentifier: id)?.capitalizedFirst ?? englishName }
    public func level(_ model: String) -> Int? { levels[model] }
    public static func find(_ id: String) -> SpokenLanguage? { all.first { $0.id == id } }

    /// Langues d'un modèle, de la mieux parlée à la moins bien ; à niveau égal, l'ordre de `all`.
    public static func spoken(by model: String) -> [SpokenLanguage] {
        all.enumerated().filter { $0.element.levels[model] != nil }
            .sorted { ($1.element.levels[model]!, $0.offset) < ($0.element.levels[model]!, $1.offset) }.map(\.element)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Traduction d'un texte tapé (le traducteur). Contrairement à `PageTranslation`, rien n'est numéroté ni refait : ce que
/// le modèle rend s'affiche tel quel.
public enum TextTranslation {
    public static let maxLength = 10_000
    /// Signes par envoi : au-delà, le modèle oublie des phrases (même limite que `PageTranslation.batch`).
    static let batch = 500

    /// Morceau envoyé d'un coup, et ce qui le sépare du suivant dans le texte d'origine.
    struct Piece: Equatable { var text: String, after: String }

    /// Coupe aux retours à la ligne, sinon à la fin d'une phrase, sinon à la longueur. Aucun signe n'est perdu.
    static func pieces(_ text: String) -> [Piece] {
        var out: [Piece] = [], rest = Substring(text)
        while !rest.isEmpty {
            guard rest.count > batch else { out.append(split(rest)); break }
            let window = rest.prefix(batch)
            let cut = window.lastIndex(where: \.isNewline)
                ?? window.lastIndex(where: { "。！？!?".contains($0) })
                // Point suivi d'un blanc : « 3.5 » n'est pas une fin de phrase.
                ?? window.indices.last { window[$0] == "." && window.index(after: $0) < window.endIndex && window[window.index(after: $0)].isWhitespace }
                ?? window.lastIndex(where: \.isWhitespace)
                ?? window.index(before: window.endIndex)
            // Les blancs qui suivent la coupe partent avec ce morceau, sinon ils ouvriraient le suivant et seraient perdus.
            let end = rest[rest.index(after: cut)...].firstIndex { !$0.isWhitespace } ?? rest.endIndex
            out.append(split(rest[..<end]))
            rest = rest[end...]
        }
        return out
    }

    /// Blancs de fin mis de côté : le modèle les perdrait.
    private static func split(_ text: Substring) -> Piece {
        let end = text.lastIndex { !$0.isWhitespace }.map { text.index(after: $0) } ?? text.startIndex
        return Piece(text: String(text[..<end]), after: String(text[end...]))
    }

    /// Consigne officielle de Hy-MT3 (`official`) ou de Qwen. Seul Qwen reçoit la langue de départ : la nommer à Hy-MT3 lui faisait
    /// recopier jusqu'à 9 phrases françaises sur 10 au lieu de les mettre en anglais (Mac, 26/12/2026).
    public static func prompt(_ text: String, from source: SpokenLanguage, into target: SpokenLanguage, official: Bool) -> String {
        if official {
            return "Translate the following text into \(target.englishName). Note that you must ONLY output the translated result without any additional explanation.\n\n" + text
        }
        return """
        Translate this \(source.englishName) text into \(target.englishName).
        Rules:
        - Translate naturally and precisely, keeping the tone and register of the text. Keep numbers and units. Leave nothing out, add nothing.
        - Output only the \(target.englishName) text, nothing else.

        \(text)
        """
    }

    /// Traduit morceau par morceau ; `progress` reçoit le texte déjà traduit. `ask` rend `nil` pour une réponse coupée ou vide :
    /// tout s'arrête alors et rend `nil`, une traduction à trous passerait pour entière. Ce qui précède est déjà passé par `progress`.
    public static func translate(_ text: String, ask: (String) async throws -> String?, progress: (String) async -> Void) async throws -> String? {
        var out = ""
        for piece in pieces(String(text.prefix(maxLength))) {
            try Task.checkCancellation()
            if !piece.text.isEmpty {
                guard let answer = try await ask(piece.text)?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty else { return nil }
                // Coupé après « 。 », sans blanc dans le texte d'origine : une langue à espaces en veut un.
                if let last = out.last, ".!?".contains(last) { out += " " }
                out += answer
                await progress(out)
            }
            out += piece.after
        }
        let result = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }
}
