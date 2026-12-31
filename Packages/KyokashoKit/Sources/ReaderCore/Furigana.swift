// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Lectures (furigana) des kanji d'un texte, avec l'analyseur japonais intégré au système
/// (`CFStringTokenizer`, hors ligne). Seuls les groupes de kanji reçoivent une lecture :
/// 食べ物 → 食[た] べ 物[もの], 読む → 読[よ] む.
public enum Furigana {
    public struct Ruby: Equatable, Sendable {
        /// Caractères (graphèmes) du texte couverts par la lecture.
        public var range: Range<Int>
        /// Même zone en UTF-16 (index de `NSString`, ceux de `PDFPage.characterBounds`).
        public var utf16: NSRange
        public var reading: String
    }

    /// Lectures fausses connues de l'analyseur (mot entier → lecture). 私 : seulement le mot seul, que les deux analyseurs
    /// lisent toujours « わたくし » ; 私立, 私有, 私物… sont pour eux d'autres mots et gardent « し ».
    static let corrections: [String: String] = ["日本": "にほん", "日本語": "にほんご", "日本人": "にほんじん", "私": "わたし", "言う": "いう"]

    /// お母さん, 兄ちゃん : les deux analyseurs donnent la lecture du mot seul (はは, あに).
    private static let beforeSan = ["母": "かあ", "父": "とう", "兄": "にい", "姉": "ねえ", "祖母": "ばあ", "祖父": "じい"]

    /// Analyseur morphologique installé (MeCab + UniDic) : mots (zone UTF-16) et lecture en hiragana selon le
    /// contexte. `nil` : analyseur du système (`CFStringTokenizer`), moins juste.
    /// Lu depuis les fils de dessin de PDFKit, écrit sur le fil principal : protégé par un verrou.
    public static var analyzer: (@Sendable (String) -> [(range: NSRange, reading: String)])? {
        get { analyzerLock.withLock { storedAnalyzer } }
        set { analyzerLock.withLock { storedAnalyzer = newValue } }
    }
    private static let analyzerLock = NSLock()
    nonisolated(unsafe) private static var storedAnalyzer: (@Sendable (String) -> [(range: NSRange, reading: String)])?

    // FDR-N : même contrôle MeCab / dictionnaire pour les furigana de la page (le dictionnaire est dans l'app : passer un second analyseur ou un callback). Voir § 6 Fiabilité N.
    public static func rubies(for text: String) -> [Ruby] {
        let ns = text as NSString
        guard ns.length > 0, text.contains(where: isKanji) else { return [] }
        // Index UTF-16 → index de graphème (les boîtes OCR sont par graphème).
        var graphemeAt = [Int](repeating: 0, count: ns.length + 1)
        var g = 0, u = 0
        for c in text {
            let n = c.utf16.count
            for k in 0..<n { graphemeAt[u + k] = g }
            u += n; g += 1
        }
        graphemeAt[ns.length] = g

        // Mots + lectures : MeCab s'il est installé, sinon l'analyseur du système.
        var words: [(range: NSRange, reading: String)] = []
        if let analyzer {
            words = analyzer(text)
        } else {
            let tokenizer = CFStringTokenizerCreate(nil, text as CFString, CFRange(location: 0, length: ns.length),
                                                    kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
            while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
                let r = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                let surface = ns.substring(with: NSRange(location: r.location, length: r.length))
                guard surface.contains(where: isKanji) else { continue }
                if let fixed = corrections[surface] {
                    words.append((NSRange(location: r.location, length: r.length), fixed))
                } else if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
                          let kana = latin.applyingTransform(.latinToHiragana, reverse: false), kana.allSatisfy(isKana) {
                    words.append((NSRange(location: r.location, length: r.length), kana))
                }
            }
        }
        var result: [Ruby] = []
        for (nr, reading) in words where nr.location >= 0 && NSMaxRange(nr) <= ns.length {
            let r = CFRange(location: nr.location, length: nr.length)
            let surface = ns.substring(with: nr)
            let reading = corrections[surface] ?? reading
            guard surface.contains(where: isKanji), !reading.isEmpty, reading.allSatisfy(isKana) else { continue }
            for (sub, kana) in align(surface, reading) {
                let start = r.location + utf16Offset(surface, sub.lowerBound)
                let end = r.location + utf16Offset(surface, sub.upperBound)
                let zone = NSRange(location: start, length: end - start)
                let family = beforeSan[ns.substring(with: zone)].flatMap { name in ["さん", "ちゃん", "さま", "様"].contains(where: ns.substring(from: end).hasPrefix) ? name : nil }
                result.append(Ruby(range: graphemeAt[start]..<graphemeAt[end], utf16: zone, reading: family ?? kana))
            }
        }
        return result
    }

    /// Bouts entiers que l'analyseur lit mal sans phrase autour (« 〜間に », « 〜末に »…).
    private static let alone: [String: String] = ["間": "あいだ", "間に": "あいだに", "末": "すえ", "末に": "すえに", "体": "からだ", "者": "もの", "上手": "じょうず",
                                                  "的": "てき", "術": "すべ", "塗れ": "まみれ", "風に": "ふうに", "瞬": "しゅん", "時": "とき", "方": "かた",
                                                  "中": "ちゅう", "何": "なに", "分": "ふん", "耐": "た"]
    /// Les mêmes erreurs au milieu d'un bout.
    private static let inside: [(String, String)] = [
        ("日本人", "にほんじん"), ("世界中", "せかいじゅう"), ("年中", "ねんじゅう"), ("受身形", "うけみけい"), ("九時", "くじ"), ("何か", "なにか"), ("何も", "なにも"),
        ("何を", "なにを"), ("何が", "なにが"), ("何は", "なには"), ("何につけ", "なににつけ"), ("何にも", "なににも"), ("来ること", "くること"), ("来ようが", "こようが"),
        ("話させる", "はなさせる"), ("出させる", "でさせる"), ("欲しがる", "ほしがる"), ("得がたい", "えがたい"), ("堪える", "たえる"), ("堪えません", "たえません"), ("術がない", "すべがない"), ("畏る", "おそる"),
    ]

    /// Lectures d'un titre, d'une construction ou d'une explication : chaque bout de japonais est lu seul, le français autour trompe l'analyseur.
    public static func labelRubies(_ text: String) -> [Ruby] {
        let chars = Array(text)
        var out: [Ruby] = [], start = 0
        while start < chars.count {
            guard isJapanese(chars[start]) else { start += 1; continue }
            let end = chars[start...].firstIndex { !isJapanese($0) } ?? chars.count
            let run = Array(chars[start..<end]), word = String(run.drop { "〜～".contains($0) })
            var found = rubies(for: String(run)).map { ($0.range, $0.reading) }
            for (key, reading) in alone[word].map({ [(word, $0)] }) ?? inside {
                for at in run.indices where run[at...].starts(with: key) {
                    let zone = at ..< at + key.count
                    // 何か月, 何か国語 : un compteur garde なん. 日本人形 : une lecture qui dépasse est celle d'un autre mot.
                    if key == "何か", zone.upperBound < run.count, "月国所年条".contains(run[zone.upperBound]) { continue }
                    if found.contains(where: { $0.0.overlaps(zone) && $0.0.clamped(to: zone) != $0.0 }) { continue }
                    found.removeAll { $0.0.overlaps(zone) }
                    found += align(key, reading).map { ($0.lowerBound + at ..< $0.upperBound + at, $1) }
                }
            }
            for (range, reading) in found.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
                let range = range.lowerBound + start ..< range.upperBound + start
                out.append(Ruby(range: range, utf16: NSRange(location: String(chars[..<range.lowerBound]).utf16.count, length: String(chars[range]).utf16.count), reading: reading))
            }
            start = end
        }
        return out
    }

    /// Un morceau de texte et sa lecture, vide sous les kana.
    public struct Piece: Equatable, Sendable {
        public var text: String
        public var reading = ""
        public var isStruck = false
    }

    /// Le texte en mots que rien ne coupe, pour passer à la ligne entre eux. Une phrase japonaise n'a pas d'espaces : elle se coupe avant un kanji.
    /// « ~~ます~~ » : ます est barré.
    public static func words(_ text: String, _ rubies: [(range: Range<Int>, reading: String)]) -> [[Piece]] {
        let chars = Array(text), starts = Dictionary(rubies.map { ($0.range.lowerBound, $0) }) { first, _ in first }
        var words: [[Piece]] = [[]], isStruck = false, isLong = false, i = 0
        func add(_ value: String) {
            if let last = words[words.count - 1].last, last.reading.isEmpty, last.isStruck == isStruck {
                words[words.count - 1][words[words.count - 1].count - 1].text += value
            } else { words[words.count - 1].append(Piece(text: value, isStruck: isStruck)) }
        }
        while i < chars.count {
            if i == 0 || chars[i - 1].isWhitespace { isLong = chars[i...].prefix { !$0.isWhitespace }.count > 12 }
            if chars[i] == "~", i + 1 < chars.count, chars[i + 1] == "~" { isStruck.toggle(); i += 2; continue }
            if let ruby = starts[i], ruby.range.upperBound <= chars.count {
                if isLong, let last = words[words.count - 1].last, last.reading.isEmpty, let end = last.text.last, !"（「『([«“〜～".contains(end) { words.append([]) }
                words[words.count - 1].append(Piece(text: String(chars[ruby.range]), reading: ruby.reading, isStruck: isStruck))
                i = ruby.range.upperBound
            } else if chars[i].isWhitespace, chars[i] != "\u{00A0}", chars[i] != "\u{202F}" {
                add("\u{00A0}")
                words.append([])
                i += 1
            } else { add(String(chars[i])); i += 1 }
        }
        return words.filter { !$0.isEmpty }
    }

    /// Conserve la lecture fournie, sinon propose une lecture locale. Si des kanji restent, renvoie une chaîne vide.
    public static func completeReading(for term: String, preferred: String?) -> String {
        completeReading(for: term, preferred: preferred, makeRubies: rubies(for:))
    }

    static func completeReading(for term: String, preferred: String?, makeRubies: (String) -> [Ruby]) -> String {
        if let preferred, !preferred.isEmpty { return preferred }
        let result = NSMutableString(string: term)
        for ruby in makeRubies(term).sorted(by: { $0.utf16.location > $1.utf16.location }) {
            result.replaceCharacters(in: ruby.utf16, with: ruby.reading)
        }
        let reading = (result as String).applyingTransform(.hiraganaToKatakana, reverse: true) ?? ""
        return reading.contains(where: isKanji) ? "" : reading
    }

    /// Découpe la lecture d'un mot entre ses groupes de kanji (les kana du mot servent de repères).
    /// Renvoie des plages de graphèmes du mot. Si l'alignement échoue : une lecture pour tout le mot
    /// s'il n'a que des kanji, sinon rien (mieux vaut pas de furigana qu'un furigana à cheval sur les kana).
    public static func align(_ surface: String, _ reading: String) -> [(Range<Int>, String)] {
        let chars = Array(surface)
        var groups: [(range: Range<Int>, kanji: Bool)] = []
        for (i, c) in chars.enumerated() {
            let k = isKanji(c)
            if let last = groups.last, last.kanji == k {
                groups[groups.count - 1].range = last.range.lowerBound..<(i + 1)
            } else {
                groups.append((i..<(i + 1), k))
            }
        }
        let pattern = "^" + groups.map { group -> String in
            if group.kanji { return "(.+?)" }
            let kana = String(chars[group.range]).applyingTransform(.hiraganaToKatakana, reverse: true) ?? ""
            return NSRegularExpression.escapedPattern(for: kana)
        }.joined() + "$"
        let whole = groups.count == 1 && groups[0].kanji ? [(0..<chars.count, reading)] : []
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: reading, range: NSRange(location: 0, length: (reading as NSString).length))
        else { return whole }
        var out: [(Range<Int>, String)] = []
        var capture = 1
        for group in groups where group.kanji {
            let range = match.range(at: capture)
            capture += 1
            guard range.location != NSNotFound else { return whole }
            out.append((group.range, (reading as NSString).substring(with: range)))
        }
        return out
    }

    private static func utf16Offset(_ s: String, _ grapheme: Int) -> Int {
        s.prefix(grapheme).utf16.count
    }

    public static func isKanji(_ c: Character) -> Bool {
        c.unicodeScalars.contains { s in
            (0x4E00...0x9FFF).contains(s.value) || (0x3400...0x4DBF).contains(s.value)
                || (0xF900...0xFAFF).contains(s.value) || (0x20000...0x2FA1F).contains(s.value)
                || s.value == 0x3005 || s.value == 0x3006 || s.value == 0x30F6  // 々 〆 ヶ
        }
    }

    private static func isJapanese(_ c: Character) -> Bool {
        isKanji(c) || isKana(c) || "〜～".contains(c) || c.unicodeScalars.allSatisfy { (0x30A1...0x30FA).contains($0.value) }
    }

    static func isKana(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) || $0.value == 0x30FC }
    }
}
