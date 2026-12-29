// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Sens d'une définition en texte simple (listes de vocabulaire, cartes, export CSV).
public enum GlossaryText {
    /// `glossaryJSON` → « sens 1 ; sens 2 ; … », sans images ni balises, coupé à `limit` caractères.
    public static func plain(_ glossaryJSON: String, limit: Int = 160) -> String {
        let joined = items(glossaryJSON).joined(separator: " ; ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }

    /// `glossaryJSON` → un sens par élément (texte simple, sans images ni balises).
    ///
    /// Les liens vers la source (« Wiktionary | Kaikki ») n'en font pas partie. `links` les laisse : un mot gardé se retrouve par ce texte exact.
    public static func items(_ glossaryJSON: String, links: Bool = false) -> [String] {
        guard let data = glossaryJSON.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        var redirections: Set<String> = []
        return items.compactMap { item in
            // Renvoi de Yomitan, [mot, règles] : « しんこう » → 親交. Les règles (« transliteration ») sont du code.
            if let pair = item as? [Any] {
                guard let word = pair.first as? String, !word.isEmpty, redirections.insert(word).inserted else { return nil }
                return "→ " + word
            }
            var out = ""
            collect(item, links: links, into: &out)
            let t = out.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            return t.isEmpty ? nil : t
        }
    }

    private static func collect(_ node: Any, links: Bool, into out: inout String) {
        switch node {
        case let s as String:
            out += s
        case let array as [Any]:
            for n in array { collect(n, links: links, into: &out) }
        case let dict as [String: Any]:
            switch dict["type"] as? String {
            case "text": out += dict["text"] as? String ?? ""
            case "image": return
            case "structured-content": if let c = dict["content"] { collect(c, links: links, into: &out) }
            default:
                // Nœud de structured-content : on garde le texte, on saute furigana (rt) et images.
                let tag = dict["tag"] as? String
                if tag == "rt" || tag == "rp" || tag == "img" { return }
                if !links, ["backlink", "attribution"].contains(WordExamples.name(dict)) { return }
                if let c = dict["content"] {
                    let block = ["div", "li", "tr", "p", "ol", "ul", "details", "summary"].contains(tag ?? "")
                    if block, !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
                    collect(c, links: links, into: &out)
                    if block { out += "\n" }
                }
            }
        default:
            break
        }
    }
}
