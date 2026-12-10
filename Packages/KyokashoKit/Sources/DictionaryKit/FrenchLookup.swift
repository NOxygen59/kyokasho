// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Recherche d'un mot **français** dans un dictionnaire français → français (PLAN-DICO-FR-001, validé par NOxygen59 le
/// 10/12/2026) : un mot touché dans une traduction ou dans une définition française ouvre sa définition.
///
/// Le français ne passe pas par les déclinaisons japonaises. Le dictionnaire du Wiktionnaire (`wty-fr-fr`) porte
/// lui-même ses formes fléchies : une entrée « non-lemma » dont le glossaire renvoie au mot de base,
/// `[["maison", ["plural"]], ["maison", ["redirected from maisons"]]]`. La recherche suit ce renvoi une fois.
public enum FrenchLookup {
    /// Titres des dictionnaires français → français reconnus (avec ou sans date de version).
    static let titlePrefixes = ["wty-fr-fr", "kty-fr-fr"]

    /// Ce dictionnaire définit des mots français (il est tenu à l'écart des recherches japonaises, et inversement).
    public static func isFrenchMonolingual(title: String) -> Bool {
        let base = DictionaryCatalog.baseTitle(title)
        return titlePrefixes.contains { base == $0 || base.hasPrefix($0 + " ") }
    }

    /// Identifiants des dictionnaires français → français parmi `dictionaries`.
    public static func dictionaryIds(in dictionaries: [DictionaryInfo]) -> Set<Int64> {
        Set(dictionaries.filter { isFrenchMonolingual(title: $0.title) }.compactMap(\.id))
    }

    /// Le premier mot touché n'est fait que de lettres latines (apostrophes et traits d'union compris) : c'est un mot
    /// français (ou d'une autre langue latine), pas du japonais. Un mot mixte (« A列 », « Tシャツ ») reste au japonais
    /// (revue R2 Codex, PLAN-DICO-FR-001). La suite de la ligne ne compte pas.
    public static func isFrenchQuery(_ text: String) -> Bool {
        let token = text.drop(while: \.isWhitespace).prefix { $0.isLetter || $0.isNumber || joiners.contains($0) }
        guard let first = token.first, isLatinLetter(first) else { return false }
        return token.allSatisfy { isLatinLetter($0) || joiners.contains($0) }
    }

    /// Réglages d'une recherche française : seuls les dictionnaires français → français installés et non exclus par
    /// `base` (le profil) ; `nil` sans eux, et le mot touché passe alors par la recherche habituelle.
    public static func lookupOptions(base: LookupOptions, dictionaries: [DictionaryInfo]) -> LookupOptions? {
        let french = dictionaryIds(in: dictionaries).subtracting(base.excludedDictionaryIds)
        guard !french.isEmpty else { return nil }
        var options = base
        options.excludedDictionaryIds = Set(dictionaries.compactMap(\.id)).subtracting(french)
        return options
    }

    /// Premier mot de `text` : lettres (accents compris), apostrophes et traits d'union intérieurs.
    public static func firstWord(_ text: String) -> String? {
        words(in: text).first.map { String(text[$0]) }
    }

    /// Plages des mots de `text`, pour les rendre touchables un par un.
    public static func words(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            let next = text.index(after: index)
            if isLatinLetter(c) {
                if start == nil { start = index }
            } else if start != nil, joiners.contains(c), next < text.endIndex, isLatinLetter(text[next]) {
                // Apostrophe ou trait d'union entre deux lettres : le mot continue.
            } else if let s = start {
                ranges.append(s..<index)
                start = nil
            }
            index = next
        }
        if let s = start { ranges.append(s..<text.endIndex) }
        return ranges
    }

    /// Formes à chercher pour un mot touché, dans l'ordre : telle quelle, en minuscules, puis sans l'article ou le
    /// pronom élidé (« l'enduit » → « enduit », « qu'il » → « il »). Les deux apostrophes (' et ’) sont essayées.
    public static func candidates(_ word: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) {
            for form in [s, s.lowercased()] {
                for variant in [form, form.replacingOccurrences(of: "'", with: "’"), form.replacingOccurrences(of: "’", with: "'")]
                where !variant.isEmpty && !out.contains(variant) { out.append(variant) }
            }
        }
        add(word)
        if let apostrophe = word.firstIndex(where: { $0 == "'" || $0 == "’" }) {
            let head = word[..<apostrophe].lowercased()
            if elided.contains(head) { add(String(word[word.index(after: apostrophe)...])) }
        }
        return out
    }

    /// Renvois d'une entrée « non-lemma » vers son mot de base : `[(mot de base, étiquettes)]`, ou `nil` si l'entrée
    /// est une vraie définition. Les étiquettes « redirected from … » (bruit de conversion) sont retirées.
    public static func redirects(_ glossaryJSON: String) -> [(lemma: String, labels: [String])]? {
        guard let data = glossaryJSON.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [Any], !items.isEmpty else { return nil }
        var found: [(lemma: String, labels: [String])] = []
        for item in items {
            guard let pair = item as? [Any], pair.count == 2, let lemma = pair[0] as? String,
                  let labels = pair[1] as? [String] else { return nil }
            found.append((lemma, labels.filter { !$0.hasPrefix("redirected from") }))
        }
        return found
    }

    /// Étiquette grammaticale en français (le convertisseur les écrit en anglais) ; inconnue : laissée telle quelle.
    public static func label(_ tag: String) -> String {
        tag.split(separator: " ").map { word in
            word.split(separator: "/", omittingEmptySubsequences: false).map { labels[String($0)] ?? String($0) }.joined(separator: "/")
        }.joined(separator: " ")
    }

    // MARK: Détails

    private static let joiners: Set<Character> = ["'", "’", "-"]
    /// Mots élidés devant une voyelle : l', d', j', m', n', s', t', c', qu', jusqu', lorsqu', puisqu', quoiqu'.
    private static let elided: Set<String> = ["l", "d", "j", "m", "n", "s", "t", "c", "qu", "jusqu", "lorsqu", "puisqu", "quoiqu"]

    private static func isLatinLetter(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { scalar in
            guard scalar.properties.isAlphabetic else { return scalar.properties.generalCategory == .nonspacingMark }
            // Latin de base, Latin-1, Latin étendu A et B, Latin étendu additionnel.
            switch scalar.value {
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF: return true
            default: return false
            }
        }
    }

    private static let labels: [String: String] = [
        "plural": "pluriel", "singular": "singulier", "feminine": "féminin", "masculine": "masculin",
        "first-person": "1re personne", "second-person": "2e personne", "third-person": "3e personne",
        "present": "présent", "imperfect": "imparfait", "past": "passé", "historic": "simple", "future": "futur",
        "conditional": "conditionnel", "subjunctive": "subjonctif", "indicative": "indicatif", "imperative": "impératif",
        "participle": "participe", "infinitive": "infinitif", "gerund": "gérondif", "form-of": "forme de",
    ]
}
