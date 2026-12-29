// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// La part de chaque mot dans la lecture de plusieurs mots collés. L'analyseur lit chaque mot seul (日曜, 日 « ひ »), le livre les lit
/// ensemble (« にちようび ») : ce n'est pas une faute, et chaque mot a droit à son furigana. Seules les lectures que la langue permet
/// passent : « きんようぴ », ou « じゅっぷん » pour 30分, restent des fautes de l'IA.
enum JoinedReadings {
    struct Word { let surface, reading: String; let isVerb: Bool }

    /// `nil` : la lecture ne s'explique pas par ces mots. `listed` : le nombre d'avant la virgule, dans « 2、3日 » (deux ou trois jours).
    static func split(_ text: String, _ words: [Word], listed: String = "") -> [String]? {
        let text = Array(text)
        // Un petit « っ » ne se dit pas devant ces sons : « じゅっよっか » n'est la lecture de rien.
        guard !zip(text, text.dropFirst()).contains(where: { $0 == "っ" && "あいうえおなにぬねのまみむめもやゆよらりるれろわをん".contains($1) }) else { return nil }
        // Places déjà essayées sans succès : une longue suite de mots ne fait pas exploser la recherche.
        var failed: Set<Int> = []
        func rest(_ index: Int, _ start: Int) -> [String]? {
            guard index < words.count else { return start == text.count ? [] : nil }
            let key = index * (text.count + 1) + start
            guard !failed.contains(key) else { return nil }
            for reading in variants(words, index, text, start, listed) where text[start...].starts(with: reading) {
                if let tail = rest(index + 1, start + reading.count) { return [reading] + tail }
            }
            failed.insert(key)
            return nil
        }
        return rest(0, 0)
    }

    private static func variants(_ words: [Word], _ index: Int, _ text: [Character], _ start: Int, _ listed: String) -> [String] {
        let word = words[index], previous = index > 0 ? words[index - 1].surface : "", before = start > 0 ? text[start - 1] : nil
        // Un chiffre se lit (« さんじゅっ »), reste un chiffre, ou manque dans la ligne de lecture ; un kanji se lit toujours.
        if let number = value(ofNumber: word.surface) {
            var all = [word.reading] + (1...24).prefix(text.count - start).map { String(text[start..<(start + $0)]) }.filter { value(ofReading: $0) == number }
            if index + 1 < words.count, words[index + 1].surface == "日", let ending = dayEnding(words, index, listed) {
                all = days[number] == ending ? [ending] : all.filter { $0.hasSuffix(ending) }
            } else {
                all.removeAll { $0.contains("よっ") }
            }
            // « じゅっかい », mais « じゅうご » : devant une unité, dix et cent ne se raccourcissent pas.
            if number > 9, index + 1 < words.count, let unit = value(ofNumber: words[index + 1].surface), unit < 10 { all.removeAll { $0.hasSuffix("っ") } }
            return word.surface.contains(where: ReadingCheck.isKanji) ? all : all + [word.surface, ""]
        }
        if word.surface == "日", index > 0 {
            if previous.hasSuffix("曜") { return ["び"] }
            if value(ofNumber: previous) != nil { return [dayEnding(words, index - 1, listed) == nil ? "にち" : "か"] }
            return [word.reading, "び", "にち", "じつ"] + (before == "っ" ? ["ぴ"] : [])
        }
        var all = [word.reading] + (alone[word.surface] ?? []).filter { index == 0 || $0 != "ひと" } + (joined[word.surface] ?? [])
        // Un nom collé change de premier son (« ごみぶくろ ») ; un verbe à la suite ou un mot d'origine chinoise, non : « こんごぶえる », « こじんでき » sont des fautes.
        if index > 0, !word.isVerb, isVoiced(word.surface), let first = word.reading.first {
            all += (voiced[first] ?? []).filter { "ぱぴぷぺぽ".contains($0) ? before == "っ" || before == "ん" : before != "っ" }.map { String($0) + word.reading.dropFirst() }
        }
        if index < words.count - 1, let last = word.reading.last, "きくちつ".contains(last), word.reading.count > 1 { all.append(word.reading.dropLast() + "っ") }
        return all
    }

    /// La fin de lecture que 日 impose au nombre placé devant : « ふつか », « じゅうよっか ». `nil` : lecture ordinaire, et 日 « にち » (十五日, 2、3日).
    private static func dayEnding(_ words: [Word], _ index: Int, _ listed: String) -> String? {
        guard let number = value(ofNumber: words[index].surface) else { return nil }
        if number % 10 == 4 { return days[4] }
        return value(ofNumber: index > 0 ? words[index - 1].surface : listed) == nil ? days[number] : nil
    }

    /// Une autre lecture juste, que l'analyseur ne choisit pas : 私 « わたし », là où il dit « わたくし ».
    static func isKnown(_ surface: String, _ reading: String) -> Bool { alone[surface]?.contains(reading) ?? false }

    /// 分 après un nombre : 20分 « にじゅっぷん », 15分 « じゅうごふん », 3分の1 « さんぶんのいち ». L'IA confond ces trois lectures, la langue non ;
    /// seuls 4分 et 8分 en ont deux. `nil` : `number` n'est pas un nombre.
    static func minutes(after number: String, heard: String, before next: Substring) -> String? {
        guard let value = value(ofNumber: number) else { return nil }
        if next.first == "の", next.dropFirst().first?.isNumber == true { return "ぶん" }
        return [2, 5, 7, 9].contains(value % 10) || [4, 8].contains(value % 10) && heard == "ふん" ? "ふん" : "ぷん"
    }

    private static func isVoiced(_ surface: String) -> Bool {
        surface.contains { !ReadingCheck.isKanji($0) } || surface.count == 1 && !"的性感半化者館機品費室式店点線席後".contains(surface)
            || ["会社", "不足", "時計", "気味", "菓子", "甲斐", "布団", "砂糖", "化粧", "日和"].contains(surface)
    }

    private static let alone = ["人": ["ひと", "じん", "にん"], "日": ["にち"], "分": ["ふん", "ぷん", "ぶん"], "日本": ["にほん"], "私": ["わたし"], "明日": ["あした"], "今日": ["きょう"], "一日": ["いちにち"], "何": ["なに", "なん"],
                                "母": ["かあ"], "父": ["とう"], "弟": ["おとうと"], "命": ["いのち"], "意地悪": ["いじわる"], "気味": ["ぎみ"], "富士山": ["ふじさん"], "二十歳": ["はたち"],
                                "依存": ["いぞん", "いそん"], "既存": ["きぞん", "きそん"], "共存": ["きょうぞん", "きょうそん"], "残存": ["ざんぞん", "ざんそん"], "寄贈": ["きぞう", "きそう"],
                                "情緒": ["じょうちょ", "じょうしょ"], "女王": ["じょおう", "じょうおう"], "洗濯機": ["せんたくき", "せんたっき"], "水族館": ["すいぞくかん", "すいぞっかん"]]
    private static let days = [2: "ふつ", 3: "みっ", 4: "よっ", 5: "いつ", 6: "むい", 7: "なの", 8: "よう", 9: "ここの", 10: "とお", 20: "はつ"]
    private static let joined = ["中": ["じゅう"], "大": ["おお"], "山": ["さん"]]
    private static let voiced: [Character: [Character]] = ["か": ["が"], "き": ["ぎ"], "く": ["ぐ"], "け": ["げ"], "こ": ["ご"], "さ": ["ざ"], "し": ["じ"], "す": ["ず"], "せ": ["ぜ"], "そ": ["ぞ"],
                                                           "た": ["だ"], "ち": ["ぢ", "じ"], "つ": ["づ", "ず"], "て": ["で"], "と": ["ど"], "は": ["ば", "ぱ"], "ひ": ["び", "ぴ"], "ふ": ["ぶ", "ぷ"],
                                                           "へ": ["べ", "ぺ"], "ほ": ["ぼ", "ぽ"]]

    /// « 30 », « 四 », « 二十 ». `nil` : ce n'est pas un nombre.
    private static func value(ofNumber text: String) -> Int? {
        guard !text.isEmpty, text.count < 13, text.allSatisfy(\.isNumber) else { return nil }
        let digits = text.compactMap(\.wholeNumberValue)
        guard digits.count == text.count else { return nil }
        if digits.allSatisfy({ $0 < 10 }) { return digits.reduce(0) { $0 * 10 + $1 } }
        return total(digits)
    }

    /// « さんじゅっ » : 30. `nil` : ce n'est pas la lecture d'un nombre.
    private static func value(ofReading text: String) -> Int? {
        var rest = Substring(text), numbers: [Int] = []
        while !rest.isEmpty {
            guard let sound = sounds.first(where: { rest.hasPrefix($0.sound) }) else { return nil }
            numbers.append(sound.value)
            rest = rest.dropFirst(sound.sound.count)
            if sound.value > 9, sound.sound.hasSuffix("っ"), !rest.isEmpty { return nil }
        }
        return total(numbers)
    }

    /// 2, 100, 5 : 205. Deux unités de suite ne font pas un nombre.
    private static func total(_ numbers: [Int]) -> Int? {
        var out = 0, block = 0, unit: Int?
        for number in numbers {
            if number < 10 {
                guard unit == nil else { return nil }
                unit = number
            } else if number < 10_000 { (block, unit) = (block + (unit ?? 1) * number, nil) } else { (out, block, unit) = (out + max(block + (unit ?? 0), 1) * number, 0, nil) }
        }
        return out + block + (unit ?? 0)
    }

    /// Le plus long d'abord : « しち » avant « し ».
    private static let sounds: [(sound: String, value: Int)] = [
        ("れい", 0), ("ぜろ", 0), ("いち", 1), ("いっ", 1), ("ひと", 1), ("ふた", 2), ("さん", 3), ("よん", 4), ("よっ", 4), ("ろく", 6), ("ろっ", 6), ("なな", 7), ("しち", 7), ("はち", 8), ("はっ", 8), ("きゅう", 9),
        ("じゅう", 10), ("じゅっ", 10), ("じっ", 10), ("ひゃく", 100), ("びゃく", 100), ("ぴゃく", 100), ("ひゃっ", 100), ("せん", 1000), ("ぜん", 1000), ("まん", 10_000),
        ("に", 2), ("よ", 4), ("し", 4), ("ご", 5), ("く", 9)]
}
