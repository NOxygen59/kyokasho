// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Contrôle d'une phrase par la ligne de lecture que le manuel imprime dessous : les kana des deux lignes doivent être les mêmes,
/// et chaque suite de kanjis reçoit ce qui reste. Une faute de lecture de l'IA casse presque toujours cet accord ; quand il tient,
/// il donne aussi les furigana, sans dictionnaire.
public enum ReadingCheck {
    /// Une suite de kanjis (ou de chiffres, ou de lettres) et sa lecture. Positions en caractères dans la phrase.
    public struct Ruby: Codable, Hashable, Sendable {
        public let start, end: Int
        public let reading: String
        public var range: Range<Int> { start..<end }
        public init(start: Int, end: Int, reading: String) { self.start = start; self.end = end; self.reading = reading }
    }

    /// `nil` : les deux lignes ne disent pas la même chose. `reading` : en kana, ou en lettres latines comme dans certains manuels.
    public static func rubies(_ sentence: String, reading: String) -> [Ruby]? {
        let latin = !reading.unicodeScalars.contains { isKana($0) }
        var sound: [Character] = [], stops: Set<Int> = [], gaps: Set<Int> = []
        for part in reading.components(separatedBy: pauses) {
            for word in part.components(separatedBy: .whitespacesAndNewlines) {
                let start = sound.count, added = Array(simplified(latin ? kana(fromLatin: word) : word, latin: latin, after: sound.last))
                sound += added
                // Une ligne en kana met aussi des espaces au milieu des mots (« らい げつ ») ; en lettres latines, un espace sépare deux mots,
                // comme autour d'un chiffre ou d'une lettre, qui se lit tel quel (« A こく »).
                if latin || (!added.isEmpty && added.allSatisfy(\.isASCII)) { gaps.formUnion([start, sound.count]) }
            }
            stops.insert(sound.count)
        }
        guard !sound.isEmpty else { return nil }
        let runs = runs(sentence, latin: latin)
        // « 来月、国に帰る » : sans kana entre eux, seule la virgule de la ligne de lecture, ou à défaut un espace, dit où finit 来月.
        func meetsNext(_ index: Int) -> Bool { index + 1 < runs.count && runs[index].kana == nil && runs[index + 1].kana == nil }
        // « 90 » écrit « 90 » dans la ligne de lecture ne peut être que lui : 大阪 ne prend pas sa place.
        let characters = Array(sentence)
        func isSame(_ a: Character, _ b: Character) -> Bool { a.lowercased() == b.lowercased() }
        let literals = runs.map { run -> [Character]? in
            let text = characters[run.range].filter { !$0.isWhitespace }
            return run.kana == nil && !text.isEmpty && text.allSatisfy(\.isASCII) && sound.indices.contains { sound[$0...].starts(with: text, by: isSame) } ? text : nil
        }
        // En kana, « お » n'est pas « を » : 顔を lu « かおを » ne perd pas son お. Une ligne qui écrit « ふくそうお » se lit au second essai.
        var isLoose = latin
        // Positions déjà essayées sans succès : une phrase fautive ne fait pas exploser la recherche.
        var failed: Set<Int> = [], found: [Range<Int>?] = Array(repeating: nil, count: runs.count)
        func place(_ index: Int, _ start: Int) -> Bool {
            guard index < runs.count else { return start == sound.count }
            let key = index * (sound.count + 1) + start
            guard !failed.contains(key) else { return false }
            let run = runs[index]
            if let kana = run.kana {
                if sound[start...].starts(with: kana, by: { $0 == $1 || isLoose && same($0, $1) }), place(index + 1, start + kana.count) { return true }
            } else if let text = literals[index] {
                if sound[start...].starts(with: text, by: isSame), place(index + 1, start + text.count) {
                    found[index] = start..<(start + text.count)
                    return true
                }
            } else {
                // « 400字 » ne se lit pas seulement « 400 ».
                let hasKanji = characters[run.range].contains(where: isKanji)
                // Aucun caractère ne se lit en plus de huit kana ; au-delà, la ligne a sauté un morceau.
                let longest = min(sound.count - start, (run.range.count) * 8)
                if longest > 0 {
                    let all = Array(1...longest)
                    let lengths = (meetsNext(index) ? all.filter { stops.contains(start + $0) } : []) + (latin || meetsNext(index) ? all.filter { gaps.contains(start + $0) } : []) + all
                    for length in lengths where !(hasKanji && sound[start..<(start + length)].allSatisfy(\.isASCII)) && place(index + 1, start + length) {
                        found[index] = start..<(start + length)
                        return true
                    }
                }
            }
            failed.insert(key)
            return false
        }
        if !place(0, 0) {
            guard !isLoose else { return nil }
            (isLoose, failed) = (true, [])
            guard place(0, 0) else { return nil }
        }
        // « sameに » lu « ちなみに » : un mot en minuscules latines se lit tel quel, ou c'est une faute de l'IA.
        for (run, range) in zip(runs, found) {
            let text = String(characters[run.range])
            if let range, text.contains(where: { $0.isASCII && $0.isLowercase }), text.lowercased().filter({ !$0.isWhitespace }) != String(sound[range]).lowercased() { return nil }
        }
        // Une « lecture » qui contient encore un kanji recopie la phrase : elle ne confirme rien.
        guard !zip(runs, found).contains(where: { run, range in run.kana == nil && range.map { sound[$0].contains(where: isKanji) } ?? false }) else { return nil }
        let unsure = Set(runs.indices.filter { index in meetsNext(index) && found[index].map { !gaps.contains($0.upperBound) && !stops.contains($0.upperBound) } ?? true }.flatMap { [$0, $0 + 1] })
        return runs.indices.compactMap { index in
            let run = runs[index]
            guard !unsure.contains(index), var range = found[index] else { return nil }
            var start = run.range.lowerBound
            // « 4年 » se lit « 4ねん » : le furigana ne va que sur 年.
            while start < run.range.upperBound, !range.isEmpty, !isKanji(characters[start]), characters[start].lowercased() == sound[range.lowerBound].lowercased() {
                start += 1
                range = (range.lowerBound + 1)..<range.upperBound
            }
            let reading = String(sound[range])
            guard start < run.range.upperBound, characters[start..<run.range.upperBound].contains(where: isKanji),
                  !reading.isEmpty, reading.unicodeScalars.allSatisfy(isKana) else { return nil }
            return Ruby(start: start, end: run.range.upperBound, reading: reading)
        }
    }

    /// Une phrase, coupée en suites de kana (à retrouver telles quelles) et suites de kanjis, chiffres ou lettres. La ponctuation tombe.
    private struct Run { var range: Range<Int>, kana: [Character]? }
    private static func runs(_ sentence: String, latin: Bool) -> [Run] {
        var out: [Run] = [], separated = true
        for (index, character) in sentence.enumerated() {
            let simple = simplified(String(character), latin: latin, after: out.last?.kana?.last)
            guard let scalar = simple.unicodeScalars.first else { separated = true; continue } // ponctuation
            let kana = isKana(scalar)
            // Une virgule entre deux suites de kanjis les sépare : chacune garde sa lecture.
            if let last = out.last, (last.kana != nil) == kana, kana || (!separated && last.range.upperBound == index) {
                out[out.count - 1].range = last.range.lowerBound..<(index + 1)
                if kana { out[out.count - 1].kana! += Array(simple) }
            } else {
                out.append(Run(range: index..<(index + 1), kana: kana ? Array(simple) : nil))
            }
            separated = false
        }
        return out
    }

    /// Deux kana qui s'écrivent autrement mais se lisent pareil dans une ligne en lettres latines (particules は, へ, を ; づ, ぢ).
    static func same(_ a: Character, _ b: Character) -> Bool {
        a == b || twins.contains { $0.contains(a) && $0.contains(b) }
    }
    private static let twins: [Set<Character>] = [["は", "わ"], ["へ", "え"], ["を", "お"], ["づ", "ず"], ["ぢ", "じ"]]

    /// Hiragana, sans espace ni ponctuation. En lettres latines, « ケーキ » s'écrit keeki : `ー` devient la voyelle qu'il allonge.
    private static func simplified(_ text: String, latin: Bool, after previous: Character? = nil) -> String {
        var out = ""
        for scalar in hiragana(text).unicodeScalars {
            if scalar == "ー", latin {
                guard let vowel = (out.last ?? previous).map(String.init)?.applyingTransform(.latinToHiragana, reverse: true)?.last, let kana = vowels[vowel] else { continue }
                out.append(kana)
            } else if isKana(scalar) || isWord(scalar) { out.unicodeScalars.append(scalar) }
        }
        return out
    }
    private static let pauses = CharacterSet(charactersIn: "、，,。．.！!？?・「」『』“”\"（）()…")
    private static let vowels: [Character: Character] = ["a": "あ", "i": "い", "u": "う", "e": "え", "o": "お"]

    public static func hiragana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { (0x30A1...0x30F4).contains($0.value) ? Unicode.Scalar($0.value - 0x60)! : $0 }))
    }

    /// « ijou wa » → « いじょうわ ». Mot par mot : collés, « shinseihin o » donnerait « しんせいひの ».
    static func kana(fromLatin text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzāīūēō0123456789'").inverted)
            // « nn » : ん devant な ; sans l'apostrophe, il serait lu っ. « tu » : つ, comme « tsu ».
            .map { $0.replacingOccurrences(of: "nn", with: "n'n").replacingOccurrences(of: "tu", with: "tsu").applyingTransform(.latinToHiragana, reverse: false) ?? $0 }.joined()
    }

    /// Sans ヵ ni ヶ, qui se lisent « か » : « 6ヶ月 » est traité comme un groupe de kanjis.
    static func isKana(_ scalar: Unicode.Scalar) -> Bool { (0x3041...0x3094).contains(scalar.value) || (0x30A1...0x30F4).contains(scalar.value) || scalar == "ー" }
    static func isKanji(_ scalar: Unicode.Scalar) -> Bool {
        (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value) || "々〆ヶヵ".unicodeScalars.contains(scalar)
    }
    static func isKanji(_ character: Character) -> Bool { character.unicodeScalars.contains(where: isKanji) }
    /// Ce qui se lit sans être un kana : kanjis, chiffres, lettres (pleine chasse comprise).
    private static func isWord(_ scalar: Unicode.Scalar) -> Bool { isKanji(scalar) || (scalar.properties.isAlphabetic || scalar.properties.numericType != nil) && !isMarker(scalar) }
    /// « ① », « ② » : le numéro d'une phrase ne se lit pas, et ne tient pas au mot qui le suit.
    static func isMarker(_ scalar: Unicode.Scalar) -> Bool { (0x2460...0x2473).contains(scalar.value) }
}
