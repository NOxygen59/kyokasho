// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Pages nommées dans une question du chat du livre (PLAN-CHAT-LIVRE-001, E1). Avant, seul un nombre précédé de
/// « p. » ou « page » comptait : « de la page 53 à la 54 » ne lisait que la p. 53 (chat réel du 10/12/2026).
/// Il faut au moins une fois « p. » ou « page(s) » : un nombre seul (« 20 cm », une date) n'est jamais une page.
public enum BookChatPages {
    /// Plafond de pages lues pour une question (DEC-04) : au-delà, la demande ne tient plus dans la mémoire du modèle.
    public static let maxPages = 4
    /// Libellés relevés au plus : un intervalle « 1 à 900 » n'est déplié que jusque-là (la demande dépasse de toute
    /// façon le plafond, ce que `Request.truncated` dit à l'utilisateur).
    static let labelCap = 20

    private static let number = #"(\d+|[ivxlcdm]+)\b"#
    /// « p » seul n'annonce une page que suivi d'un chiffre (« p18 », « p 18 ») : « pi » n'est pas la page « i »
    /// (relecture GLM de la 1.6.9). Un chiffre romain demande « p. » ou « page ».
    private static let anchor = try! NSRegularExpression(pattern: #"(?i)\b(?:p\.\s*|pages?\s+|p\s*(?=\d))"# + number)
    /// Suite d'une page déjà nommée : « , 54 », « et 54 », « à la 54 », « -54 », « jusqu'à la page 54 ».
    private static let continuation = try! NSRegularExpression(
        pattern: #"(?i)^\s*(,|et|and|&|jusqu['’]\s?(?:à|a)|à|a|au|to|-|–|—)\s*(?:(?:la|l['’])\s*)?(?:p\.\s*|pages?\s*|p\s*(?=\d))?"# + number)
    private static let rangeWords: Set<String> = ["à", "a", "au", "to", "-", "–", "—"]

    /// Libellés demandés, dans l'ordre et sans doublon, intervalles de nombres dépliés (« 53 à 55 » → 53, 54, 55).
    public static func labels(in question: String) -> [String] {
        var labels: [String] = []
        func add(_ label: String) {
            guard labels.count < labelCap else { return }
            if !labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) { labels.append(label) }
        }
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
                   let low = Int(previous), let high = Int(label), high > low {
                    // Revue Codex B1 (passage 2) : on sort de la boucle au plafond, quelle que soit la borne haute.
                    for page in (low + 1)...high {
                        add(String(page))
                        if labels.count >= labelCap { break }
                    }
                } else {
                    add(label)
                }
                previous = label
                cursor += next.range.length
            }
        }
        return labels
    }

    /// Demande de pages d'une question (revue Codex B1) : rien ne disparaît sans être dit.
    public struct Request: Equatable, Sendable {
        /// La question nomme des pages : la recherche libre ne la remplace jamais.
        public var explicit: Bool
        /// Index trouvés, dans l'ordre, `maxPages` au plus.
        public var pages: [Int]
        /// Libellés nommés qui n'existent pas dans le document.
        public var missing: [String]
        /// Plus de pages demandées que le plafond : seules les premières sont lues.
        public var truncated: Bool
    }

    public static func request(in question: String, pageCount: Int, label: (Int) -> String) -> Request {
        let wanted = labels(in: question)
        var found: [Int] = [], missing: [String] = []
        for name in wanted {
            if let page = (0..<pageCount).first(where: { label($0).caseInsensitiveCompare(name) == .orderedSame }) {
                if !found.contains(page) { found.append(page) }
            } else {
                missing.append(name)
            }
        }
        return Request(explicit: !wanted.isEmpty, pages: Array(found.prefix(maxPages)), missing: missing,
                       truncated: found.count > maxPages || wanted.count >= labelCap)
    }

    /// Index des pages demandées (dans l'ordre, `maxPages` au plus).
    public static func pages(in question: String, pageCount: Int, label: (Int) -> String) -> [Int] {
        request(in: question, pageCount: pageCount, label: label).pages
    }
}
