// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Pages nommées dans une question du chat du livre (PLAN-CHAT-LIVRE-001, E1). Avant, seul un nombre précédé de
/// « p. » ou « page » comptait : « de la page 53 à la 54 » ne lisait que la p. 53 (chat réel du 10/12/2026).
/// Il faut au moins une fois « p. » ou « page(s) » : un nombre seul (« 20 cm », une date) n'est jamais une page.
public enum BookChatPages {
    /// Plafond de pages lues pour une question (DEC-04) : au-delà, la demande ne tient plus dans la mémoire du modèle.
    public static let maxPages = 4
    /// Un intervalle plus long est lu comme deux pages isolées (faute de frappe probable, pas 300 pages à déplier).
    static let maxRangeSpan = 200

    private static let number = #"(\d+|[ivxlcdm]+)\b"#
    private static let anchor = try! NSRegularExpression(pattern: #"(?i)\b(?:p\.?\s*|pages?\s+)"# + number)
    /// Suite d'une page déjà nommée : « , 54 », « et 54 », « à la 54 », « -54 », « jusqu'à la page 54 ».
    private static let continuation = try! NSRegularExpression(
        pattern: #"(?i)^\s*(,|et|and|&|jusqu['’]\s?(?:à|a)|à|a|au|to|-|–|—)\s*(?:(?:la|l['’])\s*)?(?:(?:p\.?|pages?)\s*)?"# + number)
    private static let rangeWords: Set<String> = ["à", "a", "au", "to", "-", "–", "—"]

    /// Libellés demandés, dans l'ordre et sans doublon, intervalles de nombres dépliés (« 53 à 55 » → 53, 54, 55).
    public static func labels(in question: String) -> [String] {
        var labels: [String] = []
        func add(_ label: String) { if !labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) { labels.append(label) } }
        let whole = question as NSString
        for match in anchor.matches(in: question, range: NSRange(location: 0, length: whole.length)) {
            var previous = whole.substring(with: match.range(at: 1))
            add(previous)
            var cursor = match.range.location + match.range.length
            while cursor < whole.length {
                let rest = whole.substring(from: cursor)
                guard let next = continuation.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)) else { break }
                let separator = (rest as NSString).substring(with: next.range(at: 1)).lowercased()
                let label = (rest as NSString).substring(with: next.range(at: 2))
                // Un chiffre romain ne suit qu'un chiffre romain : « page 3 a mis… » n'ajoute pas de page « mi ».
                guard Int(label) != nil || Int(previous) == nil else { break }
                if rangeWords.contains(separator) || separator.hasPrefix("jusqu"),
                   let low = Int(previous), let high = Int(label), high > low, high - low <= maxRangeSpan {
                    for page in (low + 1)...high { add(String(page)) }
                } else {
                    add(label)
                }
                previous = label
                cursor += next.range.length
            }
        }
        return labels
    }

    /// Index des pages demandées (dans l'ordre), d'après les libellés affichés du document (`label(index)`).
    public static func pages(in question: String, pageCount: Int, label: (Int) -> String) -> [Int] {
        var pages: [Int] = []
        for wanted in labels(in: question) {
            if let page = (0..<pageCount).first(where: { label($0).caseInsensitiveCompare(wanted) == .orderedSame }),
               !pages.contains(page) { pages.append(page) }
        }
        return pages
    }
}
