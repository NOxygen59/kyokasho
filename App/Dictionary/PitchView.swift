// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import SwiftUI

extension DictionaryModel {
    /// Accents rangés dans le paquet ; `nil` dans une compilation qui ne les a pas.
    nonisolated static let accents: PitchAccents? = {
        guard let url = Bundle.main.url(forResource: "accents", withExtension: "tsv") else { return nil }
        do { return PitchAccents(try Data(contentsOf: url, options: .mappedIfSafe)) } catch {
            Diagnostics.failure("accents_lecture", zone: .dictionnaire, error: error, documentId: nil, once: true)
            return nil
        }
    }()

    /// Vide : accent inconnu, ou courbes coupées dans les réglages. Rien ne se montre.
    func downsteps(_ expression: String, _ reading: String) -> [Int] {
        profile.display.showPitch ? Self.accents?.downsteps(expression, reading: reading) ?? [] : []
    }

    /// Champs du dos d'une carte à l'affichage : la courbe remplace les numéros d'accent (« [2] ») de la carte, ou un champ vide. Un texte écrit
    /// à la main reste ; la carte enregistrée ne change pas.
    func withPitch(_ fields: [String: String]) -> [String: String] {
        let word = fields["Mot"] ?? "", reading = fields["Lecture"] ?? ""
        let own = (fields["Accent"] ?? "").split(separator: " ").map { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) }
        guard profile.display.showPitch, !own.contains(nil) else { return fields }
        let accents = own.isEmpty ? downsteps(word, reading) : own.compactMap { $0 }
        let curves = accents.compactMap { PitchCurve(reading: reading.isEmpty ? word : reading, downstep: $0)?.svg }
        return curves.isEmpty ? fields : fields.merging(["Accent": curves.joined(separator: " ")]) { $1 }
    }
}

/// Un mot dans une liste, suivi de ses petites courbes. Le mot passe avant : sans la place pour toutes, la plus courante ; sinon aucune.
struct PitchedWord<Word: View>: View {
    let reading: String, downsteps: [Int]
    @ViewBuilder let word: Word

    var body: some View {
        if downsteps.isEmpty { word } else {
            ViewThatFits(in: .horizontal) {
                row(downsteps)
                row(Array(downsteps.prefix(1)))
                word
            }
        }
    }

    private func row(_ downsteps: [Int]) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            word
            HStack(spacing: 13) { ForEach(downsteps, id: \.self) { PitchView(reading: reading, downsteps: [$0], step: 13, showsKana: false) } }
        }
    }
}

/// Courbes d'intonation d'un mot, la plus courante d'abord ; côte à côte, ou l'une sous l'autre s'il manque de la place.
struct PitchView: View {
    let reading: String, downsteps: [Int]
    /// Largeur d'une more.
    var step: CGFloat = 22
    var showsKana = true

    var body: some View {
        let curves = downsteps.compactMap { PitchCurve(reading: reading, downstep: $0) }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: step) { drawings(curves) }
            VStack(alignment: .leading, spacing: 4) { drawings(curves) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: reading)).accessibilityHidden(!showsKana)
    }

    private func drawings(_ curves: [PitchCurve]) -> some View { ForEach(Array(curves.enumerated()), id: \.offset) { drawing($0.element) } }

    private func drawing(_ curve: PitchCurve) -> some View {
        Canvas { context, _ in
            let radius = step * 0.15, ink = GraphicsContext.Shading.color(Atelier.textPrimary)
            let points = curve.highs.enumerated().map { CGPoint(x: step * (CGFloat($0.offset) + 0.5), y: $0.element ? step * 0.3 : step * 0.95) }
            var dots = Path(), hole = Path()
            for (index, point) in points.enumerated() {
                let dot = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                if index == curve.morae.count { hole = dot } else { dots.addPath(dot) }
            }
            // Le trait ne traverse pas le point creux.
            context.drawLayer { layer in
                layer.clip(to: hole, options: .inverse)
                layer.stroke(Path { $0.addLines(points) }, with: ink, lineWidth: 1.5)
            }
            context.fill(dots, with: ink)
            context.stroke(hole, with: ink, lineWidth: 1.5)
            guard showsKana else { return }
            for (kana, point) in zip(curve.morae, points) {
                context.draw(Text(verbatim: kana).font(.custom("HiraginoSans-W3", fixedSize: step * 0.62)).foregroundColor(Atelier.textPrimary), at: CGPoint(x: point.x, y: step * 1.75))
            }
        }
        .frame(width: step * CGFloat(curve.highs.count), height: step * (showsKana ? 2.2 : 1.25))
    }

    /// La première courbe en mots, puis comment la lire.
    static func explanation(_ reading: String, _ downsteps: [Int]) -> String {
        guard let first = downsteps.first, let curve = PitchCurve(reading: reading, downstep: first) else { return "" }
        let start = curve.morae[0], shape: String
        switch first {
        case 0: shape = String(localized: "Commence bas, monte et reste haut, même sur la particule.")
        case 1: shape = String(localized: "« \(start) » haut, puis ça descend.")
        case curve.morae.count: shape = String(localized: "Monte après « \(start) », puis redescend sur la particule.")
        default: shape = String(localized: "Monte après « \(start) », puis redescend après « \(curve.morae[first - 1]) ».")
        }
        return [shape, downsteps.count > 1 ? String(localized: "Plusieurs accents possibles : le plus courant d'abord.") : "",
                String(localized: "Accent de Tokyo. Le point creux est la particule qui suit (が, は…).")].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
