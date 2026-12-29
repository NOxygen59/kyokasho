// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Traduction d'une page sans confier sa mise en page à l'IA (PLAN-FIN-KITS-001) : titres, tableaux, images et retours à la
/// ligne sont recopiés tels quels, l'IA ne reçoit que le texte japonais, en lignes numérotées. Une ligne suspecte (vide,
/// nombre perdu, japonais laissé, trop courte) est refaite seule, une fois. `ask` est injecté : les tests passent par ce
/// même code, sans modèle.
public enum PageTranslation {
    /// Signes japonais par envoi, mesuré sur Mac : plus long, le modèle perd des lignes.
    static let batch = 500

    /// `text` : la page traduite ; `untranslated` : lignes restées en japonais parce que l'IA n'a rien rendu de valable.
    public struct Output: Equatable, Sendable {
        public var text: String
        public var untranslated: Int
    }

    /// `ask(texte, numéroté)` rend la réponse du modèle, ou `nil` si elle est coupée. Une annulation doit lever une erreur.
    public static func translate(_ markdown: String, ask: (String, Bool) async throws -> String?) async throws -> Output {
        let parts = split(mended(markdown))
        var known: [String: String] = [:], untranslated = 0
        for group in groups(unique(parts.filter { !$0.isLayout && isJapanese($0.text) }.map { trimmed($0.text) })) {
            var rows: [String?]
            if group.count > 1, let answer = try await ask(numbered(group), true), let found = parse(answer, count: group.count) {
                rows = found
            } else if group.count == 1 {
                rows = [try await ask(group[0], false).map(oneLine)]
            } else {
                // Numéros perdus ou réponse coupée : le groupe est refait ligne par ligne.
                rows = []
                for line in group { rows.append(try await ask(line, false).map(oneLine)) }
            }
            for (k, line) in group.enumerated() {
                let flaws = flaws(line, rows[k])
                if flaws > 0, let again = try await ask(line, false).map(oneLine), self.flaws(line, again) < flaws { rows[k] = again }
                if let row = rows[k], !row.isEmpty { known[line] = row } else { untranslated += 1 }
            }
        }
        // Rien de traduit : la page reçue, telle quelle. Réunies, ses lignes passeraient pour une traduction.
        if known.isEmpty { return Output(text: markdown, untranslated: untranslated) }
        let text = parts.map { part in
            guard !part.isLayout, let translated = known[trimmed(part.text)] else { return part.text }
            return part.text.replacingOccurrences(of: trimmed(part.text), with: translated)
        }.joined()
        return Output(text: text, untranslated: untranslated)
    }

    /// Consigne neutre : aucun sujet supposé, le ton du texte est gardé (un dialogue reste un dialogue, un manuel un manuel).
    /// `official` : forme attendue par les modèles Hy-MT, faits pour traduire.
    public static func prompt(_ text: String, numbered: Bool, into language: String, glossary: [(String, String)], official: Bool) -> String {
        let terms = terms(in: text, glossary)
        if official {
            let reference = terms.isEmpty ? "" : "Reference the following translations:\n"
                + terms.map { "\($0.0) translates to \($0.1)" }.joined(separator: "\n") + "\n\n"
            return reference + "Translate the following text into \(language). Note that you must ONLY output the translated result without any additional explanation."
                + (numbered ? " Keep the [number] at the start of every line." : "") + "\n\n" + text
        }
        return """
        Translate this text from a Japanese book into \(language).
        Rules:
        - Translate naturally and precisely, keeping the tone and register of the text. Keep numbers and units. Leave nothing out, add nothing.
        \(numbered ? "- Every line starts with [number]: keep the same numbers and the same lines.\n" : "")- Output only the \(language) text, nothing else.
        \(terms.isEmpty ? "" : "Glossary (always use these translations):\n" + terms.map { "- \($0.0) → \($0.1)" }.joined(separator: "\n") + "\n")
        \(text)
        """
    }

    // MARK: - Étapes

    /// Expression coupée par un retour à la ligne : réunie, sinon chaque moitié est traduite seule (« (a) スカーフ / ジョイント »
    /// donnait « Assemblage en chevron / Joint »). Seulement les coupures sûres : ligne finie par « の » ou « ・ », ou
    /// étiquette « (a) » en katakana, coupée entre deux katakana et suivie d'une seule ligne.
    static func mended(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        func matches(_ line: String, _ pattern: String) -> Bool { line.range(of: pattern, options: .regularExpression) != nil }
        var out: [String] = []
        for (i, line) in lines.enumerated() {
            let blankBefore = i < 2 || lines[i - 2].isEmpty, blankAfter = i + 1 == lines.count || lines[i + 1].isEmpty
            if let last = out.last, isJapanese(line), !matches(line, #"^\s*([-*#<|・•●○◎■□◆◇▶※＊]|[(（]\w[)）]|[①-⑳]|\d+[.)]|[図表写]\s*\d)"#), !matches(last, #"^\s*[<|]"#),
               matches(last, "[ぁ-ヺ一-鿿々][の・]$") && !matches(last, "もの$")
                || (blankBefore && blankAfter && last.count <= 20 && line.count <= 20 && matches(last, #"^[(（]\w[)）].*[ァ-ヺー]$"#) && matches(line, "^[ァ-ヺー]") && !matches(line, "[。、]$")) {
                out[out.count - 1] = last + line
            } else {
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    struct Part: Equatable { var text: String; var isLayout: Bool }

    /// Découpe sans perte : `parts.map(\.text).joined()` redonne la page reçue.
    static func split(_ markdown: String) -> [Part] {
        guard let marks = try? NSRegularExpression(pattern: #"<[^>]*>|^#+[ \t]*|^[ \t]*[-*][ \t]+|\n"#, options: .anchorsMatchLines) else { return [Part(text: markdown, isLayout: false)] }
        let source = markdown as NSString
        var parts: [Part] = [], place = 0
        func add(_ range: NSRange, _ isLayout: Bool) { if range.length > 0 { parts.append(Part(text: source.substring(with: range), isLayout: isLayout)) } }
        for match in marks.matches(in: markdown, range: NSRange(location: 0, length: source.length)) {
            add(NSRange(location: place, length: match.range.location - place), false)
            add(match.range, true)
            place = match.range.location + match.range.length
        }
        add(NSRange(location: place, length: source.length - place), false)
        return parts
    }

    static func groups(_ lines: [String]) -> [[String]] {
        var out: [[String]] = [], size = 0
        for line in lines {
            if out.isEmpty || size + line.count > batch { out.append([]); size = 0 }
            out[out.count - 1].append(line)
            size += line.count
        }
        return out
    }

    static func numbered(_ lines: [String]) -> String {
        lines.enumerated().map { "[\($0.offset + 1)] \($0.element)" }.joined(separator: "\n")
    }

    /// `nil` si un numéro manque, est en double ou en trop.
    static func parse(_ answer: String, count: Int) -> [String]? {
        var rows: [Int: String] = [:], current: Int?
        for line in answer.components(separatedBy: "\n") {
            if let mark = line.range(of: #"^\s*\[\d+\][ \t]*"#, options: .regularExpression), let number = Int(line[mark].filter(\.isNumber)) {
                guard rows[number] == nil else { return nil }
                rows[number] = String(line[mark.upperBound...])
                current = number
            } else if let current {
                rows[current]?.append(" " + line)
            }
        }
        guard rows.count == count, (1...count).allSatisfy({ rows[$0] != nil }) else { return nil }
        return (1...count).map { trimmed(rows[$0] ?? "") }
    }

    /// Nombre de défauts visibles sans IA ; 0 ne veut pas dire « juste ».
    static func flaws(_ japanese: String, _ translated: String?) -> Int {
        guard let translated, !translated.isEmpty else { return 100 }
        var flaws = isJapanese(translated) ? 1 : 0
        var found = numbers(translated)
        // Un petit nombre est souvent écrit en lettres (« trois types ») : seuls ceux de plusieurs chiffres comptent.
        for number in numbers(japanese) where number.count > 1 {
            if let place = found.firstIndex(of: number) { found.remove(at: place) } else { flaws += 1 }
        }
        if japanese.count >= 25, translated.count * 10 < japanese.count * 13 { flaws += 1 }
        return flaws
    }

    /// Termes présents, le plus long d'abord : un terme contenu dans un autre déjà trouvé n'est pas donné.
    static func terms(in text: String, _ glossary: [(String, String)]) -> [(String, String)] {
        var rest = text, out: [(String, String)] = []
        for term in glossary.sorted(by: { $0.0.count > $1.0.count }) where !term.0.isEmpty && rest.contains(term.0) {
            out.append(term)
            rest = rest.replacingOccurrences(of: term.0, with: "\u{0}")
        }
        return out
    }

    static func isJapanese(_ text: String) -> Bool { text.range(of: #"[ぁ-ヺー-ヿ㐀-鿿々]"#, options: .regularExpression) != nil }

    private static func numbers(_ text: String) -> [String] {
        // Pleine chasse ramenée aux chiffres ordinaires, séparateurs de milliers retirés.
        let plain = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: #"(?<=\d)[, ](?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
        guard let digits = try? NSRegularExpression(pattern: #"\d+(?:[.,]\d+)?"#) else { return [] }
        return digits.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)).compactMap { match in
            Range(match.range, in: plain).map { plain[$0].replacingOccurrences(of: ",", with: ".") }
        }
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Une ligne reste une ligne : un retour ajouté par l'IA casserait un titre ou une case de tableau.
    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).map(trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func unique(_ lines: [String]) -> [String] {
        var seen: Set<String> = []
        return lines.filter { seen.insert($0).inserted }
    }
}
