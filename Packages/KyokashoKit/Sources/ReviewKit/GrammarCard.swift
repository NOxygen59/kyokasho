// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB

/// Carte d'un point de grammaire. Elle se suffit à elle-même : ses phrases, son sens et son explication sont copiés dans la
/// carte, qui reste lisible sans le livre et si la fiche change. Rien de nouveau dans la base : seule sa clé la distingue.
public enum GrammarCard {
    static let keyPrefix = "grammar:"
    static let isGrammar = Column("key").like(keyPrefix + "%")

    /// Une phrase et sa traduction, déjà en HTML, la tournure entre `<b>` et `</b>`.
    public struct Sentence: Equatable, Sendable {
        public let ja, translation: String
        public init(ja: String, translation: String) { self.ja = ja; self.translation = translation }
    }

    /// `point` : identifiant de la fiche, jamais réutilisé. Le suffixe laisse la place à d'autres exercices sur le même point.
    public static func key(_ point: String) -> String { keyPrefix + point + ":sens" }

    public static func isGrammar(_ card: StudyCard) -> Bool { card.key.hasPrefix(keyPrefix) }

    static let sentenceFields = [("Phrase", "Traduction"), ("Phrase 2", "Traduction 2"), ("Phrase 3", "Traduction 3")]

    /// Champs d'une carte ; trois phrases au plus, la première est celle que montrent Anki et la liste des cartes.
    public static func fields(title: String, meaning: String, construction: String, explanation: String, trap: String,
                              sentences: [Sentence], source: String = "") -> [String: String] {
        var fields = ["Tournure": title, "Sens": meaning, "Construction": construction, "Explication": explanation, "Piège": trap, "Source": source]
        for (names, sentence) in zip(sentenceFields, sentences) {
            fields[names.0] = sentence.ja
            fields[names.1] = sentence.translation
        }
        return fields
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
