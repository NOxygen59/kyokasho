// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import YomitanKit

/// Accents de hauteur (japonais de Tokyo) d'UniDic et de Kanjium, tirés par `tools/build_pitch_accents.py`. Une ligne par mot, triées par
/// octets : le fichier (8 Mo) n'est jamais lu en entier, on y cherche par moitiés. À ouvrir avec `Data(contentsOf:options: .mappedIfSafe)`.
public struct PitchAccents: Sendable {
    private let data: Data

    public init(_ data: Data) { self.data = data }

    /// Places de la chute, la plus courante d'abord (0 : pas de chute). Vide : accent inconnu, rien ne se montre.
    public func downsteps(_ expression: String, reading: String) -> [Int] {
        guard !expression.isEmpty else { return [] }
        let kana = JapaneseText.katakanaToHiragana(reading.isEmpty ? expression : reading, keepProlongedSoundMarks: true)
        let key = Array("\(expression)\t\(kana)\t".utf8)
        return data.withUnsafeBytes { bytes in
            var low = 0, high = bytes.count
            while low < high {
                var start = low + (high - low) / 2, end = start
                while start > low, bytes[start - 1] != 0x0A { start -= 1 }
                while end < high, bytes[end] != 0x0A { end += 1 }
                let line = UnsafeRawBufferPointer(rebasing: bytes[start..<end])
                if line.starts(with: key) {
                    let places = String(decoding: line.dropFirst(key.count), as: UTF8.self).split(separator: ",", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
                    // Fichier abîmé : une place illisible ou plus loin que le mot n'est jamais montrée.
                    return places.allSatisfy((0...JapaneseText.moraCount(kana)).contains) ? places : []
                }
                if line.lexicographicallyPrecedes(key) { low = end + 1 } else { high = start }
            }
            return []
        }
    }
}

/// La voix au-dessus d'un mot : haute ou basse à chaque kana lu, un morceau par furigana, puis sur la particule qui suit. C'est elle qui
/// distingue 端 (reste haut) de 橋 (redescend).
public struct PitchLine: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        public let text, reading: String
        /// Un par caractère de la lecture, ou du texte s'il n'en a pas.
        public let highs: [Bool]
        let before: Bool?, after: Bool?
    }
    public enum Stroke: Equatable, Sendable { case move(CGPoint), line(CGPoint), curve(CGPoint, CGPoint, CGPoint) }

    /// Un par morceau de furigana donné, dans le même ordre.
    public let pieces: [Piece]
    public let particle: Piece

    /// `nil` : pas de lecture, ou une chute plus loin que la fin du mot.
    public init?(_ segments: [JapaneseText.FuriganaSegment], downstep: Int) {
        let kana = segments.map { $0.reading.isEmpty ? $0.text : $0.reading }, morae = JapaneseText.morae(kana.joined())
        guard !morae.isEmpty, (0...morae.count).contains(downstep) else { return nil }
        let highs = morae.enumerated().flatMap { mora in mora.element.map { _ in JapaneseText.isMoraPitchHigh(mora.offset, downstep: downstep) } }
        let last = JapaneseText.isMoraPitchHigh(morae.count, downstep: downstep)
        var start = 0
        pieces = zip(segments, kana).map { segment, kana in
            let end = start + kana.count
            defer { start = end }
            return Piece(text: segment.text, reading: segment.reading, highs: Array(highs[start..<end]), before: start > 0 ? highs[start - 1] : nil, after: end < highs.count ? highs[end] : last)
        }
        particle = Piece(text: "", reading: "", highs: [last], before: highs[highs.count - 1], after: nil)
    }

    /// Les chutes d'un champ de carte écrit par l'app : « [0] [3] », ou vide. `nil` : un texte écrit à la main.
    public static func numbers(_ field: String) -> [Int]? {
        let found = field.split(separator: " ").compactMap { Int($0.dropFirst().dropLast()) }
        return found.map { "[\($0)]" }.joined(separator: " ") == field ? found : nil
    }

    /// Le mot d'une carte, ses furigana et le trait. Tout est écrit dans les balises : le modèle de carte garde sa propre mise en page.
    public func html(color: String) -> String {
        let hasReading = pieces.contains { !$0.reading.isEmpty }, escape = GlossaryRenderer().escape
        return (pieces + [particle]).map { piece in
            let kana = hasReading ? "<span style=\"display:block;font-size:.38em;opacity:.7;white-space:nowrap\">\(piece.reading.isEmpty ? "&nbsp;" : escape(piece.reading))</span>" : ""
            return "<span style=\"display:inline-block;position:relative;padding-top:.26em;min-width:.34em;line-height:1.2;vertical-align:bottom\">"
                + piece.svg("style=\"position:absolute;left:0;top:0;width:100%;height:.14em;overflow:visible\"", color: color) + kana + (piece.text.isEmpty ? "&nbsp;" : escape(piece.text)) + "</span>"
        }.joined()
    }
}

extension PitchLine.Piece {
    /// Le trait des kana hauts, ou celui des bas, dans un carré de côté 1 (0 : en haut). Chaque morceau dessine sa moitié d'une montée ou
    /// d'une descente : les morceaux se touchent sans se connaître.
    public func strokes(high: Bool) -> [PitchLine.Stroke] {
        let width = 1 / CGFloat(highs.count), bend = width * 0.22, y: CGFloat = high ? 0 : 1, near = (y + 0.5) / 2
        var out: [PitchLine.Stroke] = []
        for (index, level) in highs.enumerated() where level == high {
            let left = CGFloat(index) * width, right = left + width
            let previous = index > 0 ? highs[index - 1] : before, next = index + 1 < highs.count ? highs[index + 1] : after
            if let previous, previous != high {
                out += [.move(CGPoint(x: left, y: 0.5)), .curve(CGPoint(x: left + bend / 4, y: near), CGPoint(x: left + bend / 2, y: y), CGPoint(x: left + bend, y: y))]
            } else if index == 0 { out.append(.move(CGPoint(x: left, y: y))) }
            guard let next, next != high else { out.append(.line(CGPoint(x: right, y: y))); continue }
            out += [.line(CGPoint(x: right - bend, y: y)), .curve(CGPoint(x: right - bend / 2, y: y), CGPoint(x: right - bend / 4, y: near), CGPoint(x: right, y: 0.5))]
        }
        return out
    }

    /// Effacé exprès : le trait se cherche du regard, il ne l'attire pas.
    func svg(_ look: String, color: String) -> String {
        func number(_ point: CGPoint) -> String { String(format: "%.1f %.1f", point.x * 100, point.y * 100) }
        func path(_ high: Bool, _ ink: String) -> String {
            let d = strokes(high: high).map { stroke in
                switch stroke {
                case .move(let to): return "M" + number(to)
                case .line(let to): return "L" + number(to)
                case .curve(let one, let two, let to): return "C" + [one, two, to].map(number).joined(separator: " ")
                }
            }.joined()
            return d.isEmpty ? "" : "<path d=\"\(d)\" fill=\"none\" stroke-width=\"1.3\" vector-effect=\"non-scaling-stroke\" \(ink)/>"
        }
        return "<svg \(look) viewBox=\"0 0 100 100\" preserveAspectRatio=\"none\" aria-hidden=\"true\">"
            + path(true, "stroke=\"\(color)\" stroke-opacity=\".6\"") + path(false, "stroke=\"currentColor\" stroke-opacity=\".25\"") + "</svg>"
    }
}
