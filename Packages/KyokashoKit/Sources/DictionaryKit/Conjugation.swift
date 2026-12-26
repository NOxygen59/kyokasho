// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import YomitanKit

/// Formes d'un verbe ou d'un adjectif en い, pour l'onglet « Formes » de la fiche. Construites depuis la classe donnée par le
/// dictionnaire (`rules`) ; sans classe sûre, aucune forme : mieux vaut pas d'onglet qu'une forme fausse.
public struct Conjugation: Equatable, Sendable {
    /// Une forme et sa lecture : 来ない se lit こない, pas くない.
    public struct Form: Hashable, Sendable {
        public let text: String, reading: String

        init(_ text: String, _ reading: String) { self.text = text; self.reading = reading }
        static func + (form: Form, suffix: String) -> Form { Form(form.text + suffix, form.reading + suffix) }
        func dropLast(_ count: Int = 1) -> Form { Form(String(text.dropLast(count)), String(reading.dropLast(count))) }
        func hasSuffix(_ suffix: String) -> Bool { text.hasSuffix(suffix) && reading.hasSuffix(suffix) }
    }

    public enum Kind: Sendable, CaseIterable {
        case present, past, te, progressive, desire, potential, passive, causative, ba, tara, volitional, imperative, request, adverb
    }

    /// `polite` : la même chose en plus poli, quand elle s'emploie.
    public struct Cell: Equatable, Sendable {
        public let plain: Form, polite: Form?

        /// Le texte touché dans le livre est une de ces formes.
        func contains(_ text: String) -> Bool { [plain, polite].contains { $0?.text == text || $0?.reading == text } }
    }

    public struct Row: Equatable, Sendable {
        public let kind: Kind, yes: Cell?, no: Cell?
    }

    public let rows: [Row]

    /// `nil` : ni verbe ni adjectif en い, ou une classe que cette table ne sait pas conjuguer sans erreur.
    public init?(_ term: TermResult) {
        self.init(expression: term.expression, reading: term.reading, classes: term.definitions.flatMap(Self.classes))
    }

    /// Classes données par un dictionnaire. `rules` ne dit rien de 固定, 施工 ou いい : Jitendex les range dans le texte de la
    /// définition (`code`), JMdict dans ses étiquettes (vérifié dans les dictionnaires du catalogue le 26/12/2026).
    private static func classes(of definition: TermResult.Definition) -> [String] {
        var found = definition.rules + definition.tags.map(\.name)
        for code in ["vs", "vs-s", "adj-ix", "v1-s", "v5aru", "v5k-s", "v5r-i", "v5u-s"] where definition.glossaryJSON.contains("\"code\":\"\(code)\"") { found.append(code) }
        return found
    }

    /// Deux classes qui ne donnent pas les mêmes formes (きる : 着る ou 切る) : rien, plutôt que les formes d'un autre mot.
    public init?(expression: String, reading: String, classes: [String]) {
        let word = Form(expression, reading.isEmpty ? expression : reading)
        let tables: [[Row]] = Set(classes).compactMap { name in
            switch name {
            // Un dictionnaire précise parfois la classe (« v5r », « v1-s ») : la famille suffit.
            case _ where name.hasPrefix("v5"): return Self.godan(word, classes)
            case _ where name.hasPrefix("v1"): return Self.ichidan(word, classes)
            case "vk": return Self.kuru(word)
            case "vs", "vs-i":
                // 相半ばする, 愛する : mélange deux conjugaisons (愛さない, 達しない).
                return classes.contains("vs-s") ? nil : Self.suru(word)
            case "adj-i", "adj-ix": return Self.adjective(word)
            default: return nil
            }
        }
        guard let first = tables.first, tables.allSatisfy({ $0 == first }) else { return nil }
        rows = first
    }

    // MARK: Verbes

    /// Ce dont toutes les formes d'un verbe se déduisent.
    private struct Stems {
        var negative: Form, masu: Form, te: Form, ta: Form, ba: Form
        /// Radicaux des verbes dérivés, qui se conjuguent tous comme 食べる.
        var potential: Form?, passive: Form, causative: Form
        var volitional: Form, imperative: Form
    }

    /// `classes` : `v5k-s` (うまくいく → うまくいった), `v5u-s` (問う → 問うた), `v5aru` (くださる → くださいます) et `v5r-i` (ある → ない) sont irrégulières. La graphie
    /// prend le relais quand le dictionnaire ne donne que la famille.
    private static func godan(_ word: Form, _ classes: [String]) -> [Row]? {
        let table: [Character: (a: String, i: String, e: String, o: String, te: String, ta: String)] = [
            "う": ("わ", "い", "え", "お", "って", "った"), "く": ("か", "き", "け", "こ", "いて", "いた"),
            "ぐ": ("が", "ぎ", "げ", "ご", "いで", "いだ"), "す": ("さ", "し", "せ", "そ", "して", "した"),
            "つ": ("た", "ち", "て", "と", "って", "った"), "ぬ": ("な", "に", "ね", "の", "んで", "んだ"),
            "ぶ": ("ば", "び", "べ", "ぼ", "んで", "んだ"), "む": ("ま", "み", "め", "も", "んで", "んだ"),
            "る": ("ら", "り", "れ", "ろ", "って", "った"),
        ]
        guard let last = word.text.last, word.reading.last == last, let kana = table[last] else { return nil }
        // ござる ne s'emploie qu'en ございます : ni « vouloir », ni ordre.
        if word.reading.hasSuffix("ござる") { return nil }
        let base = word.dropLast()
        var stems = Stems(negative: base + kana.a, masu: base + kana.i, te: base + kana.te, ta: base + kana.ta, ba: base + (kana.e + "ば"),
                          potential: base + kana.e, passive: base + (kana.a + "れ"), causative: base + (kana.a + "せ"),
                          volitional: base + (kana.o + "う"), imperative: base + kana.e)
        // Aucun autre verbe du catalogue ne finit par いく ou ゆく en kana (vérifié le 26/12/2026).
        if classes.contains("v5k-s") || ["行く", "逝く", "往く", "征く", "いく", "ゆく"].contains(where: word.text.hasSuffix) {
            var go = base
            if word.reading.hasSuffix("ゆく") {
                // ゆく emprunte いって, いった (連れてゆく → 連れていって) ; 消えゆく, 去りゆく, littéraires, n'ont pas de forme en て sûre.
                let before = word.reading.dropLast(2)
                guard before.isEmpty || (before != "しに" && "てでがにをへ".contains(before.last!)) else { return nil }
                go = Form(word.text.hasSuffix("ゆく") ? word.text.dropLast(2) + "い" : base.text, before + "い")
            }
            stems.te = go + "って"; stems.ta = go + "った"
        } else if classes.contains("v5u-s") || ["問う", "請う", "乞う"].contains(where: word.text.hasSuffix) {
            stems.te = word + "て"; stems.ta = word + "た"
        } else if classes.contains("v5aru") || ["いらっしゃる", "おっしゃる", "くださる", "なさる"].contains(where: word.reading.hasSuffix) {
            stems.masu = base + "い"; stems.imperative = base + "い"
        } else if classes.contains("v5r-i") || word.reading == "ある" || word.reading.hasSuffix("がある") {
            return aru(word, stems)
        }
        if ["わかる", "できる"].contains(word.reading) { stems.potential = nil }
        return verb(word, stems)
    }

    private static func ichidan(_ word: Form, _ classes: [String]) -> [Row]? {
        // 起こり得る se lit うる ou える, mais son négatif toujours えない : la lecture うる n'a pas de table ici.
        guard word.hasSuffix("る"), word.text.count > 1, !(word.text.hasSuffix("得る") && word.reading.hasSuffix("うる")) else { return nil }
        let base = word.dropLast()
        // くれる s'ordonne くれ ; 暮れる et ふくれる, eux, sont réguliers.
        let give = classes.contains("v1-s") || word.text == "くれる" || word.text.hasSuffix("てくれる")
        return verb(word, Stems(negative: base, masu: base, te: base + "て", ta: base + "た", ba: base + "れば",
                                potential: word.reading == "できる" ? nil : base + "られ", passive: base + "られ", causative: base + "させ",
                                volitional: base + "よう", imperative: give ? base : base + "ろ"))
    }

    private static func kuru(_ word: Form) -> [Row]? {
        guard word.reading.hasSuffix("くる"), word.text.hasSuffix("来る") || word.text.hasSuffix("くる") else { return nil }
        let base = word.dropLast(2), written = word.text.hasSuffix("来る")
        func form(_ kana: String) -> Form { Form(base.text + (written ? "来" : kana), base.reading + kana) }
        return verb(word, Stems(negative: form("こ"), masu: form("き"), te: form("き") + "て", ta: form("き") + "た", ba: form("く") + "れば",
                                potential: form("こ") + "られ", passive: form("こ") + "られ", causative: form("こ") + "させ",
                                volitional: form("こ") + "よう", imperative: form("こ") + "い"))
    }

    /// する, et les noms qui se font verbe avec lui (固定 → 固定する).
    private static func suru(_ word: Form) -> [Row]? {
        let base: Form
        if word.hasSuffix("する") {
            base = word.dropLast(2)
            // 愛する, 達する… : un seul kanji devant する mélange deux conjugaisons (愛さない, 達しない).
            if let last = base.text.last, JapaneseText.isKanji(last), !(base.text.dropLast().last.map(JapaneseText.isKanji) ?? false) { return nil }
            // 気がする, 音がする : ni « pouvoir », ni « faire faire », ni ordre.
            if base.text.hasSuffix("が") { return nil }
        } else if ["す", "する", "ずる"].contains(where: word.reading.hasSuffix) {
            return nil // 愛す, 為る, 論ずる : déjà des verbes, d'une autre classe
        } else { base = word }
        return verb(base + "する", Stems(negative: base + "し", masu: base + "し", te: base + "して", ta: base + "した", ba: base + "すれば",
                                       potential: base + "でき", passive: base + "され", causative: base + "させ",
                                       volitional: base + "しよう", imperative: base + "しろ"))
    }

    private static func verb(_ word: Form, _ stems: Stems) -> [Row] {
        /// Un verbe dérivé (radical + る), comme 塗れる ou 塗られる.
        func derived(_ kind: Kind, _ stem: Form) -> Row {
            Row(kind: kind, yes: Cell(plain: stem + "る", polite: stem + "ます"), no: Cell(plain: stem + "ない", polite: stem + "ません"))
        }
        return [
            Row(kind: .present, yes: Cell(plain: word, polite: stems.masu + "ます"), no: Cell(plain: stems.negative + "ない", polite: stems.masu + "ません")),
            Row(kind: .past, yes: Cell(plain: stems.ta, polite: stems.masu + "ました"), no: Cell(plain: stems.negative + "なかった", polite: stems.masu + "ませんでした")),
            Row(kind: .te, yes: Cell(plain: stems.te, polite: nil), no: Cell(plain: stems.negative + "ないで", polite: nil)),
            derived(.progressive, stems.te + "い"),
            Row(kind: .desire, yes: Cell(plain: stems.masu + "たい", polite: stems.masu + "たいです"), no: Cell(plain: stems.masu + "たくない", polite: stems.masu + "たくないです")),
            stems.potential.map { derived(.potential, $0) },
            derived(.passive, stems.passive),
            derived(.causative, stems.causative),
            Row(kind: .ba, yes: Cell(plain: stems.ba, polite: nil), no: Cell(plain: stems.negative + "なければ", polite: nil)),
            Row(kind: .tara, yes: Cell(plain: stems.ta + "ら", polite: stems.masu + "ましたら"), no: Cell(plain: stems.negative + "なかったら", polite: stems.masu + "ませんでしたら")),
            Row(kind: .volitional, yes: Cell(plain: stems.volitional, polite: stems.masu + "ましょう"), no: nil),
            Row(kind: .imperative, yes: Cell(plain: stems.imperative, polite: stems.masu + "なさい"), no: Cell(plain: word + "な", polite: nil)),
            Row(kind: .request, yes: Cell(plain: stems.te + "ください", polite: nil), no: Cell(plain: stems.negative + "ないでください", polite: nil)),
        ].compactMap { $0 }
    }

    /// ある, 可能性がある : son négatif est ない, et il ne se commande, ne se peut ni ne se subit.
    private static func aru(_ word: Form, _ stems: Stems) -> [Row] {
        let none = word.dropLast(2)
        return [
            Row(kind: .present, yes: Cell(plain: word, polite: stems.masu + "ます"), no: Cell(plain: none + "ない", polite: stems.masu + "ません")),
            Row(kind: .past, yes: Cell(plain: stems.ta, polite: stems.masu + "ました"), no: Cell(plain: none + "なかった", polite: stems.masu + "ませんでした")),
            Row(kind: .te, yes: Cell(plain: stems.te, polite: nil), no: Cell(plain: none + "なくて", polite: nil)),
            Row(kind: .ba, yes: Cell(plain: stems.ba, polite: nil), no: Cell(plain: none + "なければ", polite: nil)),
            Row(kind: .tara, yes: Cell(plain: stems.ta + "ら", polite: stems.masu + "ましたら"), no: Cell(plain: none + "なかったら", polite: stems.masu + "ませんでしたら")),
        ]
    }

    // MARK: Adjectifs

    private static func adjective(_ word: Form) -> [Row]? {
        guard word.hasSuffix("い"), word.text.count > 1 else { return nil }
        var base = word.dropLast()
        // いい se conjugue sur よい : よくない, よかった. 良い lu いい aussi ; かわいい, lui, est régulier.
        if word.reading == "いい" || word.reading.hasSuffix("いい") && ["いい", "良い", "好い"].contains(where: word.text.hasSuffix) && !regularII.contains(where: word.text.hasSuffix) {
            base = Form(word.text.hasSuffix("いい") ? String(word.text.dropLast(2)) + "よ" : base.text, String(word.reading.dropLast(2)) + "よ")
        }
        func pair(_ kind: Kind, _ yes: Form, _ no: Form, polite: Bool) -> Row {
            Row(kind: kind, yes: Cell(plain: yes, polite: polite ? yes + "です" : nil), no: Cell(plain: no, polite: polite ? no + "です" : nil))
        }
        return [
            pair(.present, word, base + "くない", polite: true), pair(.past, base + "かった", base + "くなかった", polite: true),
            pair(.te, base + "くて", base + "くなくて", polite: false), pair(.ba, base + "ければ", base + "くなければ", polite: false),
            pair(.tara, base + "かったら", base + "くなかったら", polite: false),
            Row(kind: .adverb, yes: Cell(plain: base + "く", polite: nil), no: nil),
        ]
    }

    /// Écrits en いい sans être le mot いい.
    private static let regularII = ["かわいい", "可愛いい"]
}
