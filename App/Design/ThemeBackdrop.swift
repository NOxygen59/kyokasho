// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Fond dessiné d'un thème (bibliothèque, dictionnaire, aperçu des thèmes). Tout est tracé ici, en traits fins et
/// très peu opaques, sans image ni animation (batterie) ; le hasard est fixé (même dessin à chaque affichage).
struct ThemeBackdrop: View {
    let theme: Theme
    @AppStorage("appearance.themePatterns") private var patternsEnabled = true

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.canvas))
            guard patternsEnabled else { return }
            // Lueur périphérique légère : le centre reste calme sous les documents.
            let rect = Path(CGRect(origin: .zero, size: size))
            let light = CGPoint(x: size.width * 0.95, y: 0)
            context.fill(rect, with: .radialGradient(Gradient(colors: [theme.read.opacity(0.065), .clear]),
                         center: light, startRadius: 0, endRadius: max(size.width, size.height) * 0.9))
            switch theme.backdrop {
            case .plain: break
            case .seigaiha: Self.seigaiha(&context, size, theme)
            case .paper: Self.paper(&context, size, theme)
            case .swiss: Self.swiss(&context, size, theme)
            case .forest: Self.forest(&context, size, theme)
            case .embers: Self.embers(&context, size, theme)
            case .floorplan: Self.floorplan(&context, size, theme)
            case .dusk: Self.dusk(&context, size, theme)
            case .genko: Self.genko(&context, size, theme)
            case .riso: Self.riso(&context, size, theme)
            case .contour: Self.contour(&context, size, theme)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Motifs

    /// Vagues seigaiha au bas de l'écran (Koï) : chaque écaille recouvre celles du rang précédent.
    static func seigaiha(_ c: inout GraphicsContext, _ size: CGSize, _ t: Theme) {
        let rows = 5, pitch: CGFloat = 48
        for row in 0..<rows {
            let y = size.height - CGFloat(rows - 1 - row) * 20
            var x = row.isMultiple(of: 2) ? 0 : pitch / 2
            while x <= size.width + pitch / 2 {
                var scale = Path()
                for radius in [24.0, 16, 8] {
                    scale.move(to: CGPoint(x: x - radius, y: y))
                    scale.addArc(center: CGPoint(x: x, y: y), radius: radius, startAngle: .degrees(180), endAngle: .zero, clockwise: false)
                }
                var disc = Path()
                disc.addArc(center: CGPoint(x: x, y: y), radius: 24, startAngle: .degrees(180), endAngle: .zero, clockwise: false)
                c.fill(disc, with: .color(t.canvas))
                c.stroke(scale, with: .color(t.read.opacity(0.55)), lineWidth: 1.6)
                x += pitch
            }
        }
    }

    /// Papier millimétré, sous le plan d'intérieur.
    static func grid(_ c: inout GraphicsContext, _ size: CGSize, color: Color, minor: Double, major: Double,
                     spacing: CGFloat = 28) {
        func lines(every step: CGFloat) -> Path {
            var p = Path()
            var x: CGFloat = 0
            while x <= size.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y: CGFloat = 0
            while y <= size.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            return p
        }
        c.stroke(lines(every: spacing), with: .color(color.opacity(minor)), lineWidth: 0.5)
        c.stroke(lines(every: spacing * 5), with: .color(color.opacity(major)), lineWidth: 0.6)
    }

    /// Plan d'intérieur discret : murs, cloisons, portes (arc d'ouverture), fenêtres, en bas à droite.
    static func floorplan(_ c: inout GraphicsContext, _ size: CGSize, _ t: Theme) {
        grid(&c, size, color: t.read, minor: 0.018, major: 0.04, spacing: 32)
        let w = min(size.width * 0.62, 900), h = w * 0.62
        let o = CGPoint(x: size.width - w - size.width * 0.04, y: size.height - h - size.height * 0.05)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * w, y: o.y + y * h) }
        // Matières vues en plan : aplat de chêne, lames espacées, pièces ouvertes.
        c.fill(Path(CGRect(origin: pt(0, 0), size: CGSize(width: w * 0.42, height: h * 0.55))),
               with: .color(t.read.opacity(0.045)))
        var boards = Path()
        for i in 1..<10 {
            let x = CGFloat(i) * 0.042
            boards.move(to: pt(x, 0)); boards.addLine(to: pt(x, 0.55))
        }
        c.stroke(boards, with: .color(t.read.opacity(0.07)), lineWidth: 0.5)
        let wall = t.ink.opacity(0.11), detail = t.read.opacity(0.20)
        var walls = Path()
        walls.addRect(CGRect(origin: o, size: CGSize(width: w, height: h)))
        // Cloisons (avec les vides des portes).
        walls.move(to: pt(0.42, 0)); walls.addLine(to: pt(0.42, 0.38))
        walls.move(to: pt(0.42, 0.52)); walls.addLine(to: pt(0.42, 1))
        walls.move(to: pt(0.42, 0.6)); walls.addLine(to: pt(0.7, 0.6))
        walls.move(to: pt(0.82, 0.6)); walls.addLine(to: pt(1, 0.6))
        walls.move(to: pt(0, 0.55)); walls.addLine(to: pt(0.24, 0.55))
        walls.move(to: pt(0.34, 0.55)); walls.addLine(to: pt(0.42, 0.55))
        c.stroke(walls, with: .color(wall), lineWidth: 3)
        var doors = Path()
        for (hinge, leaf, start) in [(pt(0.42, 0.38), 0.14 * h, 90.0), (pt(0.7, 0.6), 0.12 * w, 0.0),
                                     (pt(0.24, 0.55), 0.1 * w, 0.0)] {
            doors.move(to: hinge)
            doors.addLine(to: CGPoint(x: hinge.x + leaf * cos(start * .pi / 180), y: hinge.y - leaf * sin(start * .pi / 180)))
            doors.addArc(center: hinge, radius: leaf, startAngle: .degrees(-start), endAngle: .degrees(-start + 90),
                         clockwise: false)
        }
        // Fenêtres : double trait dans le mur du haut.
        for (a, b) in [(0.1, 0.3), (0.55, 0.85)] {
            for dy in [-3.0, 3.0] {
                doors.move(to: CGPoint(x: pt(a, 0).x, y: o.y + dy)); doors.addLine(to: CGPoint(x: pt(b, 0).x, y: o.y + dy))
            }
        }
        // Mobilier : table ronde et canapé.
        doors.addEllipse(in: CGRect(x: pt(0.68, 0.2).x, y: pt(0.68, 0.2).y, width: 0.12 * w, height: 0.12 * w))
        doors.addRoundedRect(in: CGRect(x: pt(0.06, 0.7).x, y: pt(0.06, 0.7).y, width: 0.26 * w, height: 0.12 * h),
                             cornerSize: CGSize(width: 6, height: 6))
        c.stroke(doors, with: .color(detail), lineWidth: 0.9)
    }

    /// Lumière du soir : dégradé du fond vers une lueur chaude en bas, soleil voilé.
    static func dusk(_ c: inout GraphicsContext, _ size: CGSize, _ t: Theme) {
        let rect = CGRect(origin: .zero, size: size)
        c.fill(Path(rect), with: .linearGradient(
            Gradient(stops: [.init(color: .clear, location: 0), .init(color: t.ai.opacity(0.05), location: 0.55),
                             .init(color: t.read.opacity(0.12), location: 1)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        let sun = CGPoint(x: size.width * 0.72, y: size.height * 0.92)
        c.fill(Path(rect), with: .radialGradient(Gradient(colors: [t.annotate.opacity(0.12), .clear]), center: sun,
                                                 startRadius: 0, endRadius: max(size.width, size.height) * 0.45))
        // Horizon lointain : deux lignes de collines très douces.
        for (k, alpha) in [(0.8, 0.05), (0.88, 0.07)] {
            var hill = Path()
            hill.move(to: CGPoint(x: 0, y: size.height))
            hill.addLine(to: CGPoint(x: 0, y: size.height * k))
            hill.addCurve(to: CGPoint(x: size.width, y: size.height * (k - 0.03)),
                          control1: CGPoint(x: size.width * 0.3, y: size.height * (k - 0.08)),
                          control2: CGPoint(x: size.width * 0.6, y: size.height * (k + 0.05)))
            hill.addLine(to: CGPoint(x: size.width, y: size.height))
            c.fill(hill, with: .color(Color.black.opacity(alpha * 3)))
        }
    }

}

/// Hasard reproductible (même dessin à chaque affichage).
struct Seeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }

    mutating func next(_ low: Double, _ high: Double) -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return low + Double(state % 1_000_000) / 1_000_000 * (high - low)
    }
}
