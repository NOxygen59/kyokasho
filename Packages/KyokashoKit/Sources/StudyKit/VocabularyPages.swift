// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MorphologyKit

/// Mise en page des livres de mots numérotés : un tableau où chaque mot a deux lignes, « numéro, mot, phrase » puis « catégorie, sens,
/// traduction », et des pages illustrées où les mêmes morceaux se suivent sans tableau. Les numéros se suivent d'un bout à l'autre du
/// livre : un trou dit qu'un mot manque.
enum VocabularyPages {
    static let name = "mots"

    struct Section { let title, meaning: String, page: Int }
    struct Draft {
        var number: Int
        let page: Int, section: Int
        /// Mots voisins donnés sous un mot numéroté : 1, 2… ; 0 pour le mot lui-même.
        var rank = 0
        var word = "", furigana = "", kind = "", meaning = "", ja = "", sentenceFurigana = "", translation = ""
        /// Lu dans une page illustrée, où l'ordre des morceaux n'est pas toujours celui des mots : à confirmer.
        var isLoose = false
        /// Lecture entière donnée à la main : elle remplace celle de la page.
        var reading = ""
    }

    static func read(_ pages: [(number: Int, text: String)]) -> (sections: [Section], entries: [Draft]) {
        var reader = Reader()
        for page in pages where !isContents(page.text) { reader.read(page.text, page: page.number) }
        var seen: Set<[Int]> = []
        // Rangé en 0 : un numéro du mode d'emploi, avant le mot 1.
        return (reader.sections, renumbered(reader.entries).filter { !$0.word.isEmpty && $0.number > 0 && seen.insert([$0.number, $0.rank]).inserted })
    }

    /// Les numéros se suivent : un numéro mal lu (« 5 » pour 54) sort de la plus longue suite croissante et reprend sa place entre ses voisins.
    private static func renumbered(_ entries: [Draft]) -> [Draft] {
        var out = entries
        let heads = entries.indices.filter { entries[$0].rank == 0 }, numbers = heads.map { entries[$0].number }
        var length = [Int](repeating: 1, count: numbers.count), before = [Int?](repeating: nil, count: numbers.count)
        for index in numbers.indices {
            for earlier in 0..<index where numbers[earlier] < numbers[index] && length[earlier] >= length[index] { (length[index], before[index]) = (length[earlier] + 1, earlier) }
        }
        var kept: Set<Int> = [], place = numbers.indices.max { length[$0] < length[$1] }
        while let index = place { kept.insert(index); place = before[index] }
        var last = 0, shift: [Int: (number: Int, rank: Int)] = [:], extra = 0
        for (index, head) in heads.enumerated() {
            if kept.contains(index) { (last, extra) = (numbers[index], 0); continue }
            let next = numbers.indices.first { $0 > index && kept.contains($0) }.map { numbers[$0] } ?? .max
            if last + 1 < next { (last, extra) = (last + 1, 0); shift[head] = (last, 0) } else { extra += 1; shift[head] = (last, 1000 * extra) } // aucune place libre : voisin du précédent
        }
        var current = (number: 0, rank: 0)
        for index in out.indices {
            if out[index].rank == 0 { current = shift[index] ?? (out[index].number, 0); (out[index].number, out[index].rank) = current } else {
                out[index].number = current.number
                out[index].rank += current.rank
            }
        }
        return out
    }

    /// Page d'ouverture d'un chapitre : ses parties et leurs numéros de mots.
    private static func isContents(_ text: String) -> Bool { text.range(of: "単語\\s*No", options: .regularExpression) != nil }

    private struct Reader {
        var sections: [Section] = [], entries: [Draft] = []
        private var page = 0, wantsTitle = false

        mutating func read(_ text: String, page: Int) {
            self.page = page
            wantsTitle = false
            for line in text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty && !line.hasPrefix("<img") {
                if line.contains("<table") { for row in rows(line) { add(row) } } else { add(line: line) }
            }
        }

        // MARK: Tableau

        /// Cases d'une ligne, chacune en lignes de texte.
        private func rows(_ html: String) -> [[[String]]] {
            LessonPages.matches("<tr[^>]*>(.*?)</tr>", in: html).map { row in
                LessonPages.matches("<t[dh][^>]*>(.*?)</t[dh]>", in: row[1]).map { cell in
                    let text = cell[1].replacingOccurrences(of: "<br\\s*/?>|\\\\n", with: "\n", options: .regularExpression).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    return LessonPages.plain(text).components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "☐□❧ ")) }.filter { !$0.isEmpty }
                }
            }
        }

        private mutating func add(_ row: [[String]]) {
            guard let first = row.first else { return }
            let head = first.joined(separator: " ")
            // Le numéro répété devant le sens : la seconde ligne du même mot.
            let isSecond = entries.last.map { $0.meaning.isEmpty && !$0.word.isEmpty } ?? false && row.count >= 2 && !row[1].isEmpty && !row[1].contains(where: LessonPages.hasJapanese)
            if !isSecond, let (number, rest) = VocabularyPages.numbered(head), row.count >= 2 {
                start(number)
                let last = entries.count - 1
                var cells = Array(row.dropFirst())
                // Numéro et catégorie dans la même case (« 132 動 »), ou numéro et mot (« 266 何こ »).
                if let (kind, _) = VocabularyPages.kind(rest) { entries[last].kind = kind } else if !rest.isEmpty { cells.insert([rest] + first.dropFirst(), at: 0) }
                // Le sens et la traduction suivent parfois dans les mêmes cases.
                if let word = cells.first {
                    setWord(word, last)
                    entries[last].meaning = VocabularyPages.english(word.dropFirst().filter { !LessonPages.hasJapanese($0) })
                }
                if cells.count > 1 {
                    let lines = cells[1...].flatMap { $0.flatMap(VocabularyPages.pieces) }, neighbours = lines.filter(VocabularyPages.isNeighbour)
                    defer { neighbours.forEach { addNeighbours($0) } }
                    (entries[last].ja, entries[last].sentenceFurigana) = VocabularyPages.sentence(lines)
                    entries[last].translation = VocabularyPages.english(lines.filter { !LessonPages.hasJapanese($0) })
                }
            } else if row.count >= 2, let last = entries.indices.last(where: { entries[$0].rank == 0 }), entries[last].meaning.isEmpty, !entries[last].word.isEmpty {
                var cells = row
                if head.isEmpty || VocabularyPages.numbered(head)?.1.isEmpty == true { cells.removeFirst() } else if let (kind, rest) = VocabularyPages.kind(first[0]) {
                    entries[last].kind = kind
                    // « 名 », puis « ナ形 » dessous : le mot a deux emplois, et un seul sens imprimé à côté.
                    let left = ([rest] + first.dropFirst()).filter { !$0.isEmpty && VocabularyPages.kind($0)?.rest.isEmpty != true }
                    if left.isEmpty { cells.removeFirst() } else { cells[0] = left }
                }
                entries[last].meaning = cells.first.map(VocabularyPages.english) ?? ""
                if cells.count > 1 { entries[last].translation = VocabularyPages.english(cells[1...].flatMap { $0 }) }
            } else { for cell in row { addNeighbours(cell.joined(separator: " ")) } }
        }

        /// « 週末 weekend / cuối tuần・平日 weekday / … » : des mots voisins, sans numéro ni phrase.
        private mutating func addNeighbours(_ text: String) {
            guard text.contains(where: { "/／".contains($0) }), let parent = entries.last(where: { $0.rank == 0 }) else { return }
            for match in LessonPages.matches("([\\u3041-\\u30FA\\u30FC\\u3400-\\u9FFF々〈〉\\[\\]～〜]+)\\s*([A-Za-z(][^/／・]*?)\\s*[/／]", in: text) {
                let meaning = VocabularyPages.english([match[2]])
                // Une remarque en anglais cite aussi des mots ; un sens tient en quelques mots, sans verbe conjugué.
                guard !meaning.isEmpty, meaning.count <= 60, !meaning.hasSuffix("."), meaning.range(of: "\\b(?:is|are|means?|used?|when|can be)\\b", options: .regularExpression) == nil,
                      !entries.contains(where: { $0.word == match[1] && $0.page == page }) else { continue }
                var draft = Draft(number: parent.number, page: page, section: parent.section)
                (draft.rank, draft.word, draft.meaning) = ((entries.last?.number == parent.number ? entries.last?.rank ?? 0 : 0) + 1, match[1], meaning)
                entries.append(draft)
            }
        }

        // MARK: Page illustrée

        private mutating func add(line raw: String) {
            let text = LessonPages.plain(raw.replacingOccurrences(of: "^#+\\s*|<[^>]+>|\\$\\\\[a-z]+\\$|[☐□❧]", with: "", options: .regularExpression)).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, text.range(of: "^(?:Chapter|N[1-5])?\\s*\\d*\\s*[.。]?$|^\\d+\\s*[~～-]\\s*\\d+$", options: .regularExpression) == nil || VocabularyPages.numbered(text) != nil else { return }
            if text.range(of: "^Section\\s*\\d+", options: .regularExpression) != nil {
                sections.append(Section(title: "", meaning: "", page: page))
                wantsTitle = true
                return
            }
            if let (number, rest) = VocabularyPages.numbered(text), isNext(number) {
                start(number, loose: true)
                wantsTitle = false
                if !rest.isEmpty, LessonPages.hasJapanese(rest) { entries[entries.count - 1].word = rest }
                return
            }
            // Le titre d'une partie : « 家 », sa lecture, puis « Home / Nhà ».
            if wantsTitle, let last = sections.last {
                if LessonPages.hasJapanese(text) { if last.title.isEmpty { sections[sections.count - 1] = Section(title: text, meaning: last.meaning, page: last.page) } } else {
                    sections[sections.count - 1] = Section(title: last.title, meaning: VocabularyPages.english([text.components(separatedBy: " / ")[0]]), page: last.page)
                    wantsTitle = false
                }
                return
            }
            let before = entries.count
            addNeighbours(text)
            guard entries.count == before else { return }
            let open = entries.indices.filter { entries[$0].page == page && entries[$0].isLoose }
            guard !open.isEmpty else { return }
            if LessonPages.hasJapanese(text) {
                let isKana = text.unicodeScalars.allSatisfy { ReadingCheck.isKana($0) || $0 == " " }
                if text.hasSuffix("。") || text.hasSuffix("」") || text.contains("「") {
                    // Seul un dialogue tient sur plusieurs lignes : une autre phrase va au mot qu'elle contient, ou nulle part.
                    let place = open.first { entries[$0].ja.isEmpty && !entries[$0].word.isEmpty && text.contains(StudyEntry.base(entries[$0].word)) } ?? open.last
                    if let place, entries[place].meaning.isEmpty || entries[place].translation.isEmpty, entries[place].ja.isEmpty || text.contains("「") { entries[place].ja += text }
                } else if let place = open.first(where: { entries[$0].word.isEmpty }) { setWord([text], place) }
                else if isKana, let place = open.last {
                    if !entries[place].ja.isEmpty { entries[place].sentenceFurigana += text + " " } else if entries[place].furigana.isEmpty { entries[place].furigana = text }
                }
            } else {
                let english = VocabularyPages.english([text])
                guard !english.isEmpty else { return }
                if let place = open.first(where: { entries[$0].meaning.isEmpty }), entries[place].ja.isEmpty || place == open.last { entries[place].meaning = english }
                else if let place = open.last, !entries[place].ja.isEmpty { entries[place].translation += (entries[place].translation.isEmpty ? "" : " ") + english }
            }
        }

        private mutating func setWord(_ lines: [String], _ place: Int) {
            // « 勉強くする) » : l'IA lit く pour 〈.
            var lines = lines
            // Un mot sur deux lignes : « (会社が », sa lecture, puis « つぶれる » ; ou « これから » puis « おせわに なります », sans kanji à lire.
            if let first = lines.first, let last = lines.lastIndex(where: LessonPages.hasJapanese), last > 0, !lines[last].contains(where: { "/／".contains($0) }) {
                if !first.contains(where: ReadingCheck.isKanji) {
                    lines = [lines[0...last].filter(LessonPages.hasJapanese).joined(separator: " ")] + lines[(last + 1)...]
                } else if first.hasPrefix("("), last > 1, first.last != ")" || first.dropLast().last.map(ReadingCheck.isKanji) != true { lines[0] += " " + lines.remove(at: last) } // la ligne 1 est la lecture de la première
            }
            entries[place].word = (lines.first?.trimmingCharacters(in: CharacterSet(charactersIn: "☐□ ")) ?? "").replacingOccurrences(of: "(?<=[\\u3041-\\u9FFF]{3}|[\\u3400-\\u9FFF]{2})[く<＜]する[〉>＞)）]?$", with: "〈する〉", options: .regularExpression)
            entries[place].furigana = lines.dropFirst().filter { $0.unicodeScalars.contains(where: ReadingCheck.isKana) }.joined(separator: " ")
        }

        /// Hors d'un tableau, un nombre seul est aussi un numéro de page : seul un numéro attendu ouvre un mot.
        private func isNext(_ number: Int) -> Bool {
            guard let last = entries.last else { return number <= 3 }
            return number > last.number && number <= last.number + 12
        }

        private mutating func start(_ number: Int, loose: Bool = false) {
            // Le mode d'emploi et la table des matières ont aussi des numéros : le livre commence à son mot 1.
            if number == 1, entries.count < 60 {
                entries = []
                sections.removeAll { $0.page < page }
            }
            if sections.isEmpty { sections.append(Section(title: "", meaning: "", page: page)) }
            entries.append(Draft(number: number, page: page, section: sections.count - 1, isLoose: loose))
        }
    }

    // MARK: - Morceaux

    /// « 51 ☐ », « 266 何こ ☐ » : le numéro, et ce qui le suit.
    static func numbered(_ text: String) -> (Int, String)? {
        guard let match = text.range(of: "^\\d{1,4}(?![\\d~～\\-年月日時分か])", options: .regularExpression), let number = Int(text[match]) else { return nil }
        return (number, text[match.upperBound...].filter { !"☐□".contains($0) }.trimmingCharacters(in: .whitespaces))
    }

    /// Une ligne où l'IA a collé la phrase et ce qui la suit : sa lecture, sa traduction ou un mot voisin.
    static func pieces(_ line: String) -> [String] {
        guard LessonPages.hasJapanese(line), let end = line.range(of: "[。？！」](?=[^。？！」]*[A-Za-z]{3})", options: .regularExpression) else { return [line] }
        let rest = line[end.upperBound...].trimmingCharacters(in: .whitespaces), head = String(line[..<end.upperBound])
        guard let kana = rest.range(of: "^[\\u3041-\\u309F\\s]+(?=[A-Z])", options: .regularExpression) else { return [head, rest] }
        return [head, rest[kana].trimmingCharacters(in: .whitespaces), String(rest[kana.upperBound...])]
    }

    /// « 給料日 pay day / … » sous la phrase.
    static func isNeighbour(_ line: String) -> Bool { LessonPages.hasJapanese(line) && line.contains("/") && line.range(of: "[A-Za-z]{3}", options: .regularExpression) != nil }

    /// La phrase, et les furigana imprimés sous ses kanjis, que l'IA a lus sur la ligne suivante ou collés à la fin.
    static func sentence(_ lines: [String]) -> (ja: String, furigana: String) {
        var ja = "", furigana: [String] = []
        for raw in lines where LessonPages.hasJapanese(raw) && !isNeighbour(raw) {
            // « …進んだ。(名) » : l'emploi du mot, pas la phrase.
            let line = raw.replacingOccurrences(of: "\\s*[（(]\\s*(?:名|動|副|自|他|感|接続?|[イナ才大]\\s*形)\\s*[)）]", with: "", options: .regularExpression)
            // Après une phrase finie, une ligne sans kanji ni ponctuation est sa lecture, même abîmée (« このうり2くしけん »).
            let isReading = !ja.isEmpty && (line.unicodeScalars.allSatisfy { ReadingCheck.isKana($0) || $0 == " " || $0 == "　" }
                || ja.last.map { "。？！」".contains($0) } == true && !line.contains { ReadingCheck.isKanji($0) || "。？！「」、".contains($0) })
            if isReading { furigana.append(line); continue }
            // « …広いです。いま まえ ひろ » : ce qui suit la dernière phrase est sa lecture.
            if let end = line.lastIndex(where: { "。？！」".contains($0) }), case let rest = line[line.index(after: end)...], !rest.isEmpty,
               LessonPages.hasJapanese(String(rest)), !rest.contains(where: { ReadingCheck.isKanji($0) || $0 == "、" }), !(line[end] == "」" && rest.hasPrefix("と")) {
                ja += line[...end]
                furigana.append(String(rest))
            } else { ja += line }
        }
        return (ja, furigana.joined(separator: " "))
    }

    /// Ces livres donnent chaque sens en anglais puis en vietnamien ou en chinois : seul l'anglais est gardé.
    static func english(_ lines: [String]) -> String {
        var out: [String] = []
        for line in lines {
            let words = unglued(line).components(separatedBy: " ").filter { !$0.isEmpty }
            guard let foreign = words.firstIndex(where: isForeign) else {
                if words.contains(where: { $0.contains(where: \.isLetter) }), !words.allSatisfy({ isBareVietnamese($0) || isLabel($0) }) { out.append(words.joined(separator: " ")) }
                continue
            }
            let before = words[..<foreign]
            // Une phrase étrangère commence après un point ; un sens étranger, au premier mot étranger, avec les mots sans accent qui le précèdent.
            if let end = before.lastIndex(where: { $0.last.map { ".?!".contains($0) } ?? false }) { out.append(before[...end].joined(separator: " ")) } else {
                out.append(before.reversed().drop { isBareVietnamese($0) || isLabel($0) }.reversed().joined(separator: " "))
            }
        }
        return out.filter { !$0.isEmpty }.joined(separator: " ").replacingOccurrences(of: "[\\s/;,~～(-]+$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^[\\s~～/-]+", with: "", options: .regularExpression)
    }

    /// « A: » devant une réplique.
    private static func isLabel(_ word: String) -> Bool { word.range(of: "^[A-Z][:：]$", options: .regularExpression) != nil }

    /// « Ann.Tôi » : l'IA a parfois collé les deux langues.
    private static func unglued(_ line: String) -> String {
        line.replacingOccurrences(of: "([.?!])(?=[\\p{L}])", with: "$1 ", options: .regularExpression)
            .components(separatedBy: " ").map(ungluedWord).joined(separator: " ")
    }

    /// « yesvâng » : un début qu'aucune syllabe vietnamienne ne permet est de l'anglais.
    static func ungluedWord(_ word: String) -> String {
        let head = String(word.prefix { !isForeign(String($0)) })
        // « đ » ouvre toujours la syllabe : la coupure est juste devant.
        if head.count > 2, word.dropFirst(head.count).first?.lowercased() == "đ" { return head + " " + word.dropFirst(head.count) }
        guard head.count < word.count, head.count > 2, head.range(of: "^(?:\(onset))?[uoiy]?[aeiouy]?$", options: [.regularExpression, .caseInsensitive]) == nil,
              let cut = head.range(of: "(?:\(onset))[uoiyae]{0,2}$", options: [.regularExpression, .caseInsensitive]) else { return word }
        // `cut` ne vaut que dans `head` : sous iOS 16, `word` est rangé autrement et la même position peut tomber après sa fin.
        return head[..<cut.lowerBound] + " " + head[cut.lowerBound...] + word.dropFirst(head.count)
    }
    private static let onset = "ngh|ng|nh|ch|gh|kh|ph|qu|th|tr|b|c|d|g|h|k|l|m|n|p|r|s|t|v|x"

    /// « 名 », « イ形 » : la catégorie, et ce qui la suit dans la même case. L'IA confond 副 avec 客, ナ形 avec 才形 ou 大形.
    static func kind(_ text: String) -> (kind: String, rest: String)? {
        guard let match = text.range(of: "^(?:名|動|副|客|[イナ才大]?\\s*形|連体?|接続?|感|句|他|自)(?:[・、,/ ]*(?:名|動|副|[イナ才]?形))?(?![\\u3041-\\u30FC\\u3400-\\u9FFF])", options: .regularExpression) else { return nil }
        let kind = text[match].filter { !$0.isWhitespace }.replacingOccurrences(of: "客", with: "副").replacingOccurrences(of: "[才大]", with: "ナ", options: .regularExpression)
        return (kind, text[match.upperBound...].trimmingCharacters(in: .whitespaces))
    }

    private static func isForeign(_ word: String) -> Bool {
        word.unicodeScalars.contains { ReadingCheck.isKanji($0) || (0x1EA0...0x1EF9).contains($0.value) || vietnamese.contains($0) }
    }
    private static let vietnamese = Set("ăâđêôơưĂÂĐÊÔƠƯàáãèéìíĩòóõùúũýỳ".unicodeScalars)
    /// Mots vietnamiens courants qui s'écrivent sans accent.
    private static func isBareVietnamese(_ word: String) -> Bool {
        bare.contains(word.lowercased().trimmingCharacters(in: .punctuationCharacters)) || !word.contains(where: \.isLetter) && word.contains(where: \.isPunctuation)
    }
    private static let bare: Set<String> = [
        "anh", "ba", "bao", "bay", "bia", "cam", "cao", "cay", "cha", "chai", "chi", "chia", "chim", "cho", "chung", "con", "cua",
        "cung", "dai", "dao", "di", "ga", "gia", "giang", "giao", "hai", "hay", "hoa", "hoan", "hoang", "kem", "khen", "khi", "khoa",
        "khoai", "khu", "kim", "lao", "lau", "mau", "mua", "nam", "nga", "ngang", "ngay", "nghe", "nghi", "ngoan", "ngon", "nhanh",
        "nhau", "nho", "ong", "phim", "phong", "qua", "quan", "quay", "quen", "ra", "rau", "sao", "sau", "sinh", "suy", "tai", "tam",
        "tay", "tham", "thang", "thanh", "thay", "theo", "thi", "thu", "tin", "tinh", "trai", "trang", "tranh", "tre", "trong", "trung",
        "tuy", "vai", "vay", "vi", "vui", "xa", "xanh", "xe", "xem", "xin", "xinh", "xoay", "xung", "yen",
    ]
}

/// Les furigana d'un livre de mots ne vont que sous les kanjis, et l'IA en perd : la lecture entière se refait avec l'analyseur, puis se
/// compare à ce que le livre imprime. Le livre l'emporte quand ils diffèrent.
enum PrintedReading {
    struct Result { var reading: String, missing: [Range<Int>], different: Int }

    /// `nil` sans analyseur, si le texte a des kanjis.
    static func build(_ text: String, furigana: String, tokens: [MeCab.Token]) -> Result? {
        let characters = Array(text)
        let runs = readRuns(characters)
        guard runs.contains(where: { characters[$0].contains(where: ReadingCheck.isKanji) }) else { return Result(reading: text, missing: [], different: 0) }
        guard !tokens.isEmpty else { return nil }
        let expected = runs.map { expected($0, characters, text, tokens) }
        let printed = Array(ReadingCheck.hiragana(furigana).filter { $0.unicodeScalars.allSatisfy(ReadingCheck.isKana) })
        let parts = align(expected, printed)
        var out = Result(reading: "", missing: [], different: 0), index = 0
        for (run, (hope, part)) in zip(runs, zip(expected, parts)) {
            out.reading += String(characters[index..<run.lowerBound])
            index = run.upperBound
            // « JR », « 25 » : le livre en donne parfois la lecture ; sans elle, ils restent tels quels.
            if part.isEmpty, !characters[run].contains(where: ReadingCheck.isKanji) { out.reading += String(characters[run]) }
            else if part.isEmpty { out.missing.append(run); out.reading += hope } else if small(part) == small(hope) { out.reading += hope }
            // Un ゛ perdu par l'IA, ou une vraie autre lecture (かい, がい) : l'analyseur la propose, rien ne la confirme.
            else if loose(part) == loose(hope), marks(part) < marks(hope) { out.missing.append(run); out.reading += hope } else {
                out.different += 1
                out.reading += part
            }
        }
        out.reading += String(characters[index...])
        return out
    }

    /// « 昼間ひるま » : la lecture imprimée sous le mot, que l'IA a collée derrière. Reconnue quand elle répète celle de ses kanjis.
    static func unglued(_ word: String, _ tokens: ((String) -> [MeCab.Token])?) -> (word: String, furigana: String) {
        let characters = Array(word)
        guard let tokens, let last = characters.lastIndex(where: ReadingCheck.isKanji), last + 1 < characters.count else { return (word, "") }
        // « 生きがい », « 言いにくい » : le « い » final appartient au mot, même si 生 et 言 se lisent aussi « い ». Seul le dernier mot de l'analyseur
        // compte, et s'il tient au kanji : dans une lecture collée (« 前もってまえ »), il voit aussi des mots (« てまえ »).
        let final = tokens(word).last.flatMap { token in LessonPattern.characters(token.range, in: word).map { (token: token, range: $0) } }
        let whole = final.flatMap { $0.range.upperBound == characters.count && ($0.range.contains(last) || $0.token.pos.first == "接尾辞") ? $0.range.lowerBound : nil } ?? characters.count
        for cut in (last + 1..<characters.count).reversed() where cut <= whole {
            let head = String(characters[..<cut]), tail = String(characters[cut...]), found = tokens(head)
            let hope = readRuns(Array(head)).map { expected($0, Array(head), head, found) }.joined()
            if !hope.isEmpty, loose(hope) == loose(tail.filter { !$0.isWhitespace }) { return (head, tail + " ") }
        }
        return (word, "")
    }

    /// Suites de kanjis, avec les chiffres et les lettres qui les touchent : « 3日前 » se lit d'un bloc.
    private static func readRuns(_ characters: [Character]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for (index, character) in characters.enumerated() where ReadingCheck.isKanji(character) || character.isNumber && !character.unicodeScalars.contains(where: ReadingCheck.isMarker) || character.isUppercase {
            if let last = out.last, last.upperBound == index { out[out.count - 1] = last.lowerBound..<(index + 1) } else { out.append(index..<(index + 1)) }
        }
        return out
    }

    /// Ce que l'analyseur lit dans cette suite, sans les kana déjà écrits autour.
    private static func expected(_ run: Range<Int>, _ characters: [Character], _ text: String, _ tokens: [MeCab.Token]) -> String {
        var out = ""
        for token in tokens {
            guard let range = LessonPattern.characters(token.range, in: text), range.overlaps(run) else { continue }
            var reading = Array(token.reading.isEmpty ? ReadingCheck.hiragana(token.surface) : ReadingCheck.hiragana(token.reading))
            var last = range.upperBound
            while last > run.upperBound, let end = reading.last, ReadingCheck.hiragana(String(characters[last - 1])) == String(end) { reading.removeLast(); last -= 1 }
            var first = range.lowerBound
            while first < run.lowerBound, let head = reading.first, ReadingCheck.hiragana(String(characters[first])) == String(head) { reading.removeFirst(); first += 1 }
            // Deux suites de kanjis dans un même mot (« 取り消し ») : chacune sa part.
            if last > run.upperBound || first < run.lowerBound, let rubies = ReadingCheck.rubies(String(characters[range]), reading: ReadingCheck.hiragana(token.reading)),
               let ruby = rubies.first(where: { $0.start + range.lowerBound <= run.lowerBound && $0.end + range.lowerBound >= run.upperBound }) {
                out += ruby.reading
            } else { out += String(reading) }
        }
        return out
    }

    /// Partage la ligne de furigana entre les suites de kanjis, au plus près de ce que l'analyseur attend ; une part vide manque.
    static func align(_ expected: [String], _ printed: [Character]) -> [String] {
        let count = printed.count
        // Des furigana de plusieurs phrases collés ensemble : rien à en tirer, et le partage serait très long.
        guard count <= 3 * expected.reduce(0, { $0 + $1.count }) + 30 else { return expected.map { _ in "" } }
        var costs = [[Int]](repeating: [Int](repeating: .max / 2, count: count + 1), count: expected.count + 1)
        var starts = [[Int]](repeating: [Int](repeating: 0, count: count + 1), count: expected.count + 1)
        costs[0][0] = 0
        for (index, hope) in expected.enumerated() {
            let hope = loose(hope)
            for end in 0...count {
                for start in 0...end where costs[index][start] < .max / 2 {
                    let part = loose(String(printed[start..<end]))
                    let cost = costs[index][start] + (part == hope ? 0 : part.isEmpty ? 3 : part.count > hope.count + 6 ? 40 : 2 + distance(Array(part), Array(hope)))
                    if cost < costs[index + 1][end] { (costs[index + 1][end], starts[index + 1][end]) = (cost, start) }
                }
            }
        }
        var out: [String] = [], end = count
        for index in stride(from: expected.count, to: 0, by: -1) {
            let start = starts[index][end]
            out.append(String(printed[start..<end]))
            end = start
        }
        return out.reversed()
    }

    /// L'IA confond, dans ces petits caractères, つ et っ, や et ゃ : aucune autre lecture n'est possible.
    private static func small(_ text: String) -> String { String(text.map { large[$0] ?? $0 }) }
    /// Elle perd aussi les ゛ : « たんこ » est sans doute « たんご ».
    static func loose(_ text: String) -> String { small(String(String.UnicodeScalarView(text.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !dakuten.contains($0) }))) }
    private static func marks(_ text: String) -> Int { text.decomposedStringWithCanonicalMapping.unicodeScalars.filter(dakuten.contains).count }
    private static let dakuten: Set<Unicode.Scalar> = ["\u{3099}", "\u{309A}"]
    private static let large: [Character: Character] = ["っ": "つ", "ゃ": "や", "ゅ": "ゆ", "ょ": "よ", "ぁ": "あ", "ぃ": "い", "ぅ": "う", "ぇ": "え", "ぉ": "お"]

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var previous = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, previous + (x == y ? 0 : 1))
                previous = above
            }
        }
        return row[b.count]
    }
}
