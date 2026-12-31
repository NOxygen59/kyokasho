// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Certains PDF écrivent 日, 手 ou 長 avec les signes jumeaux des « clés » d'Unicode (⽇, ⼿, ⻑) : même dessin, mais ni l'analyseur,
/// ni le dictionnaire, ni la recherche ne les connaissent. Un signe affiché pour un signe affiché.
public enum TwinKanji {
    /// Ceux qu'Unicode ne relie à rien, ou à une forme qui n'est pas japonaise (戶, 黑).
    private static let japanese = zip("⼾⿊⾭⿈⿆⿒⺟⺠⻁⻄⻆⻑⻘⻝⻤⻨⻩⻭⻯⻲", "戸黒青黄麦歯母民虎西角長青食鬼麦黄歯竜亀")

    private static let kanji: [Character: Character] = {
        var out: [Character: Character] = [:]
        for value in UInt32(0x2F00)...0x2FD5 {
            let sign = Character(UnicodeScalar(value)!), plain = String(sign).precomposedStringWithCompatibilityMapping
            if let kanji = plain.first, kanji != sign { out[sign] = kanji }
        }
        for (sign, kanji) in japanese { out[sign] = kanji }
        return out
    }()

    /// Le signe que les PDF emploient : ⻑ plutôt que ⾧, mais ⾷ plutôt que ⻝.
    private static let sign: [Character: Character] = {
        var out = Dictionary(kanji.sorted { $0.key < $1.key }.map { ($1, $0) }) { _, last in last }
        for (sign, kanji) in japanese where !"⾭⿈⿆⿒⻆⻝⻤".contains(sign) { out[kanji] = sign }
        return out
    }()

    /// Le texte avec les kanji ordinaires, et ば d'un seul tenant : sur iPad (pas sur Mac), PDFKit le rend en deux (は puis ゛) dans certains
    /// livres. Les kanji gardent leur longueur, pas ces kana : une position en UTF-16 ne vaut que pour le texte d'où elle vient.
    public static func plain(_ text: String) -> String {
        let text = text.unicodeScalars.contains { $0.value == 0x3099 || $0.value == 0x309A } ? text.precomposedStringWithCanonicalMapping : text
        guard text.unicodeScalars.contains(where: { (0x2E80...0x2FD5).contains($0.value) }) else { return text }
        return String(text.map { kanji[$0] ?? $0 })
    }

    /// Le texte tel que ces PDF l'écrivent, pour y chercher un mot.
    public static func twins(_ text: String) -> String { String(text.map { sign[$0] ?? $0 }) }
}
