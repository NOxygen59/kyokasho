// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Recherche dans les conversations du chat, sans tenir compte des majuscules ni des accents.
public enum ChatSearch {
    /// `nil` : la conversation ne correspond pas. Sinon le passage trouvé, vide si c'est le titre qui correspond (il est
    /// déjà affiché). La réflexion du modèle, repliée à l'écran, n'est pas cherchée.
    public static func excerpt(of query: String, title: String, messages: [String]) -> String? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty || title.localizedStandardContains(query) { return "" }
        for message in messages {
            let text = ChatThinking.split(message).answer
            guard let found = text.localizedStandardRange(of: query) else { continue }
            let start = text.index(found.lowerBound, offsetBy: -30, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(found.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
            let passage = text[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return (start > text.startIndex ? "…" : "") + passage + (end < text.endIndex ? "…" : "")
        }
        return nil
    }
}
