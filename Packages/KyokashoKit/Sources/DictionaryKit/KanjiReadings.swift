// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import YomitanKit

/// Lecture de chaque kanji à l'intérieur d'un mot : 天井（てんじょう） se partage en 天 てん et 井 じょう.
///
/// Un mot qui ne se partage pas d'une seule façon (大人, おとな) ne donne rien : une lecture devinée serait apprise fausse.
enum KanjiReadings {
    struct Piece: Equatable {
        let kanji: String
        /// Dans ce mot.
        let reading: String
        /// Lecture du dictionnaire dont elle vient (« ショウ », « つく.る ») ; `nil` : aucune ne correspond.
        let label: String?
    }

    /// - Parameter known: lectures de chaque kanji, comme KANJIDIC les écrit.
    static func pieces(of expression: String, reading: String, known: [String: [String]]) -> [Piece] {
        let segments = JapaneseText.distributeFurigana(expression, reading)
        return segments.indices.flatMap { index -> [Piece] in
            let segment = segments[index]
            var kanji: [String] = []
            for character in segment.text {
                // 々 se lit comme le kanji d'avant.
                guard character != "々" else { if let last = kanji.last { kanji.append(last) }; continue }
                guard JapaneseText.isKanji(character) else { return [] }
                kanji.append(String(character))
            }
            guard !segment.reading.isEmpty, kanji.count == segment.text.count else { return [] }
            let sound = Array(JapaneseText.katakanaToHiragana(segment.reading, keepProlongedSoundMarks: true))
            if kanji.count == 1 {
                let after = index + 1 < segments.count ? segments[index + 1].text : ""
                return [Piece(kanji: kanji[0], reading: String(sound), label: label(String(sound), before: after, among: known[kanji[0]] ?? []))]
            }
            let found = splits(kanji[...], sound[...], known)
            return found.count == 1 ? found[0] : []
        }
    }

    private static func splits(_ kanji: ArraySlice<String>, _ sound: ArraySlice<Character>, _ known: [String: [String]]) -> [[Piece]] {
        guard let first = kanji.first else { return sound.isEmpty ? [[]] : [] }
        // Un kana au moins pour chacun des kanji qui suivent.
        let longest = sound.count - (kanji.count - 1)
        guard longest > 0 else { return [] }
        return (1...longest).flatMap { length -> [[Piece]] in
            let piece = String(sound.prefix(length))
            guard let label = label(piece, among: known[first] ?? []) else { return [] }
            return splits(kanji.dropFirst(), sound.dropFirst(length), known).map { [Piece(kanji: first, reading: piece, label: label)] + $0 }
        }
    }

    /// Lecture du dictionnaire que ce son peut être.
    private static func label(_ piece: String, among labels: [String]) -> String? {
        let piece = unvoiced(piece)
        return labels.first { sounds(of: $0).contains(piece) }
    }

    /// De même, pour un kanji suivi de kana : 生み出す vient de う.む, pas de う.まれる. Aucune terminaison qui aille : une lecture sans
    /// kana (なま dans 生ぬるい), ou rien.
    private static func label(_ piece: String, before kana: String, among labels: [String]) -> String? {
        guard let next = kana.first else { return label(piece, among: labels) }
        func fit(_ label: String) -> Int {
            guard let dot = label.firstIndex(of: ".") else { return 1 }
            let ending = label[label.index(after: dot)...]
            if kana.hasPrefix(ending) { return 3 }
            return ending.first == next || ending.count == 1 && rows.contains { $0.contains(ending) && $0.contains(next) } ? 2 : 0
        }
        let matching = labels.filter { sounds(of: $0).contains(unvoiced(piece)) }
        return matching.map(fit).max().flatMap { best in best == 0 ? nil : matching.first { fit($0) == best } }
    }

    private static let rows = ["かきくけこ", "がぎぐげご", "さしすせそ", "たちつてと", "なにぬねの", "ばびぶべぼ", "まみむめも", "らりるれろ", "わいうえお"]

    /// Sons que prend une lecture : seule, avec ses kana de fin quand ils ne sont pas écrits (か.く : かき dans 書留, あ.げる : あげ),
    /// ou serrée devant une consonne (ガク : がっ dans 学校).
    private static func sounds(of label: String) -> Set<String> {
        let halves = JapaneseText.katakanaToHiragana(label.filter { $0 != "-" }, keepProlongedSoundMarks: true).split(separator: ".").map(String.init)
        guard let stem = halves.first, !stem.isEmpty else { return [] }
        var sounds = [stem]
        if halves.count > 1, let last = halves[1].last {
            let before = stem + halves[1].dropLast()
            if last == "る", halves[1].count > 1 { sounds.append(before) }
            else if let i = zip("うくぐすつぬぶむる", "いきぎしちにびみり").first(where: { $0.0 == last })?.1 { sounds.append(before + String(i)) }
        }
        if stem.count > 1, let last = stem.last, "つちくき".contains(last) { sounds.append(stem.dropLast() + "っ") }
        return Set(sounds.map(unvoiced))
    }

    /// Sans la sonorisation du premier kana : じょう et しょう, べ et へ sont la même lecture dans un mot composé.
    private static func unvoiced(_ sound: String) -> String {
        guard let first = sound.first else { return sound }
        let plain = zip("がぎぐげござじずぜぞだぢづでどばびぶべぼぱぴぷぺぽ", "かきくけこさしすせそたちつてとはひふへほはひふへほ").first { $0.0 == first }?.1
        return String(plain ?? first) + sound.dropFirst()
    }
}
