// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Liens d'une fiche, posés par l'app dans la page déjà affichée (`kyoFR`) : place → contenu. Lire la base et les livres prend
/// du temps, la fiche ne l'attend pas.
///
/// Jamais de `<button>` : `FrenchRow.script` prendrait son toucher pour celui d'une traduction.
extension GlossaryRenderer {
    /// Places des liens, dans l'ordre de la page. Celles d'un mot : kanji, livres, mots proches ; d'un kanji : dessin, lectures, mots.
    static func linkPlace(_ rank: Int, _ content: String = "") -> String { "<div class=\"links\" data-def=\"l-\(rank)\">\(content)</div>" }

    private func title(_ text: String) -> String { "<div class=\"dict-title\">\(escape(text))</div>" }

    public func rows(_ links: CardLinks.WordLinks) -> [String: String] {
        var rows: [String: String] = [:]
        if !links.kanji.isEmpty {
            rows["l-0-0"] = title(links.kanji.count == 1 ? String(localized: "Son kanji", bundle: .main) : String(localized: "Ses kanjis", bundle: .main)) + tiles(links.kanji)
        }
        if !links.near.isEmpty { rows["l-2-0"] = title(String(localized: "Mots proches", bundle: .main)) + links.near.map { line($0) }.joined() }
        return rows
    }

    /// `known` : mots déjà lus dans un livre ; ils passent devant. `nil` : les livres ne sont pas encore lus, pas de liste.
    public func rows(_ links: CardLinks.KanjiLinks, known: Set<String>? = []) -> [String: String] {
        var rows: [String: String] = [:]
        let parts = links.parts.isEmpty ? "" : title(String(localized: "Fait de", bundle: .main)) + tiles(links.parts)
        if !(links.strokes.isEmpty && parts.isEmpty) { rows["l-0-0"] = drawing(links.strokes) + parts + Self.drawingCredit }
        if links.readings.contains(where: { $0.word != nil }) { rows["l-1-0"] = readings(links.readings) }
        if let known, !links.words.isEmpty {
            let words = links.words.filter { known.contains($0.expression) } + links.words.filter { !known.contains($0.expression) }
            let lines = words.map { line($0, note: known.contains($0.expression) ? String(localized: "dans tes livres", bundle: .main) : nil) }
            let rest = lines.dropFirst(8)
            rows["l-2-0"] = title(known.isEmpty ? String(localized: "Mots avec ce kanji", bundle: .main) : String(localized: "Mots avec ce kanji · ceux de tes livres d'abord", bundle: .main))
                + lines.prefix(8).joined()
                + (rest.isEmpty ? "" : "<details><summary class=\"tool\">\(String(localized: "Voir les \(lines.count) mots", bundle: .main))</summary>\(rest.joined())</details>")
        }
        return rows
    }

    /// Une phrase à la fois ; « Suivante » passe à l'autre dans la page, sans repasser par l'app.
    public func row(_ quotes: [BookQuote], pages: Int) -> [String: String] {
        guard !quotes.isEmpty else { return [:] }
        let body = quotes.enumerated().map { rank, quote in
            let text = escape(String(quote.text[..<quote.mark.lowerBound])) + "<em>\(escape(String(quote.text[quote.mark])))</em>" + escape(String(quote.text[quote.mark.upperBound...]))
            return "<div class=\"quote\"\(rank == 0 ? "" : " hidden")><p lang=\"ja\">\(text)</p><small>\(escape(quote.place))</small><div class=\"acts\">"
                + (quote.open.map { "<a class=\"act\" data-page=\"\(rank)\">\(escape($0))</a>" } ?? "")
                + (quotes.count > 1 ? "<a class=\"act next\">\(String(localized: "Suivante", bundle: .main))</a>" : "") + "</div></div>"
        }.joined()
        let count = pages == 1 ? String(localized: "Dans tes livres · 1 page", bundle: .main) : String(localized: "Dans tes livres · \(pages) pages", bundle: .main)
        return ["l-1-0": title(count) + "<div>\(body)</div>"]
    }

    private func tiles(_ kanji: [CardLinks.Kanji]) -> String {
        "<div class=\"tiles\">" + kanji.map { one in
            let shown = "<b lang=\"ja\">\(escape(one.shown))</b><span>" + (one.reading.isEmpty ? "" : "<i lang=\"ja\">\(escape(one.reading))</i>") + "\(escape(one.meaning))</span>"
            // Composant qu'aucun dictionnaire ne connaît (咅) : montré, mais sans fiche à ouvrir.
            return one.meaning.isEmpty ? "<div class=\"tile\">\(shown)</div>" : "<a class=\"tile\" data-kanji=\"\(attr(one.character))\">\(shown)</a>"
        }.joined() + "</div>"
    }

    private func line(_ word: CardLinks.Word, note: String? = nil) -> String {
        "<a class=\"other\" data-term=\"\(attr(word.expression))\" data-reading=\"\(attr(word.reading))\"><b lang=\"ja\">\(escape(word.expression))</b>"
            + (word.reading == word.expression ? "" : "<i lang=\"ja\">\(escape(word.reading))</i>")
            + "<span>\(word.isOpposite ? String(localized: "contraire", bundle: .main) + " : " : "")\(escape(word.gloss))</span>" + (note.map { "<small>\(escape($0))</small>" } ?? "") + "</a>"
    }

    /// Les traits se dessinent l'un après l'autre à l'ouverture ; toucher le dessin recommence.
    private func drawing(_ strokes: [String]) -> String {
        guard !strokes.isEmpty else { return "" }
        let ghost = strokes.map { "<path class=\"ghost\" d=\"\(attr($0))\"/>" }.joined()
        let ink = strokes.enumerated().map { "<path pathLength=\"1\" style=\"animation-delay:\(String(format: "%.2f", Double($0) * 0.55))s\" d=\"\(attr($1))\"/>" }.joined()
        return "<details class=\"drawing\"><summary class=\"tool\">\(String(localized: "Voir l'ordre des traits", bundle: .main))</summary>"
            + "<svg class=\"strokes\" viewBox=\"0 0 109 109\">\(ghost)\(ink)</svg><small>\(String(localized: "Touche le dessin pour recommencer.", bundle: .main))</small></details>"
    }

    /// CC BY-SA : visible sans ouvrir le dessin, car « Fait de » en vient aussi.
    static let drawingCredit = "<small class=\"credit\"><a href=\"https://kanjivg.tagaini.net\">KanjiVG</a> © Ulrich Apel, <a href=\"https://creativecommons.org/licenses/by-sa/3.0/\">CC BY-SA 3.0</a></small>"

    /// Lectures qui ont un mot, chacune avec le sien ; les autres ensuite, sur une ligne.
    private func readings(_ readings: [CardLinks.KanjiLinks.Reading]) -> String {
        let used = readings.compactMap { one in
            one.word.map { word in
                "<a class=\"other\" data-term=\"\(attr(word.expression))\" data-reading=\"\(attr(word.reading))\"><b class=\"\(one.isOn ? "on" : "kun")\" lang=\"ja\">\(reading(one.label))</b>"
                    + "<b lang=\"ja\">\(escape(word.expression))</b><i lang=\"ja\">\(escape(word.reading))</i><span>\(escape(word.gloss))</span></a>"
            }
        }
        let rest = readings.filter { $0.word == nil }.map { reading($0.label) }
        return title(String(localized: "Lectures, avec un mot pour chacune", bundle: .main)) + used.joined()
            + (rest.isEmpty ? "" : "<div class=\"rest\">\(String(localized: "Plus rares :", bundle: .main)) <span lang=\"ja\">\(rest.joined(separator: "、"))</span></div>")
    }

    /// « つく.る » : les kana écrits après le kanji sont plus pâles. « -べ » (en fin de mot) s'écrit sans son tiret.
    func reading(_ label: String) -> String {
        let label = label.filter { $0 != "-" }, halves = label.split(separator: ".", maxSplits: 1).map(String.init)
        return halves.count == 2 ? "\(escape(halves[0]))<span class=\"oku\">\(escape(halves[1]))</span>" : escape(label)
    }

    static let linksCSS = """
        .links .w-fr>*+.dict-title{margin-top:18px} .links:not(:empty){margin-top:16px} .links .w-fr{line-height:1.45}
        .links:has(.w-fr) .plain{display:none} [hidden]{display:none!important}
        .tiles{display:flex;flex-wrap:wrap;gap:8px} .tile{display:flex;align-items:center;gap:10px;min-height:56px;padding:6px 14px 6px 10px;border-radius:12px;background:var(--bg2);color:var(--fg)}
        .tile b{font:400 2em/1.2 "Hiragino Mincho ProN",serif} .tile span{font-size:.85em;color:var(--fg2);max-width:11em} .tile i{display:block;font-size:1.05em!important;color:var(--fg)!important;margin:0!important}
        a.other,a.tile,a.act{text-decoration:none;cursor:pointer} .other small{font-size:11px;color:var(--read);white-space:nowrap}
        .other .on,.other .kun{min-width:4.2em;color:var(--jp)} .other .kun{color:var(--read)} .oku{opacity:.6} .links .rest{font-size:.85em;color:var(--fg2);padding-top:6px}
        .quote p{font-size:1.1em;line-height:1.7;margin:2px 0} .quote em{font-style:normal;color:var(--jp);font-weight:600} .quote small,.drawing small,.credit{font-size:11px;color:var(--fg2)} .credit{display:block;margin-top:8px}
        .acts{display:flex;gap:20px} .act,.tool{display:inline-flex;align-items:center;min-height:44px;font:600 14px -apple-system,sans-serif;color:var(--ai)!important}
        .drawing{text-align:center} .drawing small{display:block} .tool{cursor:pointer} .strokes{display:block;width:min(240px,60vw);margin:0 auto;border-radius:12px;background:var(--bg2);cursor:pointer}
        .strokes path{fill:none;stroke:var(--fg);stroke-width:3.6;stroke-linecap:round;stroke-linejoin:round;stroke-dasharray:1;stroke-dashoffset:1;animation:kyo-draw .5s ease-in-out forwards}
        .strokes .ghost{stroke:var(--fg3);opacity:.35;stroke-dasharray:none;animation:none} @keyframes kyo-draw{to{stroke-dashoffset:0}}
        @media (prefers-reduced-motion:reduce){.strokes path{animation:none;stroke-dashoffset:0}}
        """
}
