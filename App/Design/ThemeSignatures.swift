// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Dessins originaux des palettes et signatures des styles. Réservés au fond de l'interface, jamais au PDF.
/// Nombre de tracés borné, aucune animation, image, police externe ou couche de flou supplémentaire.
extension ThemeBackdrop {
    private static var fine: CGFloat { 0.8 }

    static func paper(_ c: inout GraphicsContext, _ s: CGSize, _ t: Theme) {
        // Feuille blanche : grande marge de cahier et lignes espacées, sans quadrillage technique.
        var p = Path()
        let margin = min(64, s.width * 0.12)
        p.move(to: CGPoint(x: margin, y: 0)); p.addLine(to: CGPoint(x: margin, y: s.height))
        for i in 1...min(60, max(1, Int(s.height / 34))) {
            let y = CGFloat(i) * 34
            p.move(to: CGPoint(x: margin + 18, y: y)); p.addLine(to: CGPoint(x: s.width, y: y))
        }
        c.stroke(p, with: .color(t.read.opacity(0.10)), lineWidth: fine)
    }

    static func swiss(_ c: inout GraphicsContext, _ s: CGSize, _ t: Theme) {
        // Composition suisse asymétrique : bande rouge, colonne, grand cercle recadré.
        c.fill(Path(CGRect(x: 0, y: 0, width: max(5, s.width * 0.018), height: s.height)),
               with: .color(t.read.opacity(0.7)))
        var p = Path()
        p.move(to: CGPoint(x: s.width * 0.68, y: 0)); p.addLine(to: CGPoint(x: s.width * 0.68, y: s.height))
        p.move(to: CGPoint(x: 0, y: s.height * 0.68)); p.addLine(to: CGPoint(x: s.width, y: s.height * 0.68))
        c.stroke(p, with: .color(t.ink.opacity(0.13)), lineWidth: fine)
        let d = min(s.width, s.height) * 0.65
        c.stroke(Path(ellipseIn: CGRect(x: s.width - d * 0.65, y: -d * 0.4, width: d, height: d)),
                 with: .color(t.read.opacity(0.17)), lineWidth: fine * 6)
    }

    static func forest(_ c: inout GraphicsContext, _ s: CGSize, _ t: Theme) {
        // Frondes diagonales : feuilles au bord, centre de lecture dégagé.
        var stems = Path(), leaves = Path()
        for side in 0..<2 {
            let origin = CGPoint(x: side == 0 ? -12 : s.width + 12, y: side == 0 ? s.height * 0.8 : 0)
            let sign: CGFloat = side == 0 ? 1 : -1
            for k in 0..<9 {
                let y = origin.y + CGFloat(k) * (side == 0 ? -22 : 22)
                let point = CGPoint(x: origin.x + sign * CGFloat(k * 9), y: y)
                stems.move(to: CGPoint(x: origin.x, y: origin.y)); stems.addLine(to: point)
                leaves.move(to: point)
                leaves.addQuadCurve(to: CGPoint(x: point.x + sign * 48, y: y - 16),
                                    control: CGPoint(x: point.x + sign * 18, y: y - 34))
                leaves.addQuadCurve(to: point, control: CGPoint(x: point.x + sign * 30, y: y + 12))
            }
        }
        c.stroke(stems, with: .color(t.read.opacity(0.15)), lineWidth: fine)
        c.fill(leaves, with: .color(t.read.opacity(0.10)))
    }

    static func embers(_ c: inout GraphicsContext, _ s: CGSize, _ t: Theme) {
        let origin = CGPoint(x: s.width * 0.84, y: s.height)
        c.fill(Path(CGRect(origin: .zero, size: s)), with: .radialGradient(
            Gradient(colors: [t.japanese.opacity(0.24), .clear]), center: origin,
            startRadius: 0, endRadius: max(s.width, s.height) * 0.7))
        var rng = Seeded(43)
        var sparks = Path()
        for _ in 0..<32 {
            let x = s.width * CGFloat(rng.next(0.25, 1)), y = s.height * CGFloat(rng.next(0.2, 1))
            let length = CGFloat(rng.next(2, 8))
            sparks.move(to: CGPoint(x: x, y: y)); sparks.addLine(to: CGPoint(x: x + 2, y: y - length))
        }
        c.stroke(sparks, with: .color(t.annotate.opacity(0.28)), style: StrokeStyle(lineWidth: fine, lineCap: .round))
    }

}
