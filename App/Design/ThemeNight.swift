// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI
import UIKit

/// Choix « Clair / Sombre / Comme l'iPad » (maquette acceptée par NOxygen59 le 27/12/2026). Il ne concerne que les thèmes clairs : un
/// thème déjà sombre reste tel quel.
enum ThemeAppearance: String, CaseIterable, Identifiable {
    case day, night, system

    static let key = "theme.appearance"
    var id: Self { self }

    @MainActor static var stored: ThemeAppearance {
        UserDefaults.standard.string(forKey: key).flatMap(ThemeAppearance.init) ?? .day
    }

    var title: String {
        switch self {
        case .day: return String(localized: "Clair")
        case .night: return String(localized: "Sombre")
        case .system: return String(localized: "Comme l'iPad")
        }
    }

    var symbol: String {
        switch self {
        case .day: return "sun.max"
        case .night: return "moon"
        case .system: return "ipad"
        }
    }

    /// Réglage d'iOS lu sur l'écran : les fenêtres de l'app portent l'apparence du thème, pas celle d'iOS.
    @MainActor var isNight: Bool { self == .night || self == .system && UIScreen.main.traitCollection.userInterfaceStyle == .dark }
}

/// Palettes de nuit des thèmes clairs : mêmes images, mêmes formes, mêmes titres. Contrastes tenus par `ThemeContrastTests`.
extension Theme {
    private struct Night {
        let canvas, surface, surfaceHigh, ink, read, annotate, japanese, ai, cloud: UInt32
    }

    private static let nights: [String: Night] = [
        "koi": Night(canvas: 0x0B1622, surface: 0x12202F, surfaceHigh: 0x1C2E40, ink: 0xE6EFF6, read: 0x7DB9EE, annotate: 0xE3B65C, japanese: 0xF2958A, ai: 0xB8A9F0, cloud: 0x6FCBC4),
        "estampe": Night(canvas: 0x171C1E, surface: 0x20272A, surfaceHigh: 0x2D3639, ink: 0xEFE6CF, read: 0x8DBBE0, annotate: 0xDDB56A, japanese: 0xEE9A7C, ai: 0xBFB0E2, cloud: 0xA3C58C),
        "corbeau": Night(canvas: 0x141210, surface: 0x1D1A18, surfaceHigh: 0x2B2623, ink: 0xF1ECE6, read: 0xFF7C78, annotate: 0xE2B25A, japanese: 0xF48BB0, ai: 0xB3A8F5, cloud: 0x72C4CF),
        "aquarelle": Night(canvas: 0x141A14, surface: 0x1D251D, surfaceHigh: 0x2A342A, ink: 0xE6EAE0, read: 0xA9CB96, annotate: 0xDDBB78, japanese: 0xEB9C8B, ai: 0xBDB2DB, cloud: 0x8FC4CE),
        "herbier": Night(canvas: 0x101626, surface: 0x182036, surfaceHigh: 0x243050, ink: 0xF0EFE6, read: 0x8CB4F8, annotate: 0xE0B662, japanese: 0xF59B92, ai: 0xBBAEF2, cloud: 0x8CCB80),
        "vermillon": Night(canvas: 0x2A0A06, surface: 0x3A120C, surfaceHigh: 0x4E1C14, ink: 0xFFE8DE, read: 0xFFA08E, annotate: 0xF2C06A, japanese: 0xFFB3A6, ai: 0xD2B8FA, cloud: 0x8AD3DC),
        "clair": Night(canvas: 0x14181A, surface: 0x1C2124, surfaceHigh: 0x292F33, ink: 0xE9EDEE, read: 0x6CCBBB, annotate: 0xDDB464, japanese: 0xF0988A, ai: 0xB7AEEE, cloud: 0x7DBCE6),
        "swiss": Night(canvas: 0x111111, surface: 0x1B1B1B, surfaceHigh: 0x292929, ink: 0xF5F5F5, read: 0xFF857A, annotate: 0xE2B35E, japanese: 0xF48FA2, ai: 0xABABF5, cloud: 0x82BCEC),
        "riso": Night(canvas: 0x14132A, surface: 0x1D1B3A, surfaceHigh: 0x2A2850, ink: 0xF2EEE6, read: 0xA3ABFF, annotate: 0xF0A56E, japanese: 0xFF8CC4, ai: 0xCFA6F7, cloud: 0x63CBC6),
        "genko": Night(canvas: 0x171A15, surface: 0x20241D, surfaceHigh: 0x2D332A, ink: 0xF0EBDC, read: 0x88CBA4, annotate: 0xDDB966, japanese: 0xF0957F, ai: 0xB3AFF2, cloud: 0x88BEE2),
    ]

    /// Le même thème, fonds sombres. Texte sur une couleur pleine : la teinte du fond.
    var atNight: Theme {
        guard let night = Self.nights[id] else { return self }
        return Theme(id: id, name: name, canvas: Color(hex: night.canvas), surface: Color(hex: night.surface), surfaceHigh: Color(hex: night.surfaceHigh),
                     ink: Color(hex: night.ink), read: Color(hex: night.read), annotate: Color(hex: night.annotate), japanese: Color(hex: night.japanese),
                     ai: Color(hex: night.ai), cloud: Color(hex: night.cloud), backdrop: backdrop, onAccent: Color(hex: night.canvas),
                     secondaryLevel: 0.86, tertiaryLevel: 0.78, style: style)
    }
}

extension Color {
    /// Couleur propre à un accueil dessiné : sa version claire, ou celle de nuit. Relue à chaque affichage, comme `Theme.current`.
    static func day(_ day: UInt32, night: UInt32) -> Color { Color(hex: Theme.current.isLight ? day : night) }
}

/// Interrupteur des Réglages → Thèmes.
struct ThemeAppearancePicker: View {
    // Pas par l'environnement : sur iPad (iOS 16.6.1), il manquait ici pendant un changement de thème, et l'app s'arrêtait (31/12/2026).
    @ObservedObject private var themes: ThemeManager = ThemeManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(ThemeAppearance.allCases) { choice in
                    let selected = themes.appearance == choice
                    Button { themes.select(choice) } label: {
                        Label(choice.title, systemImage: choice.symbol).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .foregroundStyle(selected ? Atelier.onAccentInk : Atelier.textPrimary)
                            .background(selected ? Atelier.Tint.read : Color.clear, in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(4).background(Atelier.surfaceHigh, in: Capsule())
            Text("Pour les thèmes clairs. Les thèmes déjà sombres ne changent pas.").font(.footnote).foregroundStyle(Atelier.textSecondary)
        }
    }
}
