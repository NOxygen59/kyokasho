// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import YomitanKit

/// Rendu HTML des résultats (popup et page de recherche). Tout le texte venant des dictionnaires
/// est échappé ; le contenu structuré n'autorise qu'une liste fermée de balises et de styles.
public struct GlossaryRenderer: Sendable {
    public struct Options: Codable, Sendable, Equatable {
        public var fontSize: Double = 17
        public var showFrequencies = true
        public var showPitch = true
        public var showFurigana = true
        public var showTags = true
        public var compactGlossary = false
        public var canAddCards = false

        public init() {}
    }

    /// Rien ne se charge depuis Internet, quel que soit le style d'un dictionnaire importé : une image distante signalerait
    /// les mots consultés. Images des dictionnaires et images intégrées seulement.
    static let resourcePolicy = "img-src \(mediaScheme): data:; style-src 'unsafe-inline'; font-src data:; media-src data:; connect-src 'none'"

    /// Schéma des images des dictionnaires (servi par l'app).
    public static let mediaScheme = "kyomedia"

    public var options: Options
    /// Termes (`TermResult.id`) qui ont déjà une carte : bouton ✓ au lieu de ＋.
    public var addedTermIds: Set<String> = []
    /// Couleurs du thème de l'app (variables CSS sans `--` : `fg`, `bg`, `bg2`, `jp`, `read`, `ann`, `ai`) ; vide =
    /// couleurs d'origine. Pas dans `Options` (enregistrées) : changer de thème ne touche pas aux réglages.
    public var palette: [String: String] = [:]
    /// Lectures d'une phrase (zones UTF-16), pour les exemples livrés sans furigana. `nil` : exemples laissés tels quels.
    public var rubies: (@Sendable (String) -> [(range: NSRange, reading: String)])?
    let inflectionName: @Sendable (String) -> String

    /// Accents fournis avec l'app, par écriture et lecture : montrés quand aucun dictionnaire d'accents n'a le mot.
    public var accents: (@Sendable (String, String) -> [Int])?

    public init(options: Options = Options(), inflectionName: @escaping @Sendable (String) -> String = { $0 }) {
        self.options = options
        self.inflectionName = inflectionName
    }

    // MARK: Pages

    public func page(terms: [TermResult], dictionaries: [DictionaryInfo], query: String? = nil) -> String {
        var body = ""
        if terms.isEmpty {
            let empty = query.map { String(localized: "Aucun résultat pour « \(escape($0)) ».", bundle: .main) }
                ?? String(localized: "Aucun résultat.", bundle: .main)
            body = "<div class=\"empty\">\(empty)</div>"
        }
        for (i, term) in terms.enumerated() { body += renderTerm(term, index: i) }
        return document(body: body, dictionaries: dictionaries)
    }

    /// Fiche d'un mot (maquette du 25/12/2026) : ce que dit **un** dictionnaire du premier résultat, choisi par sa pastille.
    /// Le mot en grand, comme sur la fiche d'un kanji, puis ses définitions et, à part, la place de l'IA (`FrenchRow.box`). Ses boutons sont dans
    /// l'en-tête de l'app. Les autres mots trouvés tiennent en une ligne : la
    /// toucher ouvre leur fiche.
    public func page(word terms: [TermResult], source: String?, dictionaries: [DictionaryInfo], query: String? = nil) -> String {
        guard let first = terms.first else { return page(terms: terms, dictionaries: dictionaries, query: query) }
        var body = "<article class=\"term\"><div class=\"headword big\" lang=\"ja\" style=\"--n:\(first.expression.count)\(voice(first) == nil ? "" : ".34")\">\(headword(first))</div>"
            + inflection(first) + definitions(first, index: 0, source: source) + Self.frenchPlace
        // Ses kanjis, puis ses phrases dans les livres, puis ses mots proches : posés par l'app (`rows`).
        body += (0...2).map { Self.linkPlace($0) }.joined()
        let marks = details(first)
        if !marks.isEmpty { body += "<div class=\"marks\">\(marks)</div>" }
        body += "</article>"
        if terms.count > 1 {
            body += "<div class=\"others\"><div class=\"dict-title\">\(String(localized: "Autres mots trouvés", bundle: .main))</div>"
            for term in terms.dropFirst() {
                let gloss = term.definitions.first.map { JapaneseExplanation.senses($0.glossaryJSON).joined(separator: "; ") } ?? ""
                body += "<button class=\"other\" data-term=\"\(attr(term.expression))\" data-reading=\"\(attr(term.reading))\"><b lang=\"ja\">\(escape(term.expression))</b>"
                    + (term.reading == term.expression ? "" : "<i lang=\"ja\">\(escape(term.reading))</i>") + "<span>\(escape(String(gloss.prefix(80))))</span></button>"
            }
            body += "</div>"
        }
        return document(body: body, dictionaries: dictionaries)
    }

    /// Onglet « Exemples ». Chaque phrase a sa place `data-def="e-rang"` : l'app y pose sa traduction par l'IA (`kyoFR`).
    public func page(examples: [ExampleSentence], dictionaries: [DictionaryInfo]) -> String {
        guard !examples.isEmpty else {
            return document(body: "<div class=\"empty\">\(String(localized: "Aucun exemple pour ce mot.", bundle: .main))</div>", dictionaries: [])
        }
        func html(_ json: String, _ id: Int64) -> String {
            (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])).map { structured($0, dictionaryId: id) } ?? ""
        }
        let body = examples.enumerated().map { rank, example in
            "<div class=\"example\" data-dictionary=\"\(attr(example.dictionary))\" data-def=\"e-\(rank)\"><div class=\"ja\" lang=\"ja\">\(html(example.sentence, example.dictionaryId))</div>"
                + "<div class=\"under\"><span>\(example.translation.map { html($0, example.dictionaryId) } ?? "<i class=\"none\">\(String(localized: "Pas de traduction", bundle: .main))</i>")</span><small>\(escape(example.source))</small></div></div>"
        }.joined()
        return document(body: body + "<div class=\"hint\">\(String(localized: "Touche un mot : sa fiche s'ouvre, Retour te ramène ici.", bundle: .main))</div>", dictionaries: dictionaries)
    }

    /// Onglet « Formes » : affirmatif et négatif côte à côte, la forme polie en gris dessous, la forme lue mise en avant.
    public func page(forms: Conjugation, of term: TermResult) -> String {
        func form(_ form: Conjugation.Form) -> String {
            guard options.showFurigana, form.text != form.reading else { return escape(form.text) }
            return JapaneseText.distributeFurigana(form.text, form.reading).map {
                $0.reading.isEmpty ? escape($0.text) : "<ruby>\(escape($0.text))<rt>\(escape($0.reading))</rt></ruby>"
            }.joined()
        }
        // La forme du dictionnaire n'apprend rien : seule une autre forme est mise en avant, partout où elle figure (食べられる :
        // « pouvoir manger » ou « être mangé »).
        let read = term.matchedText != term.expression && term.matchedText != term.reading
        func cell(_ cell: Conjugation.Cell?) -> String {
            guard let cell else { return "<td></td>" }
            let mark = read && cell.contains(term.matchedText)
            return "<td lang=\"ja\"\(mark ? " class=\"read\"" : "")>\(mark ? "<em>\(String(localized: "forme lue", bundle: .main))</em>" : "")\(form(cell.plain))\(cell.polite.map { "<small>\(form($0))</small>" } ?? "")</td>"
        }
        let rows = forms.rows.map { row in
            "<tr><th>\(escape(row.kind.label))</th>\(cell(row.yes))\(cell(row.no))</tr>"
        }.joined()
        let head = "<tr><th></th><th>\(String(localized: "Affirmatif", bundle: .main))</th><th>\(String(localized: "Négatif", bundle: .main))</th></tr>"
        return document(body: "<table class=\"forms\">\(head)\(rows)</table><div class=\"hint\">\(String(localized: "En gris : la forme polie.", bundle: .main))</div>", dictionaries: [])
    }

    /// Fiche d'un kanji (maquette du 27/12/2026) : son sens en grand, français s'il existe, puis ses traits, ses composants, ses
    /// lectures et ses mots, que l'app complète (`rows`). Les autres sens suivent, une ligne par dictionnaire.
    public func page(kanji: KanjiResult) -> String {
        func unique(_ values: [String]) -> [String] { values.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
        let senses = (kanji.entries.filter { EnglishSenses.isFrench(title: $0.dictionaryTitle) } + kanji.entries.filter { !EnglishSenses.isFrench(title: $0.dictionaryTitle) })
            .filter { !$0.meanings.isEmpty }.map { (title: $0.dictionaryTitle, text: $0.meanings.joined(separator: ", ")) }
        var html = "<article class=\"kanji\"><div class=\"kanji-glyph\">\(escape(kanji.character))</div>"
        if let first = senses.first { html += "<div class=\"meaning\">\(escape(first.text))</div>" }
        let facts = KanjiFacts.line(in: kanji.entries.map(\.stats))
        if !facts.isEmpty { html += "<div class=\"facts\">\(escape(facts))</div>" }
        html += Self.linkPlace(0)
        // Montrées tout de suite ; la même liste, avec un mot pour chacune, les remplace.
        func list(_ label: String, _ name: String, _ readings: [String]) -> String {
            readings.isEmpty ? "" : "<div class=\"readings\"><span class=\"label\">\(label)</span>\(readings.map { "<span class=\"\(name)\">\(reading($0))</span>" }.joined())</div>"
        }
        html += Self.linkPlace(1, "<div class=\"plain\">" + list("音", "on", unique(kanji.entries.flatMap(\.onyomi))) + list("訓", "kun", unique(kanji.entries.flatMap(\.kunyomi))) + "</div>")
        html += Self.linkPlace(2)
        // Deux versions du même dictionnaire disent la même chose : une seule ligne.
        var said: Set<String> = Set(senses.prefix(1).map(\.text))
        for sense in senses.dropFirst() where said.insert(sense.text).inserted {
            html += "<section class=\"dict\"><div class=\"dict-title\">\(escape(DictionaryCatalog.shortName(sense.title)))</div>\(escape(sense.text))</section>"
        }
        html += Self.frenchPlace
        if !kanji.frequencies.isEmpty {
            html += "<div class=\"freqs\">" + kanji.frequencies.map { "<span class=\"freq\"><b>\(escape($0.dictionaryTitle))</b> \(escape($0.display))</span>" }.joined() + "</div>"
        }
        return document(body: html + "</article>", dictionaries: [])
    }

    /// Où l'app pose les traductions locales (`kyoFR`) : après le dictionnaire, jamais mêlées à lui (choix de NOxygen59, 31/12/2026).
    static let frenchPlace = "<div data-def=\"fr-0\"></div>"

    // MARK: Terme

    func renderTerm(_ t: TermResult, index: Int) -> String {
        var h = "<article class=\"term\" data-index=\"\(index)\">"
        h += "<header><div class=\"headword\" lang=\"ja\">\(headword(t))</div><div class=\"actions\">"
        h += "<button class=\"btn audio\" data-term=\"\(attr(t.expression))\" data-reading=\"\(attr(t.reading))\" title=\"Prononciation\">▶︎</button>"
        if options.canAddCards {
            // `data-other` : l'infobulle de l'autre état, échangée par `kyoFR` quand la carte arrive ou part.
            let done = attr(String(localized: "Déjà dans tes cartes", bundle: .main)), create = attr(String(localized: "Créer une carte", bundle: .main))
            h += addedTermIds.contains(t.id)
                ? "<button class=\"btn done\" data-index=\"\(index)\" title=\"\(done)\" data-other=\"\(create)\">✓</button>"
                : "<button class=\"btn card\" data-index=\"\(index)\" title=\"\(create)\" data-other=\"\(done)\">＋</button>"
        }
        h += "</div></header>"
        return h + inflection(t) + details(t) + definitions(t, index: index, source: nil) + "</article>"
    }

    private func inflection(_ t: TermResult) -> String {
        guard !t.inflectionRules.isEmpty else { return "" }
        return "<div class=\"inflection\"><span class=\"from\">\(escape(t.matchedText))</span> ← "
                + t.inflectionRules.map { "<span class=\"rule\">\(escape(inflectionName($0)))</span>" }.joined(separator: " ← ") + "</div>"
    }

    /// Accents, fréquences et prononciation.
    private func details(_ t: TermResult) -> String {
        var h = ""
        if options.showPitch, !t.pitches.isEmpty {
            h += "<div class=\"pitches\">" + uniquePitches(t.pitches).map { pitchHTML($0, reading: t.reading.isEmpty ? t.expression : t.reading) }.joined() + "</div>"
        }
        if options.showFrequencies, !t.frequencies.isEmpty {
            h += "<div class=\"freqs\">" + t.frequencies.map { "<span class=\"freq\"><b>\(escape($0.dictionaryTitle))</b> \(escape($0.display))</span>" }.joined() + "</div>"
        }
        if !t.ipa.isEmpty {
            h += "<div class=\"ipa\">" + Array(Set(t.ipa.map(\.transcription))).sorted().map { "<span>/\(escape($0))/</span>" }.joined(separator: " ") + "</div>"
        }
        return h
    }

    /// `source` : seulement ce dictionnaire, sans son nom ni ses exemples ; les rangs restent ceux du mot (`data-def`).
    private func definitions(_ t: TermResult, index: Int, source: String?) -> String {
        var h = "", lastDictionary = "", lastLine = ""
        for (rank, d) in t.definitions.enumerated() where source == nil || d.dictionaryTitle == source {
            if d.dictionaryTitle != lastDictionary {
                if !lastDictionary.isEmpty { h += "</section>" }
                h += "<section class=\"dict\" data-dictionary=\"\(attr(d.dictionaryTitle))\">"
                if source == nil { h += "<div class=\"dict-title\">\(escape(d.dictionaryTitle))</div>" }
                lastDictionary = d.dictionaryTitle
            }
            h += "<div class=\"definition\" data-def=\"\(index)-\(rank)\">"
            if options.showTags {
                var tags = (d.tags + d.termTags).filter { !$0.name.isEmpty }
                if source != nil {
                    // Une ligne en français, dite une seule fois ; il ne reste en étiquettes que les codes qu'elle ne connaît pas.
                    let line = WordTags.line(tags)
                    if !line.text.isEmpty, line.text != lastLine { h += "<div class=\"kind\">\(escape(line.text))</div>" }
                    (tags, lastLine) = (line.others, line.text)
                }
                if !tags.isEmpty {
                    h += "<div class=\"tags\">" + tags.map { "<span class=\"tag cat-\(attr($0.category))\" title=\"\(attr($0.notes))\">\(escape($0.name))</span>" }.joined() + "</div>"
                }
            }
            h += source == nil ? glossaryHTML(d.glossaryJSON, dictionaryId: d.dictionaryId)
                : shortGlosses(d.glossaryJSON) ?? glossaryHTML(WordExamples.removing(from: d.glossaryJSON), dictionaryId: d.dictionaryId)
            h += "</div>"
        }
        if !lastDictionary.isEmpty { h += "</section>" }
        return h
    }

    /// Traductions en quelques mots (JMdict français : « chambre », « pièce », « salle ») : en grand, sur une ligne. `nil` pour une
    /// définition rédigée ou mise en forme.
    private func shortGlosses(_ json: String) -> String? {
        guard let items = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String], !items.isEmpty,
              items.allSatisfy({ !$0.isEmpty && $0.count <= 60 && !$0.contains("\n") }) else { return nil }
        return "<div class=\"gloss short\">\(items.map(escape).joined(separator: ", "))</div>"
    }

    func headword(_ t: TermResult) -> String {
        let kanjiLinked = { (text: String) -> String in
            text.map { c in
                JapaneseText.isKanji(c) ? "<a class=\"k\" data-kanji=\"\(attr(String(c)))\">\(escape(String(c)))</a>" : escape(String(c))
            }.joined()
        }
        if let voice = voice(t) {
            let look = "class=\"voice\"", color = "var(--jp)", isBare = !options.showFurigana || voice.pieces.allSatisfy(\.reading.isEmpty)
            return "<span class=\"\(isBare ? "voiced bare" : "voiced")\">" + voice.pieces.map { piece in
                "<span>" + (isBare || piece.reading.isEmpty ? kanjiLinked(piece.text) : "<ruby>\(kanjiLinked(piece.text))<rt>\(escape(piece.reading))</rt></ruby>") + piece.svg(look, color: color) + "</span>"
            }.joined() + "<span class=\"after\">&#8203;" + voice.particle.svg(look, color: color) + "</span></span>"
                + (options.showFurigana || t.reading.isEmpty || t.reading == t.expression ? "" : "<span class=\"reading\">\(escape(t.reading))</span>")
        }
        guard options.showFurigana, t.reading != t.expression else {
            return "<span class=\"expr\">\(kanjiLinked(t.expression))</span>"
                + (t.reading != t.expression ? "<span class=\"reading\">\(escape(t.reading))</span>" : "")
        }
        return JapaneseText.distributeFurigana(t.expression, t.reading).map { seg in
            seg.reading.isEmpty ? kanjiLinked(seg.text)
                : "<ruby>\(kanjiLinked(seg.text))<rt>\(escape(seg.reading))</rt></ruby>"
        }.joined()
    }

    // MARK: Accent

    /// L'accent le plus courant : celui d'un dictionnaire installé, sinon celui de l'app. Un motif (« LHH ») garde son seul dessin : une place de
    /// chute n'en dirait pas tout, et le trait pourrait le contredire.
    private func voice(_ t: TermResult) -> PitchLine? {
        guard options.showPitch, t.pitches.first?.pattern == nil,
              let downstep = t.pitches.isEmpty ? accents?(t.expression, t.reading).first : t.pitches[0].downstep else { return nil }
        return PitchLine(JapaneseText.distributeFurigana(t.expression, t.reading), downstep: downstep)
    }

    func uniquePitches(_ list: [TermResult.Pitch]) -> [TermResult.Pitch] {
        var seen = Set<String>()
        return list.filter { seen.insert("\($0.downstep ?? -9)|\($0.pattern ?? "")").inserted }
    }

    /// Graphique d'accent (points hauts/bas reliés) + numéro de chute, comme Yomitan.
    func pitchHTML(_ p: TermResult.Pitch, reading: String) -> String {
        let morae = JapaneseText.morae(JapaneseText.katakanaToHiragana(reading, keepProlongedSoundMarks: true))
        guard !morae.isEmpty else { return "" }
        var highs: [Bool] = morae.indices.map { i in
            if let pattern = p.pattern, i < pattern.count { return Array(pattern)[i] == "H" }
            return JapaneseText.isMoraPitchHigh(i, downstep: p.downstep ?? 0)
        }
        // Particule suivante (point « fantôme ») : haute seulement en heiban.
        highs.append(p.pattern.map { Array($0).count > morae.count ? Array($0)[morae.count] == "H" : false }
                     ?? JapaneseText.isMoraPitchHigh(morae.count, downstep: p.downstep ?? 0))
        let step = 20.0, w = Double(highs.count) * step, top = 6.0, bottom = 22.0
        var path = ""
        var dots = ""
        for (i, high) in highs.enumerated() {
            let x = step * Double(i) + step / 2
            let y = high ? top : bottom
            path += (i == 0 ? "M" : "L") + "\(x) \(y) "
            let ghost = i == highs.count - 1
            dots += "<circle cx=\"\(x)\" cy=\"\(y)\" r=\"4\" class=\"\(ghost ? "ghost" : "dot")\"/>"
        }
        let kana = morae.map { "<span>\(escape($0))</span>" }.joined()
        let category = p.downstep.flatMap { JapaneseText.pitchCategory(reading, downstep: $0, isVerbOrAdjective: false)?.rawValue } ?? ""
        let label = p.downstep.map { "[\($0)]" } ?? (p.pattern ?? "")
        return """
            <div class="pitch"><svg width="\(Int(w))" height="28" viewBox="0 0 \(Int(w)) 28"><path d="\(path)"/>\(dots)</svg>\
            <div class="morae" style="width:\(Int(w))px">\(kana)</div><span class="pitch-num">\(escape(label)) \(escape(category))</span>\
            <span class="pitch-src">\(escape(p.dictionaryTitle))</span></div>
            """
    }

    // MARK: Glossaire

    func glossaryHTML(_ json: String, dictionaryId: Int64) -> String {
        guard let items = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed]) as? [Any] else {
            return ""
        }
        let rendered = items.compactMap { item -> String? in
            switch item {
            case let s as String: return escape(s)
            case let obj as [String: Any]:
                switch obj["type"] as? String {
                case "text": return escape(obj["text"] as? String ?? "")
                case "structured-content": return structured(obj["content"] as Any, dictionaryId: dictionaryId)
                case "image": return image(obj, dictionaryId: dictionaryId)
                default: return nil
                }
            case is [Any]: return nil   // [formeDeBase, règles] : entrée de déconjugaison, non affichée
            default: return nil
            }
        }
        guard !rendered.isEmpty else { return "" }
        if rendered.count == 1 || options.compactGlossary {
            return "<div class=\"gloss single\">" + rendered.joined(separator: " ; ") + "</div>"
        }
        return "<ol class=\"gloss\">" + rendered.map { "<li>\($0)</li>" }.joined() + "</ol>"
    }

    /// La fiche montrerait-elle quelque chose ? Un texte non blanc, ou une image que `isImage` sait lire, jugés sur le rendu lui-même.
    /// Le chemin donné à `isImage` est celui que cherche `MediaSchemeHandler`.
    func hasVisibleGlossary(_ json: String, isImage: (String) -> Bool) -> Bool {
        let html = glossaryHTML(json, dictionaryId: 0)
        if html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression).contains(where: { !$0.isWhitespace }) { return true }
        return html.components(separatedBy: " src=\"").dropFirst().contains { rest in
            guard let path = URL(string: String(rest.prefix { $0 != "\"" }))?.path else { return false }
            return isImage(String((path.removingPercentEncoding ?? path).drop { $0 == "/" }))
        }
    }

    /// Valeur d'un lien interne, `?query=相撲部屋&primary_reading=すもうべや`. Découpé à la main : avant iOS 17, `URLComponents` refuse un
    /// lien dont le japonais n'est pas codé.
    static func linkValue(_ name: String, in href: String) -> String? {
        guard href.hasPrefix("?") else { return nil }
        for part in href.dropFirst().prefix(while: { $0 != "#" }).split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.removingPercentEncoding ?? String($0) }
            if pair[0] == name { return pair.count == 2 ? pair[1] : nil }
        }
        return nil
    }

    static let allowedTags: Set<String> = ["br", "ruby", "rt", "rp", "table", "thead", "tbody", "tfoot", "tr", "td", "th",
                                           "span", "div", "ol", "ul", "li", "details", "summary", "a", "img"]
    static let allowedStyles: Set<String> = ["fontStyle", "fontWeight", "fontSize", "color", "background", "backgroundColor",
                                             "textDecorationLine", "textDecorationStyle", "textDecorationColor", "borderColor",
                                             "borderStyle", "borderRadius", "borderWidth", "clipPath", "verticalAlign",
                                             "textAlign", "textEmphasis", "textShadow", "margin", "marginTop", "marginLeft",
                                             "marginRight", "marginBottom", "padding", "paddingTop", "paddingLeft",
                                             "paddingRight", "paddingBottom", "wordBreak", "whiteSpace", "cursor", "listStyleType"]

    func structured(_ node: Any, dictionaryId: Int64) -> String {
        switch node {
        case let s as String:
            return escape(s).replacingOccurrences(of: "\n", with: "<br>")
        case let list as [Any]:
            return list.map { structured($0, dictionaryId: dictionaryId) }.joined()
        case let obj as [String: Any]:
            guard let tag = obj["tag"] as? String, Self.allowedTags.contains(tag) else {
                return structured(obj["content"] as Any, dictionaryId: dictionaryId)
            }
            if tag == "br" { return "<br>" }
            if tag == "img" { return image(obj, dictionaryId: dictionaryId) }
            var attrs = " class=\"gloss-sc-\(tag)\""
            if let data = obj["data"] as? [String: Any] {
                for (k, v) in data {
                    let key = k.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(String.init).joined()
                    attrs += " data-sc-\(key)=\"\(attr("\(v)"))\""
                }
            }
            if let style = obj["style"] as? [String: Any] {
                let css = style.compactMap { k, v -> String? in
                    guard Self.allowedStyles.contains(k) else { return nil }
                    let value = (v as? [Any]).map { $0.map { "\($0)" }.joined(separator: " ") } ?? "\(v)"
                    guard !value.contains(where: { "<>{};\"\\".contains($0) }) else { return nil }
                    let suffix = (v is NSNumber && !["fontWeight"].contains(k)) ? "em" : ""
                    return "\(kebab(k)):\(value)\(suffix)"
                }.joined(separator: ";")
                if !css.isEmpty { attrs += " style=\"\(attr(css))\"" }
            }
            for key in ["colSpan", "rowSpan"] {
                if let n = obj[key] as? Int { attrs += " \(key.lowercased())=\"\(n)\"" }
            }
            if let lang = obj["lang"] as? String { attrs += " lang=\"\(attr(lang))\"" }
            if tag == "a", let href = obj["href"] as? String {
                // Liens internes Yomitan « ?query=… » → nouvelle recherche ; liens externes → Safari.
                if let q = Self.linkValue("query", in: href) {
                    attrs += " data-query=\"\(attr(q))\" href=\"#\""
                } else if href.hasPrefix("http") {
                    attrs += " href=\"\(attr(href))\" target=\"_blank\""
                }
            }
            if tag == "details", obj["open"] as? Bool == true { attrs += " open" }
            var content = obj["content"] as Any
            // Nom donné par Jitendex à la phrase japonaise d'un exemple (« -b » : sa traduction).
            if options.showFurigana, let rubies, (obj["data"] as? [String: Any])?["content"] as? String == "example-sentence-a" {
                content = Self.addingReadings(to: content, from: rubies)
            }
            return "<\(tag)\(attrs)>\(structured(content, dictionaryId: dictionaryId))</\(tag)>"
        default:
            return ""
        }
    }

    /// Pose des `ruby` sur une phrase qui n'en a aucun. Un seul `ruby` fourni suffit à la laisser telle quelle : les
    /// lectures du dictionnaire sont plus sûres. La phrase est lue entière, pour le contexte, puis rendue morceau par
    /// morceau (le mot en couleur la coupe) ; une lecture à cheval sur deux morceaux n'est pas posée.
    static func addingReadings(to content: Any, from rubies: (String) -> [(range: NSRange, reading: String)]) -> Any {
        var text = "", hasRuby = false
        func collect(_ node: Any) {
            if let string = node as? String { text += string }
            if let list = node as? [Any] { list.forEach(collect) }
            if let object = node as? [String: Any] {
                if object["tag"] as? String == "ruby" { hasRuby = true }
                if let inner = object["content"] { collect(inner) }
            }
        }
        collect(content)
        guard !hasRuby else { return content }
        let readings = rubies(text)
        var start = 0   // début du morceau dans la phrase
        func place(_ node: Any) -> Any {
            if let string = node as? String {
                let piece = string as NSString
                var out: [Any] = [], done = 0
                for (range, reading) in readings where range.location >= start + done && NSMaxRange(range) <= start + piece.length {
                    let from = range.location - start
                    out.append(piece.substring(with: NSRange(location: done, length: from - done)))
                    out.append(["tag": "ruby", "content": [piece.substring(with: NSRange(location: from, length: range.length)),
                                                           ["tag": "rt", "content": reading]] as [Any]] as [String: Any])
                    done = from + range.length
                }
                out.append(piece.substring(from: done))
                start += piece.length
                return out
            }
            if let list = node as? [Any] { return list.map(place) }
            guard var object = node as? [String: Any], let inner = object["content"] else { return node }
            object["content"] = place(inner)
            return object
        }
        return place(content)
    }

    func image(_ obj: [String: Any], dictionaryId: Int64) -> String {
        guard let path = obj["path"] as? String, !path.contains("..") else { return "" }
        var style = ""
        if let w = obj["width"] as? Double { style += "width:\(w)\((obj["sizeUnits"] as? String) == "em" ? "em" : "px");" }
        if let h = obj["height"] as? Double { style += "height:\(h)\((obj["sizeUnits"] as? String) == "em" ? "em" : "px");" }
        if obj["pixelated"] as? Bool == true || (obj["imageRendering"] as? String) == "pixelated" { style += "image-rendering:pixelated;" }
        if (obj["appearance"] as? String) == "monochrome" { style += "filter:invert(1);" }
        let encoded = path.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
        let title = (obj["title"] as? String).map { " title=\"\(attr($0))\"" } ?? ""
        return "<img class=\"gloss-img\" src=\"\(Self.mediaScheme)://\(dictionaryId)/\(encoded)\" style=\"\(attr(style))\"\(title) loading=\"lazy\">"
    }

    // MARK: Document

    func document(body: String, dictionaries: [DictionaryInfo]) -> String {
        let styles = dictionaries.compactMap { d -> String? in
            guard let css = d.styles, !css.isEmpty else { return nil }
            return Self.scopeCSS(css, dictionary: d.title)
        }.joined(separator: "\n")
        return """
            <!doctype html><html lang="ja"><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="\(Self.resourcePolicy)">
            <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
            <style>\(Self.baseCSS.replacingOccurrences(of: "FONTSIZE", with: String(options.fontSize)))\(paletteCSS)</style>
            <style>\(styles)</style></head><body>\(body)<script>\(Self.script)</script></body></html>
            """
    }

    /// Préfixe chaque sélecteur du CSS d'un dictionnaire pour qu'il ne touche que ses définitions.
    static func scopeCSS(_ css: String, dictionary: String) -> String {
        let prefix = "[data-dictionary=\"\(dictionary.replacingOccurrences(of: "\"", with: "\\\""))\"]"
        // Une règle va jusqu'à son accolade fermante : Jitendex en imbrique (`li{… & ul{…}}`), et couper à la première
        // laissait la règle ouverte, qui avalait toutes les suivantes.
        var blocks: [Substring] = [], start = css.startIndex, depth = 0
        for i in css.indices {
            if css[i] == "{" { depth += 1 } else if css[i] == "}" {
                depth = max(depth - 1, 0)
                if depth == 0 { blocks.append(css[start..<i]); start = css.index(after: i) }
            }
        }
        var out = ""
        for block in blocks {
            guard let brace = block.firstIndex(of: "{") else { continue }
            let selectors = block[..<brace].trimmingCharacters(in: .whitespacesAndNewlines)
            let rules = block[block.index(after: brace)...]
            guard !selectors.hasPrefix("@"), !rules.contains("url(") else { continue }
            let scoped = selectors.split(separator: ",").map { "\(prefix) \($0.trimmingCharacters(in: .whitespaces))" }.joined(separator: ",")
            out += "\(scoped){\(rules)}\n"
        }
        return out
    }

    /// Variables du thème, après celles d'origine (elles les remplacent). Valeurs limitées à une couleur CSS simple.
    var paletteCSS: String {
        let safe = palette.filter { key, value in
            key.allSatisfy { $0.isLetter || $0.isNumber } && value.allSatisfy { $0.isHexDigit || "#(),. %rgba".contains($0) }
        }
        guard !safe.isEmpty else { return "" }
        let variables = safe.sorted { $0.key < $1.key }.map { "--\($0.key):\($0.value);" }.joined()
        return ":root{" + variables + derivedVariables(safe) + "}" + (Self.isLight(safe["bg"]) ? Self.lightTagsCSS : "")
    }

    /// Encres atténuées et filets tirés de l'encre du thème. Laissés aux valeurs d'origine, blanches, ils rendaient les
    /// furigana invisibles sur les thèmes clairs (recette 1.4.5).
    private func derivedVariables(_ palette: [String: String]) -> String {
        guard let ink = palette["fg"].flatMap(Self.rgb) else { return "" }
        let color = "\(ink.r),\(ink.g),\(ink.b)"
        let surfaces = [palette["bg"], palette["bg2"]].compactMap { $0.flatMap(Self.rgb) }
        // Texte informatif, même atténué : au moins 4,5:1 sur les deux fonds où il se pose.
        func readable(from opacity: Double) -> String {
            String(format: "%.2f", Self.opacity(of: ink, from: opacity, on: surfaces))
        }
        return "--fg2:rgba(\(color),\(readable(from: 0.66)));--fg3:rgba(\(color),\(readable(from: 0.46)));--line:rgba(\(color),.12);"
            + "color-scheme:\(Self.isLight(palette["bg"]) ? "light" : "dark");"
    }

    /// Plus petite opacité, à partir de `start`, qui atteint 4,5:1 sur chaque fond.
    static func opacity(of ink: (r: Int, g: Int, b: Int), from start: Double, on surfaces: [(r: Int, g: Int, b: Int)]) -> Double {
        func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
            func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.r / 255) + 0.7152 * channel(c.g / 255) + 0.0722 * channel(c.b / 255)
        }
        var opacity = start
        while opacity < 1 {
            let passes = surfaces.allSatisfy { surface in
                func mix(_ a: Int, _ b: Int) -> Double { Double(a) * opacity + Double(b) * (1 - opacity) }
                let one = luminance((mix(ink.r, surface.r), mix(ink.g, surface.g), mix(ink.b, surface.b)))
                let two = luminance((Double(surface.r), Double(surface.g), Double(surface.b)))
                return (max(one, two) + 0.05) / (min(one, two) + 0.05) >= 4.5
            }
            if passes { return opacity }
            opacity += 0.01
        }
        return 1
    }

    /// Étiquettes : les fonds d'origine sont sombres, illisibles sous une encre foncée.
    private static let lightTagsCSS = """
        .tag{background:rgba(0,0,0,.08)} .tag.cat-partOfSpeech{background:rgba(30,130,115,.20)}
        .tag.cat-popular,.tag.cat-frequent{background:rgba(190,100,50,.20)} .tag.cat-archaism,.tag.cat-dictionary{background:rgba(100,80,180,.18)}
        """

    private static func rgb(_ hex: String) -> (r: Int, g: Int, b: Int)? {
        guard hex.count == 7, hex.hasPrefix("#"), let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        return (value >> 16 & 255, value >> 8 & 255, value & 255)
    }

    private static func isLight(_ hex: String?) -> Bool {
        guard let color = hex.flatMap(rgb) else { return false }
        return 299 * color.r + 587 * color.g + 114 * color.b > 128_000
    }

    /// Écouter et Carte du premier mot sont dans l'en-tête de la fiche (`LookupPopup`) : masqués ici. Les autres
    /// résultats gardent les leurs, avec une zone de toucher de 44 points plus large que le dessin.
    static let baseCSS = """
        :root{color-scheme:dark;--fg:rgba(255,255,255,.94);--fg2:rgba(255,255,255,.58);--fg3:rgba(255,255,255,.36);
        --bg:#1b1d22;--bg2:#262931;--line:rgba(255,255,255,.08);--jp:#ff6154;--read:#4fd1c4;--ann:#f7ba3b;--ai:#9e8fff}
        *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
        body{margin:0;padding:14px 16px 40px;background:var(--bg);color:var(--fg);font:FONTSIZEpx/1.55 -apple-system,"Hiragino Sans",sans-serif;-webkit-text-size-adjust:none}
        article.term{padding:12px 0 16px;border-bottom:1px solid var(--line)}
        article.term:last-child{border-bottom:none}
        header{display:flex;align-items:flex-start;justify-content:space-between;gap:10px}
        .headword{font-size:1.75em;line-height:1.5;font-family:"Hiragino Mincho ProN","Hiragino Sans",serif}
        .headword rt{font-size:.42em;color:var(--fg2);font-family:"Hiragino Sans",sans-serif}
        .voiced>span{position:relative;display:inline-block} .voiced>.after{width:.34em;margin-right:-.34em}
        .voice{position:absolute;left:0;bottom:1.72em;width:100%;height:.14em;overflow:visible;pointer-events:none} .voiced.bare .voice{bottom:1.3em}
        .headword.big .voiced{display:inline-block;padding-top:.1em} .headword.big .voice{bottom:1.45em} .headword.big .bare .voice{bottom:1.2em}
        .headword .reading{font-size:.6em;color:var(--fg2);margin-left:10px}
        a.k{color:inherit;text-decoration:none;border-bottom:1px dotted var(--fg3)}
        .headword.big{font-size:min(5.5em,30vh,calc(84vw/var(--n)));line-height:1.35;text-align:center;margin:0 0 8px;overflow-wrap:anywhere} .headword.big rt{font-size:.2em} .headword.big a.k{border:none}
        .facts,.meaning{text-align:center} .facts,.kind{font-size:.85em;color:var(--fg2)} .kind{margin-bottom:2px}
        .meaning,.gloss.short{font-size:1.35em;line-height:1.35} .gloss.short{margin:2px 0 6px}
        table.forms{width:100%;border-collapse:collapse;table-layout:fixed} .forms th{width:27%;text-align:left;font:600 13px -apple-system,sans-serif;color:var(--fg2);padding:8px 6px;vertical-align:top}
        .forms tr:first-child th:not(:first-child){width:auto} .forms td{font-size:1.15em;line-height:1.9;padding:4px 6px;overflow-wrap:anywhere;vertical-align:top} .forms tr+tr{border-top:1px solid var(--line)}
        .forms small{display:block;font-size:.72em;font-weight:400;color:var(--fg2)} .forms .read{background:color-mix(in srgb,var(--read) 14%,transparent);border-radius:8px} .forms em{display:block;font:600 11px/1.6 -apple-system,sans-serif;color:var(--read)}
        .actions{display:flex;gap:10px;padding-top:6px} article.term[data-index="0"] .actions{display:none}
        .btn::after{content:"";position:absolute;inset:-5px}
        .btn{position:relative;border:none;border-radius:9px;background:var(--bg2);color:var(--fg);width:34px;height:34px;font-size:15px}
        .btn.card{background:var(--ann);color:#111;font-weight:700}
        .btn.playing{background:var(--read);color:#111}
        .inflection{font-size:.8em;color:var(--fg2);margin:2px 0 6px}
        .inflection .from{color:var(--jp)}
        .inflection .rule{background:var(--bg2);border-radius:6px;padding:1px 6px}
        .freqs{display:flex;flex-wrap:wrap;gap:6px;margin:6px 0}
        .freq{font-size:.72em;background:var(--bg2);border-radius:999px;padding:2px 9px;color:var(--fg2)}
        .freq b{color:var(--read);font-weight:600;margin-right:4px}
        .pitches{display:flex;flex-wrap:wrap;gap:14px;margin:6px 0}
        .pitch{position:relative;display:flex;flex-direction:column;gap:0;font-size:.75em;color:var(--fg2)}
        .pitch svg path{fill:none;stroke:var(--jp);stroke-width:1.6}
        .pitch svg .dot{fill:var(--jp)} .pitch svg .ghost{fill:var(--bg);stroke:var(--jp);stroke-width:1.4}
        .pitch .morae{display:flex;justify-content:space-around} .pitch .morae span{width:20px;text-align:center}
        .pitch-num{color:var(--fg)} .pitch-src{color:var(--fg3);font-size:.85em}
        .ipa{font-size:.8em;color:var(--fg2)}
        section.dict{margin-top:10px}
        .dict-title{font:600 10.5px/1.4 -apple-system;letter-spacing:.12em;text-transform:uppercase;color:var(--fg3);margin-bottom:4px}
        .definition{margin:4px 0 8px}
        .tags{display:flex;flex-wrap:wrap;gap:4px;margin-bottom:3px}
        .tag{font-size:.68em;border-radius:5px;padding:1px 6px;background:#3a3f4b;color:var(--fg)}
        .tag.cat-partOfSpeech{background:#2d4f4b} .tag.cat-popular{background:#5a3a2b} .tag.cat-frequent{background:#5a3a2b}
        .tag.cat-archaism,.tag.cat-dictionary{background:#3b3553}
        ol.gloss{margin:2px 0;padding-left:1.3em} ol.gloss li{margin:2px 0}
        .gloss.single{margin:2px 0}
        .gloss-sc-table{border-collapse:collapse;margin:4px 0} .gloss-sc-td,.gloss-sc-th{border:1px solid var(--line);padding:2px 6px}
        .gloss-img{max-width:100%;vertical-align:middle;border-radius:4px}
        details summary{color:var(--fg2)}
        a{color:var(--read)}
        .kanji-glyph{font:min(5.5em,30vh)/1.1 "Hiragino Mincho ProN",serif;text-align:center;margin:6px 0 10px}
        .readings{margin:4px 0} .readings .label{display:inline-block;width:1.6em;color:var(--jp);font-weight:700}
        .readings .on,.readings .kun{margin-right:10px}
        .marks{margin-top:14px;padding-top:8px;border-top:1px solid var(--line)}
        .others{margin-top:4px} .other{display:flex;align-items:baseline;gap:8px;width:100%;min-height:44px;padding:10px 0;border:none;border-top:1px solid var(--line);background:none;color:var(--fg);font:inherit;text-align:left}
        .other b{font-weight:600;white-space:nowrap} .other i{font-style:normal;font-size:.8em;color:var(--fg2);white-space:nowrap}
        .other span{flex:1;min-width:0;font-size:.85em;color:var(--fg2);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
        .example{padding:10px 0;border-bottom:1px solid var(--line)} .example .ja{font-size:1.1em;line-height:2} .example .ja rt{font-size:.5em;color:var(--fg2)}
        .example .ja ruby{border-bottom:1px dotted var(--fg3)} .example [data-sc-content="example-keyword"],.example [data-sc-content="bold-text"]{color:var(--jp)}
        .example .under{display:flex;align-items:baseline;gap:12px} .example .under span{flex:1} .example small{font-size:11px;color:var(--fg2)} .example .none{font-style:normal;font-size:.85em;color:var(--fg3)}
        .hint{font-size:.72em;color:var(--fg3);margin-top:14px}
        .empty{color:var(--fg2);padding:20px 0;text-align:center}
        .tapped{background:rgba(255,97,84,.35);border-radius:3px}
        """ + linksCSS

    /// Toucher un mot dans une définition → nouvelle recherche (popup imbriqué) ; kanji → fiche ;
    /// ▶︎ → audio ; ＋ → carte.
    static let script = """
        (function(){
        const post=(m)=>window.webkit&&window.webkit.messageHandlers.kyokasho&&window.webkit.messageHandlers.kyokasho.postMessage(m);
        // Bloc qui contient le texte : « li » et « td » en sont aussi, pas seulement `display:block`.
        function blockOf(el){while(el&&(el.tagName==='RUBY'||['inline','contents'].includes(getComputedStyle(el).display)))el=el.parentElement;return el}
        // S'arrête à la lecture écrite à côté du mot : « wallウォール » passait pour un mot mixte et donnait « w ».
        // Texte à droite du toucher, jamais au-delà d'un <br> ou du bloc : deux sens voisins ne se collent pas.
        function textAfter(node,offset,max){
          let out=node.textContent.slice(offset);
          const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT|NodeFilter.SHOW_ELEMENT,{acceptNode:(n)=>{
            let p=n.nodeType===1?n:n.parentElement;while(p){if(p.tagName==='RT'||p.tagName==='RP'||p.tagName==='SCRIPT'||p.tagName==='STYLE'||p.tagName==='BUTTON')return NodeFilter.FILTER_REJECT;p=p.parentElement}
            return NodeFilter.FILTER_ACCEPT}});
          walker.currentNode=node;
          const block=blockOf(node.parentElement);
          while(out.length<max){const n=walker.nextNode();if(!n||n.tagName==='BR')break;if(n.nodeType!==3)continue;if(n.parentElement.closest('.reading')&&!node.parentElement.closest('.reading'))break;if(blockOf(n.parentElement)!==block&&out.length>0)break;out+=n.textContent}
          return out.slice(0,max);
        }
        document.addEventListener('click',function(e){
          const t=e.target;
          const audio=t.closest('.audio');if(audio){post({type:'audio',term:audio.dataset.term,reading:audio.dataset.reading});audio.classList.add('playing');setTimeout(()=>audio.classList.remove('playing'),900);return}
          const other=t.closest('.other');if(other){post({type:'open',term:other.dataset.term,reading:other.dataset.reading});return}
          const card=t.closest('.btn.card,.btn.done');if(card){post({type:'card',index:parseInt(card.dataset.index)});
            // ✓ vient de `kyoFR`, une fois la carte créée. D'ici là, un second toucher serait compté comme doublon.
            card.classList.add('playing');card.disabled=true;setTimeout(()=>{card.classList.remove('playing');card.disabled=false},1500);return}
          const page=t.closest('[data-page]');if(page){post({type:'page',row:page.closest('.w-fr').dataset.row,rank:parseInt(page.dataset.page)});return}
          const next=t.closest('.next');if(next){const one=next.closest('.quote'),all=[...one.parentElement.children];one.hidden=true;all[(all.indexOf(one)+1)%all.length].hidden=false;return}
          const strokes=t.closest('.strokes');if(strokes){strokes.replaceWith(strokes.cloneNode(true));return}
          // Le dessin des traits se joue dès qu'il s'ouvre : il doit être visible, même dans le panneau étroit. Au toucher seulement :
          // rouvert par un retour sur la page, il ne doit pas la faire défiler (`PageScroll`).
          const sheet=t.closest('.drawing>summary');if(sheet)setTimeout(()=>{const d=sheet.parentElement;if(d.open)d.scrollIntoView({block:'nearest'})},0);
          if(t.closest('.forms,.tool,.dict-title'))return;
          const big=t.closest('.headword.big ruby'), under=big?big.querySelectorAll('[data-kanji]'):[];
          // Toute la case du grand mot compte, sa lecture comprise, quand elle ne surmonte qu'un kanji.
          const k=t.closest('[data-kanji]')||(under.length===1?under[0]:null);if(k){post({type:'kanji',character:k.dataset.kanji});return}
          const q=t.closest('[data-query]');if(q){e.preventDefault();post({type:'lookup',text:q.dataset.query,x:e.clientX,y:e.clientY});return}
          if(t.closest('a[href^=http]'))return;
          const r=document.caretRangeFromPoint(e.clientX,e.clientY);
          if(!r||r.startContainer.nodeType!==3)return;
          let c=r.startContainer,o=r.startOffset;
          let rt=c.parentElement;while(rt&&rt.tagName!=='RT')rt=rt.parentElement;
          const away=(box)=>Math.hypot(Math.max(box.left-e.clientX,e.clientX-box.right,0),Math.max(box.top-e.clientY,e.clientY-box.bottom,0));
          // Un furigana ne compte que touché, sinon la lettre la plus proche. Précaution pour iOS 16 : le WebKit du Mac ne rend
          // jamais un furigana quand le doigt est à côté, donc aucun test ne la prouve.
          if(rt&&away(rt.getBoundingClientRect())>0)rt=null;
          if(rt){
            // Furigana touché : le mot commence au texte qu'il surmonte. Celui du titre surmonte le mot déjà ouvert.
            const ruby=rt.closest('ruby');if(!ruby||rt.closest('.headword'))return;
            const w=document.createTreeWalker(ruby,NodeFilter.SHOW_TEXT);let base=null,n;
            while(n=w.nextNode()){const a=n.parentElement.closest('rt,rp');if(a===rt)break;if(!a)base=base||n;else if(a.tagName==='RT')base=null}
            if(!base)return;
            c=base;o=0;
          }
          // La lettre la plus proche du doigt, sans exiger qu'il soit dessus : l'interligne et les blancs comptent pour le mot
          // voisin. WebKit place le curseur avant ou après la lettre touchée, d'où les voisines.
          const blank=/[\\s,;:!?./，、；\\uDC00-\\uDFFF]/;
          if(!rt){
            let near=null;
            // Entre deux lignes, WebKit prend toujours celle du dessous : on regarde aussi juste au-dessus et juste en dessous.
            for(const y of [0,-14,14]){
              const at=y?document.caretRangeFromPoint(e.clientX,e.clientY+y):r;
              if(!at||at.startContainer.nodeType!==3||at.startContainer.parentElement?.closest('rt,rp,button'))continue;
              const node=at.startContainer,s=node.textContent,p=at.startOffset;
              for(const i of [p-2,p-1,p,p+1]){
                if(i<0||i>=s.length||blank.test(s[i]))continue;
                const one=document.createRange();one.setStart(node,i);one.setEnd(node,i+1);
                const box=one.getBoundingClientRect(),d=away(box);
                if(!near||d<near.d||(d===near.d&&node===near.node&&e.clientX>=box.left))near={node,i,d};
              }
              if(near&&near.d===0)break;
            }
            if(!near||near.d>24)return;
            c=near.node;o=near.i;
          }
          const tx=c.textContent;
          // Une définition latine envoie seulement le mot touché. Le japonais garde
          // le contexte à droite pour trouver les composés et les formes conjuguées.
          const words=/[\\p{Script=Latin}][\\p{Script=Latin}\\p{M}]*(?:['’-][\\p{Script=Latin}][\\p{Script=Latin}\\p{M}]*)*/gu;
          let z=o+1, text;
          for(const m of tx.matchAll(words)){
            if(m.index>o)break;
            if(o<m.index+m[0].length){
              o=m.index;z=o+m[0].length;
              // Un préfixe latin peut aussi commencer un composé comme USB端子, A4判 ou Tシャツ.
              const context=textAfter(c,o,Math.max(20,z-o+2));
              text=/^['’-]*[\\p{L}\\p{N}]/u.test(context.slice(z-o))
                ? context : m[0].normalize('NFC');
              break;
            }
          }
          if(text===undefined){
            if(o>=tx.length || /[\\s,;:!?./，、；]/u.test(tx[o]))return;
            text=textAfter(c,o,20);
          }
          if(!text.trim())return;
          document.querySelectorAll('.tapped').forEach(n=>{n.replaceWith(document.createTextNode(n.textContent))});
          try{const rr=document.createRange();rr.setStart(c,o);rr.setEnd(c,Math.min(z,c.length));const s=document.createElement('span');s.className='tapped';rr.surroundContents(s)}catch(_){}
          post({type:'lookup',text:text,x:e.clientX,y:e.clientY});
        });
        })();
        """

    // MARK: Échappement

    func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for c in s {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }

    func attr(_ s: String) -> String { escape(s).replacingOccurrences(of: "'", with: "&#39;") }

    func kebab(_ s: String) -> String {
        var out = ""
        for c in s { if c.isUppercase { out += "-" + c.lowercased() } else { out.append(c) } }
        return out
    }
}

extension Conjugation.Kind {
    /// Ce que la forme veut dire, sans terme de grammaire quand un mot simple suffit.
    var label: String {
        switch self {
        case .present: return String(localized: "Présent, futur", bundle: .main)
        case .past: return String(localized: "Passé", bundle: .main)
        case .te: return String(localized: "Enchaîner", bundle: .main)
        case .progressive: return String(localized: "En train de", bundle: .main)
        case .desire: return String(localized: "Vouloir", bundle: .main)
        case .potential: return String(localized: "Pouvoir", bundle: .main)
        case .passive: return String(localized: "Être (passif)", bundle: .main)
        case .causative: return String(localized: "Faire faire", bundle: .main)
        case .ba: return String(localized: "Si (〜ば)", bundle: .main)
        case .tara: return String(localized: "Si, quand (〜たら)", bundle: .main)
        case .volitional: return String(localized: "Faisons-le", bundle: .main)
        case .imperative: return String(localized: "Ordre", bundle: .main)
        case .request: return String(localized: "Demander", bundle: .main)
        case .adverb: return String(localized: "Adverbe", bundle: .main)
        }
    }
}
