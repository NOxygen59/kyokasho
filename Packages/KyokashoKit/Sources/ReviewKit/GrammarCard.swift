// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB

/// Carte d'un point de grammaire. Elle se suffit à elle-même : ses phrases, son sens et son explication sont copiés dans la
/// carte, qui reste lisible sans le livre et si la fiche change. Rien de nouveau dans la base : seule sa clé la distingue.
public enum GrammarCard {
    static let keyPrefix = "grammar:"
    /// Une tournure d'une liste toute faite n'a pas de phrase : sa carte ressemble à celle d'un mot, et seule cette étiquette la range ici.
    public static let tag = "grammaire"
    static let isGrammar = Column("key").like(keyPrefix + "%") || Column("tags").like("%\"\(tag)\"%")

    /// Une phrase et sa traduction, déjà en HTML, la tournure entre `<b>` et `</b>`.
    public struct Sentence: Equatable, Sendable {
        public let ja, translation: String
        public init(ja: String, translation: String) { self.ja = ja; self.translation = translation }
    }

    /// `point` : identifiant de la fiche, jamais réutilisé. Le suffixe laisse la place à d'autres exercices sur le même point.
    public static func key(_ point: String) -> String { keyPrefix + point + ":sens" }

    /// `lesson` : `<livre>/<leçon>`, pour une leçon de manuel sans fiche. Le livre suit un ajout ou un retrait de pages (`ReviewStore.remapDocumentId`).
    public static func key(lesson: String) -> String { key(lessonMark + lesson) }
    private static let lessonMark = "manuel-"
    static func lessonPrefix(_ book: String) -> String { keyPrefix + lessonMark + book + "/" }

    public static func isGrammar(_ card: StudyCard) -> Bool { card.key.hasPrefix(keyPrefix) }

    static let sentenceFields = [("Phrase", "Traduction"), ("Phrase 2", "Traduction 2"), ("Phrase 3", "Traduction 3")]

    /// Champs d'une carte ; trois phrases au plus, la première est celle que montrent Anki et la liste des cartes.
    public static func fields(title: String, meaning: String, construction: String, explanation: String, trap: String,
                              sentences: [Sentence], source: String = "") -> [String: String] {
        var fields = ["Tournure": title, "Sens": meaning, "Construction": construction, "Explication": explanation, "Piège": trap, "Source": source].mapValues(escape)
        // « ~~ます~~ » : la partie qui tombe, barrée dans la fiche comme sur la carte.
        fields["Construction"] = fields["Construction"]?.replacingOccurrences(of: "~~(.+?)~~", with: "<s>$1</s>", options: .regularExpression)
        for (names, sentence) in zip(sentenceFields, sentences) {
            fields[names.0] = sentence.ja
            fields[names.1] = sentence.translation
        }
        return fields
    }

    /// Texte simple mis dans un champ de carte, qui est du HTML.
    public static func escape(_ text: String) -> String {
        [("&", "&amp;"), ("<", "&lt;"), (">", "&gt;")].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// Une phrase au format Anki (`食[た]べる`), la tournure entre `<b>` et `</b>`. Index en caractères ; une tournure qui commence
    /// ou finit au milieu d'un mot à furigana prend le mot entier.
    public static func markup(_ text: String, rubies: [(range: Range<Int>, reading: String)], mark: Range<Int>?) -> String {
        let chars = Array(text)
        let rubies = rubies.filter { !$0.range.isEmpty && $0.range.upperBound <= chars.count && $0.range.lowerBound >= 0 }
        let mark = mark.map { mark in
            let touched = rubies.map(\.range).filter { $0.overlaps(mark) }
            return min(mark.lowerBound, touched.map(\.lowerBound).min() ?? mark.lowerBound)..<max(mark.upperBound, touched.map(\.upperBound).max() ?? mark.upperBound)
        }
        // Les crochets et les espaces délimitent les furigana dans ce format : ceux du texte deviennent leurs jumeaux japonais.
        func escaped(_ part: ArraySlice<Character>) -> String {
            [("[", "［"), ("]", "］"), (" ", "　")].reduce(escape(String(part))) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        }
        var out = "", i = 0
        while i < chars.count {
            if i == mark?.lowerBound { out += "<b>" }
            if let ruby = rubies.first(where: { $0.range.lowerBound == i }) {
                out += (out.isEmpty ? "" : " ") + escaped(chars[ruby.range]) + "[\(ruby.reading)]"
                i = ruby.range.upperBound
            } else {
                out += escaped(chars[i...i])
                i += 1
            }
            if i == mark?.upperBound { out += "</b>" }
        }
        return out
    }

    /// Champs à montrer : la phrase change à chaque révision, pour retenir la tournure et non la phrase par cœur.
    public static func shown(_ card: StudyCard) -> [String: String] {
        guard isGrammar(card) else { return card.fields }
        let full = sentenceFields.filter { !(card.fields[$0.0] ?? "").isEmpty }
        guard !full.isEmpty else { return card.fields }
        let names = full[card.reps % full.count]
        var fields = card.fields
        fields["Phrase"] = card.fields[names.0]
        fields["Traduction"] = card.fields[names.1]
        // Seule la première phrase vient du livre cité.
        if names.0 != "Phrase" { fields["Source"] = "" }
        return fields
    }
}

public extension NoteTemplate {
    /// Recto : la phrase, la tournure en couleur. Verso : traduction, sens, construction, explication, piège.
    static var japaneseGrammar: NoteTemplate {
        NoteTemplate(
            name: "Japonais — grammaire",
            fieldNames: ["Tournure"] + GrammarCard.sentenceFields.flatMap { [$0.0, $0.1] } + ["Sens", "Construction", "Explication", "Piège", "Source"],
            front: """
                <div class="sentence">{{furigana:Phrase}}</div>
                """,
            back: """
                <div class="sentence">{{furigana:Phrase}}</div>
                {{#if Traduction}}<div class="translation">{{Traduction}}</div>{{/if}}
                <hr id="answer">
                <div class="point">{{Tournure}}</div>
                <div class="meaning">{{Sens}}</div>
                <div class="build">{{Construction}}</div>
                <div class="notes">{{Explication}}</div>
                {{#if Piège}}<div class="notes trap">⚠︎ {{Piège}}</div>{{/if}}
                {{#if Source}}<div class="source">{{Source}}</div>{{/if}}
                """,
            css: """
                .card { font-family: "Hiragino Sans", -apple-system, sans-serif; font-size: 20px; text-align: center;
                  color: #e8e6e1; background: #16181c; line-height: 1.5; padding: 12px; }
                .sentence { font-family: "Hiragino Mincho ProN", serif; font-size: 32px; line-height: 2; margin: 18px 0 8px; }
                .sentence b { color: #ff6f59; font-weight: 600; }
                .sentence rt { font-size: 0.42em; color: #9aa3ad; }
                .translation { font-size: 18px; color: #8d949c; }
                hr#answer { border: none; border-top: 1px solid #2c3036; margin: 16px 0; }
                .point { font-size: 28px; }
                .meaning { font-size: 21px; margin: 4px 0 10px; }
                .build { display: inline-block; padding: 3px 12px; border-radius: 8px; background: #22262c; font-size: 16px; color: #b9c0c8; }
                .notes { text-align: left; max-width: 640px; margin: 12px auto 0; font-size: 17px; color: #c9c6bf; }
                .source { font-size: 12px; color: #6d747c; margin-top: 14px; }
                """
        )
    }
}

public extension ReviewStore {
    /// Met la phrase d'un livre en tête d'une carte de grammaire, avec sa page. Seuls ses phrases et son origine changent : ni la
    /// planification, ni l'historique, ni les autres champs. Une phrase de livre déjà en tête est remplacée ; si les
    /// trois places sont prises, la première laisse la sienne. Faux : pas de carte.
    func putBookSentence(_ sentence: GrammarCard.Sentence, source: String, documentId: String, page: Int, key: String) throws -> Bool {
        try writer.write { db in
            guard var card = try StudyCard.filter(Column("key") == key).fetchOne(db) else { return false }
            // Libre : phrase et traduction vides. Une traduction seule a été écrite à la main.
            let empty = GrammarCard.Sentence(ja: "", translation: "")
            var kept = GrammarCard.sentenceFields.map { GrammarCard.Sentence(ja: card.fields[$0.0] ?? "", translation: card.fields[$0.1] ?? "") }
            if !(card.fields["Source"] ?? "").isEmpty || !kept.contains(empty) { kept.removeFirst() }
            kept.removeAll { $0 == empty }
            for (names, item) in zip(GrammarCard.sentenceFields, [sentence] + kept + [empty, empty]) {
                card.fields[names.0] = item.ja
                card.fields[names.1] = item.translation
            }
            card.fields["Source"] = source
            card.sourceDocumentId = documentId
            card.sourcePage = page
            card.modifiedAt = Date()
            try card.update(db, columns: ["fields", "sourceDocumentId", "sourcePage", "modifiedAt"])
            return true
        }
    }
}
