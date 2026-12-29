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

/// La courbe d'un mot : ses mores, basses ou hautes, puis la particule qui suit. C'est elle qui distingue 端 (reste haut) de 橋 (redescend).
public struct PitchCurve: Equatable, Sendable {
    public let morae: [String]
    /// Une place de plus que `morae` : la particule.
    public let highs: [Bool]

    /// `nil` : pas de lecture, ou une chute plus loin que la fin du mot.
    public init?(reading: String, downstep: Int) {
        let morae = JapaneseText.morae(reading)
        guard !morae.isEmpty, (0...morae.count).contains(downstep) else { return nil }
        self.morae = morae
        highs = (0...morae.count).map { JapaneseText.isMoraPitchHigh($0, downstep: downstep) }
    }

    /// Les chutes d'un champ de carte écrit par l'app : « [0] [3] », ou vide. `nil` : un texte écrit à la main.
    public static func numbers(_ field: String) -> [Int]? {
        let found = field.split(separator: " ").compactMap { Int($0.dropFirst().dropLast()) }
        return found.map { "[\($0)]" }.joined(separator: " ") == field ? found : nil
    }

    /// Dessin pour une carte, dans la couleur du texte. Tout est en SVG : le modèle de carte habille les `span` à sa façon.
    public var svg: String {
        let step = 24.0, top = 7.0, bottom = 23.0, width = Double(highs.count) * step
        let points = highs.enumerated().map { (x: step * (Double($0.offset) + 0.5), y: $0.element ? top : bottom) }
        let dots = points.enumerated().map { "<circle cx=\"\($0.element.x)\" cy=\"\($0.element.y)\" r=\"3.5\"\($0.offset == morae.count ? " fill=\"none\"" : "")/>" }
        let kana = zip(morae, points).map { "<text x=\"\($0.1.x)\" y=\"46\" text-anchor=\"middle\" font-size=\"15\" stroke=\"none\">\(GlossaryRenderer().escape($0.0))</text>" }
        // Le trait s'arrête au bord du point creux.
        let last = points[morae.count], before = points[morae.count - 1], length = hypot(last.x - before.x, last.y - before.y)
        let edge = (x: last.x - (last.x - before.x) * 3.5 / length, y: last.y - (last.y - before.y) * 3.5 / length)
        let line = (points.dropLast() + [edge]).map { "\($0.x),\($0.y)" }.joined(separator: " ")
        return "<svg width=\"\(Int(width))\" height=\"50\" viewBox=\"0 0 \(Int(width)) 50\" fill=\"currentColor\" stroke=\"currentColor\" stroke-width=\"1.5\" style=\"vertical-align:middle\">"
            + "<polyline points=\"\(line)\" fill=\"none\"/>" + dots.joined() + kana.joined() + "</svg>"
    }
}
