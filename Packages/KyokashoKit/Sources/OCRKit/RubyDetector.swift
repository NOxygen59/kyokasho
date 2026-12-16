// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
import Foundation

/// Repère une zone de texte **horizontal** qui porte des furigana, par l'image seule : une petite ligne d'encre collée
/// au-dessus d'une ligne de texte. Large exprès : une fausse alerte coûte une relecture de quelques secondes, un oubli
/// coûte un furigana. Mesuré au banc (36 zones annotées de 426) : 32 trouvées, 47 zones envoyées.
public enum RubyDetector {
    /// Encre d'une zone, une ligne de points après l'autre (vrai = encre).
    struct Ink { var points: [(x: Int, y: Int)], width: Int, height: Int }

    public static func hasRuby(_ image: CGImage) -> Bool { ink(image).map(hasRuby) ?? false }

    static func ink(_ image: CGImage) -> Ink? {
        let w = image.width, h = image.height
        guard w >= 8, h >= 8 else { return nil }
        var gray = [UInt8](repeating: 255, count: w * h)
        let drawn = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var histogram = [Int](repeating: 0, count: 256)
        for v in gray { histogram[Int(v)] += 1 }
        func percentile(_ p: Double) -> Int {
            var seen = 0
            for v in 0..<256 { seen += histogram[v]; if Double(seen) > p * Double(gray.count - 1) { return v } }
            return 255
        }
        let dark = percentile(0.01), light = percentile(0.90)
        guard light - dark >= 60 else { return nil }
        // À mi-chemin entre papier et encre : le verso, pâle, reste dehors.
        var points: [(x: Int, y: Int)] = []
        for y in 0..<h { for x in 0..<w where 2 * Int(gray[y * w + x]) < dark + light { points.append((x, y)) } }
        return points.count < 50 ? nil : Ink(points: points, width: w, height: h)
    }

    static func hasRuby(_ ink: Ink) -> Bool {
        let w = ink.width, h = ink.height
        func rows(_ slope: Double) -> [Int] {
            ink.points.map { min(h - 1, max(0, Int((Double($0.y) + slope * (Double($0.x) - Double(w) / 2)).rounded()))) }
        }
        func profile(_ rows: [Int]) -> [Int] { rows.reduce(into: [Int](repeating: 0, count: h)) { $0[$1] += 1 } }
        // Page un peu penchée : l'encre est inclinée jusqu'au profil le plus net.
        var best = (score: -1.0, rows: [Int]())
        for k in (-12...12).sorted(by: { abs($0) < abs($1) }) {
            let r = rows(Double(k) / 400), p = profile(r)
            let score = zip(p, p.dropFirst()).reduce(0.0) { $0 + Double(($1.0 - $1.1) * ($1.0 - $1.1)) }
            if score > best.score { best = (score, r) }
        }
        func bands(_ profile: [Int], least: Double) -> [Range<Int>] {
            var out: [Range<Int>] = [], start: Int?
            for y in 0...profile.count {
                let on = y < profile.count && Double(profile[y]) >= least
                if on, start == nil { start = y }
                if !on, let s = start { if y - s >= 3 { out.append(s..<y) }; start = nil }
            }
            return out
        }
        let whole = profile(best.rows)
        let heights = bands(whole, least: max(2, 0.1 * Double(whole.max() ?? 0))).map(\.count)
        guard let tallest = heights.max() else { return false }
        let lines = heights.filter { Double($0) >= 0.6 * Double(tallest) }.sorted()
        let line = Double(lines[lines.count / 2] + lines[(lines.count - 1) / 2]) / 2
        // Par morceaux de quatre signes : un mot annoté ne se noie pas dans la ligne.
        let window = max(8, Int(4 * line)), step = max(4, window / 2)
        for left in stride(from: 0, to: max(1, w - window / 2), by: step) {
            var counts = [Int](repeating: 0, count: h), low = [Int](repeating: .max, count: h), high = [Int](repeating: -1, count: h)
            for (i, point) in ink.points.enumerated() where point.x >= left && point.x < left + window {
                let y = best.rows[i]
                counts[y] += 1; low[y] = min(low[y], point.x); high[y] = max(high[y], point.x)
            }
            let found = bands(counts, least: 1)
            for (small, text) in zip(found, found.dropFirst()) {
                let a = Double(small.count), b = Double(text.count)
                guard a >= 0.25 * line, a <= 0.65 * line, b >= 0.7 * line, b <= 1.35 * line,
                      Double(text.lowerBound - small.upperBound) <= 0.4 * line else { continue }
                if Double(high[small].max()! - low[small].min()! + 1) >= 0.4 * line { return true }
            }
        }
        return false
    }
}
