// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Lecture d'une page par deux IA qui se complètent (LECTURE-DUO-001) : OvisOCR3 repère les zones et les lit, PaddleOCR-VL
/// relit seulement celles où il est meilleur, puis les deux lectures sont réunies. Tout est pur ici, sans modèle : les
/// règles sont celles du banc de mesure, testées sans IA.
///
/// Invariants : une relecture coupée, en boucle ou trop différente ne remplace jamais le texte d'OvisOCR3 ; tout
/// désaccord sérieux est compté dans `doubts`, jamais avalé.
public enum DeepReading {
    public enum State: String, Codable, Sendable { case ok, loop, cut, unreadable }

    /// Texte rendu par une IA, et comment sa lecture s'est finie.
    public struct Reading: Codable, Equatable, Sendable {
        public var text: String
        public var state: State
        public init(text: String, state: State) { self.text = text; self.state = state }
    }

    public struct Zone: Codable, Equatable, Sendable {
        /// Classe donnée par OvisOCR3 (`text`, `vertical_text`, `table`, `image`…).
        public var kind: String
        /// Gauche, haut, droite, bas, sur 1000.
        public var box: [Int]
        public var text: String
        public init(kind: String, box: [Int], text: String) { self.kind = kind; self.box = box; self.text = text }
        static func isSound(_ box: [Int]) -> Bool {
            box.count == 4 && box.allSatisfy { (0...1000).contains($0) } && box[0] < box[2] && box[1] < box[3]
        }
        public var isPicture: Bool { ["image", "chart", "figure", "seal", "header_image", "footer_image"].contains(kind) }
        public var isTable: Bool { kind == "table" }
        public var isVertical: Bool { kind.contains("vertical") }
    }

    /// Ce que les deux IA se transmettent pour une page. Enregistré dès qu'une IA a fini la page : une analyse arrêtée
    /// reprend à la bonne IA.
    public struct Exchange: Codable, Equatable, Sendable {
        public static let currentVersion = 1
        public var version = Exchange.currentVersion
        public var state: State
        public var zones: [Zone]
        /// Texte lu dans les images, par numéro de zone.
        public var pictures: [Int: Reading]
        /// Zones que Paddle doit relire.
        public var wanted: [Int]
        /// Relectures de Paddle ; `nil` tant qu'il n'est pas passé.
        public var second: [Int: Reading]?
        /// Zones rendues sans place valable par OvisOCR3 : texte perdu, donc doute.
        public var refused = 0
        /// Page finale écrite : l'échange ne sert plus à reprendre, seulement à garder les furigana et le détail.
        public var published = false
        /// Empreinte de la page finale qui existait au départ (`nil` : aucune). Si elle a changé depuis, cet échange est périmé.
        public var base: String?
        public init(state: State, zones: [Zone], pictures: [Int: Reading] = [:], wanted: [Int] = [], second: [Int: Reading]? = nil) {
            self.state = state; self.zones = zones; self.pictures = pictures; self.wanted = wanted; self.second = second
        }

        /// Relu du disque, un échange peut être abîmé ou d'une autre version : une seule boîte fausse arrêterait l'app au découpage.
        public var isUsable: Bool {
            version == Exchange.currentVersion && state == .ok && zones.allSatisfy { Zone.isSound($0.box) } && wanted.allSatisfy(zones.indices.contains)
                && (0...10_000).contains(refused) && !(zones.isEmpty && refused > 0)
        }
    }

    public struct Ruby: Equatable, Sendable { public let base: String, reading: String }

    public struct Result: Equatable, Sendable {
        public var markdown: String
        public var rubies: [Ruby]
        public var doubts: Int
        /// Il manque sûrement du texte : bon à prendre si la page n'a jamais été lue, jamais à la place d'une lecture existante.
        public var incomplete: Bool
    }

    // MARK: - Ce qu'a vu OvisOCR3

    /// Zones d'une réponse JSON. Réponse coupée : les zones entières sont gardées. `nil` : rien de lisible.
    public static func zones(_ reply: String) -> (zones: [Zone], refused: Int, repaired: Bool)? {
        var text = soundEscapes(reply.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.hasPrefix("```json") { text.removeFirst(7) }
        if text.hasSuffix("```") { text.removeLast(3) }
        func parse(_ s: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(s.utf8)) }
        var repaired = false
        var root = parse(text)
        if root == nil, let end = text.range(of: "},", options: .backwards) {
            root = parse(text[..<end.lowerBound] + "}]")
            repaired = true
        }
        guard let items = root as? [Any] else { return nil }
        var zones: [Zone] = []
        for item in items {
            guard let item = item as? [String: Any], let numbers = item["bbox"] as? [NSNumber], numbers.count == 4 else { continue }
            let values = numbers.map(\.doubleValue)
            guard values.allSatisfy({ $0 >= 0 && $0 <= 1000 }) else { continue }
            let box = values.map { Int($0) }
            guard Zone.isSound(box) else { continue }
            zones.append(Zone(kind: item["category"] as? String ?? "text", box: box, text: item["content"] as? String ?? ""))
        }
        return (zones, items.count - zones.count, repaired)
    }

    /// OvisOCR3 oublie parfois le « n » d'un retour à la ligne devant une ligne en lettres latines : `だ。\joou` pour `だ。\njoou`.
    /// `\j` n'existe pas en JSON, donc la page entière était refusée, à chaque relecture ; `\t` et `\b`, eux, avalaient la lettre.
    /// Sur 1 900 pages déjà lues, toutes les tabulations (2) et tous les effacements (1) étaient cette faute, jamais une vraie tabulation.
    /// Après un caractère japonais, c'est ce retour à la ligne ; ailleurs, une barre isolée (formule) est gardée telle quelle.
    static func soundEscapes(_ reply: String) -> String {
        guard reply.contains("\\") else { return reply }
        let q = Array(reply.unicodeScalars)
        var out = String.UnicodeScalarView(), i = 0
        while i < q.count {
            guard q[i] == "\\", i + 1 < q.count else { out.append(q[i]); i += 1; continue }
            let next = q[i + 1], known = "\"\\/bfnrt".unicodeScalars.contains(next)
            let code = next == "u" && i + 5 < q.count && q[(i + 2)...(i + 5)].allSatisfy { $0.isASCII && $0.properties.isASCIIHexDigit }
            let letter = i + 2 < q.count && ("a"..."z").contains(q[i + 2])
            if i > 0, !q[i - 1].isASCII, ("a"..."z").contains(next), next != "n", !code, letter || !known {
                out.append(contentsOf: "\\n".unicodeScalars)          // la lettre qui suit reste
                i += 1
            } else if known || code {
                out.append(q[i]); out.append(next); i += 2
            } else {
                out.append(contentsOf: "\\\\".unicodeScalars); i += 1
            }
        }
        return String(out)
    }

    /// Structure d'une page. Réponse coupée, en boucle, illisible ou à trous : la page est relue à la taille suivante. L'IA lit
    /// sans hasard, donc la même image redonnerait toujours la même réponse : seule une autre taille y change quelque chose.
    /// La lecture à qui il manque le moins de zones est rendue ; `nil` : aucune taille n'a donné de page entière.
    public static func structure(sides: [Int], _ read: (Int) async throws -> Reading) async throws -> (zones: [Zone], refused: Int)? {
        var best: (zones: [Zone], refused: Int)?, lost = Int.max
        for side in sides {
            let reply = try await read(side)
            guard reply.state == .ok, let found = zones(reply.text), !found.repaired, !found.zones.isEmpty || found.refused == 0 else { continue }
            let silent = found.zones.filter { !$0.isPicture && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
            guard found.zones.isEmpty || silent < found.zones.count else { continue }
            // Aucune zone : une page blanche, ou une page que cette taille n'a pas vue.
            let missing = found.zones.isEmpty ? Int.max - 1 : found.refused + silent
            if missing < lost { best = (found.zones, found.refused); lost = missing }
            if missing == 0 { break }
        }
        return best
    }

    /// Zones à relire par Paddle. Aucun réglage : une page qui a du texte vertical (manga, roman) est relue en entier ;
    /// sinon, seulement les tableaux et les zones où `hasRuby` voit des furigana.
    public static func wanted(_ zones: [Zone], hasRuby: (Zone) -> Bool) -> [Int] {
        let text = zones.indices.filter { !zones[$0].isPicture }
        if text.contains(where: { zones[$0].isVertical }) { return text }
        return text.filter { zones[$0].isTable || hasRuby(zones[$0]) }
    }

    // MARK: - Fin de lecture

    /// Vrai si la fin du texte répète un même motif : la lecture est arrêtée tout de suite, sans attendre la limite.
    public static func loops(_ text: String) -> Bool {
        let q = Array(text.suffix(240))
        // « 0000… » : ce que l'IA écrit devant un dessin sans texte ; un tableau de zéros, lui, a des balises entre eux.
        if text.hasSuffix(String(repeating: "0", count: 48)) { return true }
        for n in 1...40 where q.count >= n {
            let block = Array(q.suffix(n))
            // Un long cri de manga (ああああ) n'est pas une boucle.
            let copies = Set(block).count > 1 ? max(6, 48 / n) : 200 / n
            guard q.count >= n * copies, block.contains(where: { !"<>/tdr|-_.…・ー〜~―!！?？0ァッ".contains($0) && !$0.isWhitespace }) else { continue }
            if (q.count - n * copies ..< q.count - n).allSatisfy({ q[$0] == q[$0 + n] }) { return true }
        }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(10)
        return lines.count == 10 && Set(lines).count == 1
    }

    /// Garde une seule fois le motif répété en fin de texte.
    public static func withoutLoop(_ text: String) -> String {
        var c = Array(text)
        for n in 1...40 where c.count >= 4 * n {
            func ends(_ copies: Int) -> Bool {
                c.count >= n * copies && (c.count - n * copies ..< c.count - n).allSatisfy { c[$0] == c[$0 + n] }
            }
            guard ends(4) else { continue }
            while ends(2) { c.removeLast(n) }
            return String(c)
        }
        return text
    }

    /// Texte d'un dessin, sans ce que l'IA invente quand il n'y a rien à lire (manuel du 18/12/2026, 98 pages sur 109) : une
    /// description en anglais (« The image does not contain any text »), des chiffres seuls (« 1000 »), une lettre isolée. D'une
    /// lecture coupée ou en boucle, seules restent les lignes en japonais, une fois chacune.
    /// shortcut: une vraie phrase anglaise ou une cote seule dans un dessin est perdue aussi ; à revoir pour un livre bilingue.
    static func pictureText(_ reading: Reading) -> String {
        func japanese(_ s: String) -> Bool { s.range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil }
        var lines = reading.text.components(separatedBy: "\n")
            .filter { japanese($0) || $0.range(of: #"[A-Za-z]{2,}([ ,.'’-]+[A-Za-z]+){4}"#, options: .regularExpression) == nil }
        if reading.state != .ok {
            var seen: Set<String> = []
            lines = lines.filter { japanese($0) && seen.insert($0).inserted }
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return japanese(text) || text.filter(\.isLetter).count > 1 ? text : ""
    }

    // MARK: - Comparer

    static func withoutTags(_ text: String) -> String {
        let bare = AILayout.replace(#"<rt>.*?</rt>|<rp>.*?</rp>"#, in: text) { _ in "" }
        return AILayout.replace(#"<[^>]*>"#, in: bare) { _ in "" }
    }

    /// Ce qu'on compare : lettres, chiffres, kana et kanji, sans ponctuation, espaces ni mise en forme.
    static func letters(_ text: String) -> [Character] {
        let plain = JapaneseOCRText.normalize(withoutTags(text).precomposedStringWithCompatibilityMapping)
        let bare = AILayout.replace(#"\\(?:mathrm|text|circ|varphi|overset)"#, in: plain) { _ in "" }
        return bare.filter { $0.isLetter || $0.isNumber || "々〆☆℃%〇".contains($0) }
    }

    /// Valeur d'une case : signe moins, virgule et unité comptent, pas les espaces ni la mise en forme.
    static func value(_ text: String) -> String {
        withoutTags(text).precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "−", with: "-")
    }

    /// Vrai si une case de `old` n'est plus dans `new` : la grille d'OvisOCR3 reste alors. Volontairement strict, sans chercher
    /// de morceaux : une case fusionnée ou coupée compte comme perdue (sur le manuel, Paddle y coupait des colonnes à tort).
    /// Seule excuse : à la même place, une case nouvelle qui ne remplace qu'elle, avec un nombre si elle en avait un (mal lu).
    static func losesCell(_ old: [[String]], _ new: [[String]]) -> Bool {
        let before = old.map { $0.map(value) }, after = new.map { $0.map(value) }
        let known = Set(before.joined()), kept = Set(after.joined()), fresh = kept.subtracting(known)
        func number(_ text: String) -> Bool { letters(text).contains(where: \.isNumber) }
        // Ce que chaque case nouvelle remplace, place par place : une case étendue en recouvre plusieurs et n'en excuse aucune.
        var covers: [String: Set<String>] = [:]
        if before.map(\.count) == after.map(\.count) {
            for (was, now) in zip(before.joined(), after.joined()) where fresh.contains(now) && !was.isEmpty { covers[now, default: []].insert(was) }
        }
        return known.subtracting(kept).contains { cell in
            !letters(cell).isEmpty && !covers.contains { $0.value == [cell] && !letters($0.key).isEmpty && number($0.key) == number(cell) }
        }
    }

    /// Vrai si la relecture porte presque les mêmes signes, dans n'importe quel ordre : garde contre une zone mal lue.
    static func sameSigns(_ a: [Character], _ b: [Character]) -> Bool {
        guard !b.isEmpty else { return false }
        func count(_ x: [Character]) -> [Character: Int] { x.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        let other = count(b)
        let common = count(a).reduce(0) { $0 + min($1.value, other[$1.key] ?? 0) }
        return Double(common) >= 0.75 * Double(max(1, min(a.count, b.count)))
            && Double(b.count) >= 0.6 * Double(a.count) && Double(b.count) <= 1.5 * Double(a.count) + 6
    }

    /// Vrai si l'ordre de lecture diffère beaucoup (accepté, mais signalé).
    static func reordered(_ a: [Character], _ b: [Character]) -> Bool {
        let kept = a.count - b.difference(from: a).removals.count
        return Double(2 * kept) < 0.8 * Double(a.count + b.count)
    }

    static func isKana(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { ("ぁ"..."ゖ").contains($0) || ("ァ"..."ヺ").contains($0) || $0 == "ー" }
    }

    /// Furigana d'une relecture : lecture en kana seulement, sur des kanji, de longueur plausible ; morceaux voisins réunis.
    static func rubies(_ text: String) -> [Ruby] {
        var out: [Ruby] = []
        var last = -1
        guard let re = try? NSRegularExpression(pattern: #"<ruby>(.*?)</ruby>"#, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let inside = ns.substring(with: m.range(at: 1))
            let base = withoutTags(inside).trimmingCharacters(in: .whitespacesAndNewlines)
            let reading = AILayout.matches(#"<rt>(.*?)</rt>"#, in: inside).map { $0[1] }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard isKana(reading), base.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) || $0 == "々" }),
                  reading.count <= 5 * base.count else { last = -1; continue }
            if last == m.range.location, let previous = out.popLast() {
                out.append(Ruby(base: previous.base + base, reading: previous.reading + reading))
            } else {
                out.append(Ruby(base: base, reading: reading))
            }
            last = m.range.upperBound
        }
        return out
    }

    // MARK: - Tableaux

    /// Tableau de Paddle : une case par repère (`fcel` pleine, `ecel` vide, `lcel` suite de gauche, `ucel` suite du haut,
    /// `xcel` suite des deux), `nl` en fin de ligne. `nil` : lignes inégales ou case fusionnée sans début.
    static func grid(_ text: String) -> (html: String, cells: [[String]])? {
        let rows = text.components(separatedBy: "<nl>").filter { $0.contains("cel>") }
            .map { AILayout.matches(#"<(fcel|ecel|lcel|ucel|xcel)>([^<]*)"#, in: $0) }
        guard let width = rows.first?.count, width > 0, rows.allSatisfy({ $0.count == width }) else { return nil }
        var cells = rows.map { _ in Array(repeating: "", count: width) }
        for r in rows.indices {
            for c in 0..<width {
                switch rows[r][c][1] {
                case "lcel": guard c > 0 else { return nil }; cells[r][c] = cells[r][c - 1]
                case "ucel", "xcel": guard r > 0 else { return nil }; cells[r][c] = cells[r - 1][c]
                default: cells[r][c] = rows[r][c][2].trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        func cell(_ r: Int, _ c: Int, _ span: String = "") -> String {
            let safe = cells[r][c].replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "<br>")
            return "<td\(span)>\(safe)</td>"
        }
        // Cases fusionnées rendues comme telles si chacune forme bien un rectangle ; sinon leur texte est répété.
        var covered = cells.map { _ in Array(repeating: 0, count: width) }
        var merged = rows.map { _ in "" }
        for r in rows.indices {
            for c in 0..<width where ["fcel", "ecel"].contains(rows[r][c][1]) {
                var across = 1, down = 1
                while c + across < width, rows[r][c + across][1] == "lcel" { across += 1 }
                while r + down < rows.count, rows[r + down][c][1] == "ucel" { down += 1 }
                for y in r..<r + down { for x in c..<c + across { covered[y][x] += 1 } }
                merged[r] += cell(r, c, (across > 1 ? " colspan=\"\(across)\"" : "") + (down > 1 ? " rowspan=\"\(down)\"" : ""))
            }
        }
        // Une ligne entière couverte par celle du dessus disparaîtrait à l'affichage et décalerait les suivantes.
        let sound = covered.allSatisfy { $0.allSatisfy { $0 == 1 } } && merged.allSatisfy { !$0.isEmpty }
        let lines = sound ? merged : cells.indices.map { r in (0..<width).map { cell(r, $0) }.joined() }
        return ("<table>" + lines.map { "<tr>\($0)</tr>" }.joined() + "</table>", cells)
    }

    /// Cases d'un tableau HTML, fusions étalées ; `nil` s'il n'est pas rectangulaire.
    static func cells(html: String) -> [[String]]? {
        var grid: [[String?]] = []
        for (r, row) in AILayout.rows(html).enumerated() {
            while grid.count <= r { grid.append([]) }
            var c = 0
            for cell in row {
                while c < grid[r].count, grid[r][c] != nil { c += 1 }
                for y in r..<r + cell.rowspan {
                    while grid.count <= y { grid.append([]) }
                    while grid[y].count < c + cell.colspan { grid[y].append(nil) }
                    for x in c..<c + cell.colspan { grid[y][x] = cell.text }
                }
                c += cell.colspan
            }
        }
        guard let width = grid.first?.count, width > 0, grid.allSatisfy({ $0.count == width && !$0.contains { $0 == nil } }) else { return nil }
        return grid.map { $0.map { $0 ?? "" } }
    }

    // MARK: - Réunir

    /// Page finale : OvisOCR3 d'abord, Paddle là où sa relecture est saine.
    public static func merge(_ page: Exchange) -> Result {
        var zones = page.zones, rubies: [Ruby] = [], doubts = page.refused + (page.state == .ok ? 0 : 1), incomplete = page.refused > 0 || page.state != .ok, unsure: Set<Int> = []
        let vertical = zones.contains { !$0.isPicture && $0.isVertical }
        func sound(_ reading: Reading?) -> String? {
            if let reading, reading.state == .ok { return reading.text }
            doubts += 1
            return nil
        }
        for k in zones.indices where zones[k].isPicture {
            // Un dessin mal lu est un doute, jamais une page perdue : son texte n'est qu'un ajout à celui de la page. Sauf si la page
            // n'a rien d'autre de sûr : des balises ou un bout de légende remplaceraient une vraie lecture.
            if page.pictures[k]?.state != .ok { doubts += 1 }
            zones[k].text = page.pictures[k].map(pictureText) ?? ""
            if page.pictures[k]?.state != .ok || (zones[k].text.isEmpty && page.pictures[k]?.text.isEmpty == false) { unsure.insert(k) }
        }
        for k in page.wanted where zones.indices.contains(k) {
            guard let text = sound(page.second?[k]) else { continue }
            if zones[k].isTable {
                // Une grille qui a perdu une bonne part du texte ne remplace pas l'autre.
                guard let new = grid(text), 2 * letters(new.html).count >= letters(zones[k].text).count else { doubts += 1; continue }
                if let old = cells(html: zones[k].text) {
                    if old.count == new.cells.count, old[0].count == new.cells[0].count {
                        doubts += zip(old.joined(), new.cells.joined()).filter { value($0) != value($1) }.count
                    } else {
                        doubts += 1  // les deux IA ne voient pas le même tableau
                    }
                    if losesCell(old, new.cells) { continue }
                } else {
                    doubts += 1
                }
                zones[k].text = new.html
                continue
            }
            let mine = letters(zones[k].text), found = Self.rubies(text)
            let confirmed = found.filter { String(mine).contains(String(letters($0.base))) }
            if vertical {
                let other = letters(text)
                guard sameSigns(mine, other) else { doubts += 1; rubies += confirmed; continue }
                if reordered(mine, other) { doubts += 1 }
                zones[k].text = withoutTags(text)
                rubies += found
            } else {
                rubies += confirmed
                // Ligne de kana glissée dans le texte : retirée si c'est un furigana que Paddle ne voit pas comme du texte.
                var leaked = confirmed
                let lines = Set(withoutTags(text).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
                let own = zones[k].text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let kept = own.indices.filter { n in
                    // Collée à la ligne qui porte le mot : sinon, c'est peut-être un vrai texte en kana.
                    let near = [n - 1, n + 1].filter(own.indices.contains).map { String(letters(own[$0])) }
                    guard !lines.contains(own[n]), let i = leaked.firstIndex(where: { ruby in
                        ruby.reading == own[n] && near.contains { $0.contains(String(letters(ruby.base))) }
                    }) else { return true }
                    leaked.remove(at: i)
                    return false
                }
                if kept.count < own.count { zones[k].text = kept.map { own[$0] }.joined(separator: "\n") }
            }
        }
        let silent = zones.filter { !$0.isPicture && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        doubts += silent
        if !unsure.isEmpty, zones.indices.allSatisfy({ unsure.contains($0) || zones[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            incomplete = true
        }
        let text = markdown(zones)
        return Result(markdown: text, rubies: rubies, doubts: doubts, incomplete: incomplete || silent > 0 || text.isEmpty)
    }

    /// Même forme que les pages d'OvisOCR2 (`AILayout`) : titres `#`, figures `<img … bbox>`, tableaux en HTML.
    static func markdown(_ zones: [Zone]) -> String {
        zones.map { zone in
            let text = zone.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if zone.isPicture {
                let figure = "<img src=\"images/bbox_\(zone.box.map(String.init).joined(separator: "_")).jpg\" />"
                return text.isEmpty ? figure : figure + "\n\n" + text
            }
            let level = ["doc_title": "# ", "paragraph_title": "## "][zone.kind]
            return level == nil || text.isEmpty || text.hasPrefix("#") ? text : level! + text
        }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
