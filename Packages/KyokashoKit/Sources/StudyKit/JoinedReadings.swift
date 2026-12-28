// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// La part de chaque mot dans la lecture de plusieurs mots collés. L'analyseur lit chaque mot seul (日曜, 日 « ひ »), le livre les lit
/// ensemble (« にちようび ») : ce n'est pas une faute, et chaque mot a droit à son furigana.
enum JoinedReadings {
    struct Word { let surface, reading: String; let isVerb: Bool }

    /// `nil` : la lecture ne s'explique pas par ces mots.
    static func split(_ text: String, _ words: [Word]) -> [String]? {
        func rest(_ index: Int, _ text: Substring) -> [String]? {
            guard index < words.count else { return text.isEmpty ? [] : nil }
            for reading in variants(words[index], isFirst: index == 0, isLast: index == words.count - 1, in: text) where text.hasPrefix(reading) {
                if let tail = rest(index + 1, text.dropFirst(reading.count)) { return [reading] + tail }
            }
            return nil
        }
        return rest(0, Substring(text))
    }

    private static func variants(_ word: Word, isFirst: Bool, isLast: Bool, in text: Substring) -> [String] {
        // « 30分 », « さんじゅっぷん » ; un chiffre peut aussi rester un chiffre, ou manquer dans la ligne de lecture. « ① » ne se lit pas.
        if word.surface.allSatisfy(\.isNumber) { return [word.reading] + (0...min(10, text.count)).map { String(text.prefix($0)) }.filter(isNumber).reversed() }
        var all = [word.reading] + (alone[word.surface] ?? []) + (joined[word.surface] ?? [])
        // Un nom collé change de premier son (« ごみぶくろ ») ; un verbe à la suite, non : « こんごぶえる » est une faute.
        if !isFirst, !word.isVerb, word.surface != "的", let first = word.reading.first { all += (voiced[first] ?? []).map { String($0) + word.reading.dropFirst() } }
        if !isLast, let last = word.reading.last, "きくちつ".contains(last), word.reading.count > 1 { all.append(word.reading.dropLast() + "っ") }
        return all
    }

    /// Une autre lecture juste, que l'analyseur ne choisit pas : 私 « わたし », là où il dit « わたくし ».
    static func isKnown(_ surface: String, _ reading: String) -> Bool { alone[surface]?.contains(reading) ?? false }

    private static let alone = ["人": ["ひと", "じん", "にん"], "分": ["ぷん", "ぶん"], "日本": ["にほん"], "私": ["わたし"], "明日": ["あした"], "今日": ["きょう"], "一日": ["いちにち"], "命": ["いのち"], "何": ["なに", "なん"],
                                "母": ["かあ"], "父": ["とう"], "弟": ["おとうと"], "意地悪": ["いじわる"], "富士山": ["ふじさん"], "二十歳": ["はたち"]]
    private static let joined = ["日": ["び", "にち", "じつ", "か"], "中": ["じゅう"], "大": ["おお"], "山": ["さん"]]
    private static let voiced: [Character: [Character]] = ["か": ["が"], "き": ["ぎ"], "く": ["ぐ"], "け": ["げ"], "こ": ["ご"], "さ": ["ざ"], "し": ["じ"], "す": ["ず"], "せ": ["ぜ"], "そ": ["ぞ"],
                                                           "た": ["だ"], "ち": ["ぢ", "じ"], "つ": ["づ", "ず"], "て": ["で"], "と": ["ど"], "は": ["ば", "ぱ"], "ひ": ["び", "ぴ"], "ふ": ["ぶ", "ぷ"],
                                                           "へ": ["べ", "ぺ"], "ほ": ["ぼ", "ぽ"]]
    private static func isNumber(_ text: String) -> Bool {
        text.range(of: "^(いち|いっ|に|さん|よん|よ|し|ご|ろく|ろっ|なな|しち|はち|はっ|きゅう|く|じゅう|じゅっ|じっ|[ひびぴ]ゃく|[ひびぴ]ゃっ|[せぜ]ん|まん|ひと|ふた)*$", options: .regularExpression) != nil
    }
}
