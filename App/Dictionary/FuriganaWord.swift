// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import ReaderCore
import SwiftUI
import YomitanKit

extension DictionaryModel {
    /// Accents rangés dans le paquet ; `nil` dans une compilation qui ne les a pas.
    nonisolated static let accents: PitchAccents? = {
        guard let url = Bundle.main.url(forResource: "accents", withExtension: "tsv") else { return nil }
        do { return PitchAccents(try Data(contentsOf: url, options: .mappedIfSafe)) } catch {
            Diagnostics.failure("accents_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true)
            return nil
        }
    }()

    /// Vide : accent inconnu, ou intonations coupées dans les réglages. Rien ne se montre.
    func downsteps(_ expression: String, _ reading: String) -> [Int] {
        profile.display.showPitch ? Self.accents?.downsteps(expression, reading: reading) ?? [] : []
    }

    /// Le mot d'une carte avec son trait, pour le dos : l'accent de la carte (« [2] »), sinon celui de l'app. `nil` si l'accent est inconnu, ou si
    /// l'accent ou les furigana ont été écrits à la main : la carte s'affiche alors telle quelle.
    func voicedWord(_ fields: [String: String]) -> String? {
        let word = fields["Mot"] ?? "", reading = fields["Lecture"] ?? ""
        guard profile.display.showPitch, fields["Furigana"] == CardFields.furigana(word, reading), let own = PitchLine.numbers(fields["Accent"] ?? ""),
              let downstep = own.first ?? downsteps(word, reading).first else { return nil }
        return PitchLine(JapaneseText.distributeFurigana(word, reading), downstep: downstep)?.html(color: UIColor(Atelier.Tint.japanese).hexString)
    }
}

/// Un mot, sa lecture au-dessus des kanji (`JapaneseText.distributeFurigana`, comme les fiches) et, si l'accent est connu, un trait effacé
/// qui monte et descend avec la voix.
struct FuriganaWord: View {
    let expression: String
    let segments: [JapaneseText.FuriganaSegment]
    var size: CGFloat = 19
    var font = "HiraginoSans-W6"
    var accent: Int?
    /// Un petit が après le mot : la voix redescend-elle, ou reste-t-elle haute ?
    var showsParticle = false

    var body: some View {
        let hasReading = segments.contains { !$0.reading.isEmpty }, line = accent.flatMap { PitchLine(segments, downstep: $0) }
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                column(segment.reading, Text(verbatim: segment.text).foregroundColor(Atelier.textPrimary), hasReading, line?.pieces[index])
            }
            if let line {
                // L'espace sans largeur garde la hauteur d'une lettre du mot : le trait reste à la même hauteur.
                column("", Text(verbatim: "\u{200B}") + Text(verbatim: showsParticle ? "が" : "").font(.custom(font, fixedSize: size * 0.56)).foregroundColor(Atelier.textTertiary),
                       hasReading, line.particle)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: hasReading ? expression + ", " + segments.map { $0.reading.isEmpty ? $0.text : $0.reading }.joined() : expression))
    }

    private func column(_ reading: String, _ text: Text, _ hasReading: Bool, _ piece: PitchLine.Piece?) -> some View {
        VStack(spacing: 0) {
            // Ligne de lecture gardée vide sous les kana : toutes les formes restent sur la même ligne de base.
            if hasReading {
                Text(verbatim: reading.isEmpty ? " " : reading)
                    .font(.custom("HiraginoSans-W3", fixedSize: size * 0.53)).foregroundStyle(Atelier.textTertiary)
                    .lineLimit(1).fixedSize()
            }
            text.font(.custom(font, fixedSize: size)).lineLimit(1).fixedSize()
        }
        .padding(.top, piece == nil ? 0 : size * 0.25)
        .frame(minWidth: piece?.text == "" ? size * 0.34 : nil)
        .overlay(alignment: .top) { if let piece { VoiceTrace(piece: piece, width: max(1, size * 0.035)).frame(height: size * 0.15) } }
    }
}

extension FuriganaWord {
    /// Un mot des leçons, avec son accent le plus courant ; plus petit s'il dépasse cette largeur.
    init(_ base: String, _ reading: String, size: CGFloat, within width: CGFloat, _ dictionary: DictionaryModel, showsParticle: Bool = false) {
        // Mot sans lecture en kana (certains dictionnaires répètent le mot) : celle de l'analyseur, comme dans les phrases. L'accent, lui, ne se devine pas.
        let isRead = !(reading.isEmpty ? base : reading).contains(where: Furigana.isKanji)
        let kana = isRead ? reading : Furigana.completeReading(for: base, preferred: nil)
        let segments = JapaneseText.distributeFurigana(base, kana)
        self.init(expression: base, segments: segments, size: Self.fitting(size, segments, within: width), font: "HiraMinProN-W6",
                  accent: dictionary.downsteps(base, reading).first, showsParticle: showsParticle)
    }

    static func fitting(_ size: CGFloat, _ segments: [JapaneseText.FuriganaSegment], within width: CGFloat) -> CGFloat {
        min(size, width / segments.reduce(0.62) { $0 + max(CGFloat($1.text.count), CGFloat($1.reading.count) * 0.53) })
    }
}

/// Le trait d'un morceau de mot. Effacé exprès : il se cherche du regard, il ne l'attire pas pendant la lecture.
private struct VoiceTrace: View {
    let piece: PitchLine.Piece, width: CGFloat

    var body: some View {
        ZStack {
            Trace(strokes: piece.strokes(high: true)).stroke(Atelier.Tint.japanese.opacity(0.6), lineWidth: width)
            Trace(strokes: piece.strokes(high: false)).stroke(Atelier.textTertiary.opacity(0.45), lineWidth: width)
        }
    }

    private struct Trace: Shape {
        let strokes: [PitchLine.Stroke]

        func path(in rect: CGRect) -> Path {
            func place(_ point: CGPoint) -> CGPoint { CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height) }
            return Path { path in
                for stroke in strokes {
                    switch stroke {
                    case .move(let to): path.move(to: place(to))
                    case .line(let to): path.addLine(to: place(to))
                    case .curve(let one, let two, let to): path.addCurve(to: place(to), control1: place(one), control2: place(two))
                    }
                }
            }
        }
    }
}
