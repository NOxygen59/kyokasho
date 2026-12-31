// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI
import UIKit

/// Préférences de l'accueil personnel, invisibles sur Mac et iPhone.
enum PersonalPadLibrary {
    static var isAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return UIDevice.current.userInterfaceIdiom == .pad && !ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }
}

/// Un thème complet : fonds, une couleur par fonction, un fond dessiné (`ThemeBackdrop`), une forme (`AppStyle`), et sa
/// variante **nuit** (fonds sombres) ou **claire** (interface iOS en mode clair, encres foncées).
struct Theme: Identifiable, Equatable {
    let id: String
    let name: String
    let canvas: Color
    let surface: Color
    let surfaceHigh: Color
    /// Couleur de base du texte (dégradée en primaire / secondaire / tertiaire).
    let ink: Color
    let read: Color
    let annotate: Color
    let japanese: Color
    let ai: Color
    let cloud: Color
    /// Fond de la bibliothèque et du dictionnaire, dessiné ici (aucune image tierce).
    var backdrop: Backdrop = .plain
    /// Variante claire (clair, sépia) : mode clair d'iOS et encres ci-dessous inversées.
    var isLight = false
    /// Texte ou icône posé sur une couleur de fonction pleine (noir sur les teintes claires des thèmes nuit).
    var onAccent: Color = .black
    /// Contraste maximal sur le fond de l'interface.
    var contrast: Color = .white
    /// Teinte des ombres portées.
    var shadowTint: Color = .black
    /// Opacités de l'encre pour la légende et l'indication : relevées en clair pour garder 4,5:1 sur les panneaux.
    var secondaryLevel: Double = 0.74
    var tertiaryLevel: Double = 0.60
    /// Formes, titres et relief : un thème est complet, rien ne se règle à part.
    var style = AppStyle()

    /// Niveaux communs : une légende reste lisible sur le panneau le plus clair.
    var secondaryInk: Color { ink.opacity(secondaryLevel) }
    var tertiaryInk: Color { ink.opacity(tertiaryLevel) }
    var colorScheme: ColorScheme { isLight ? .light : .dark }
    var separator: Color { ink.opacity(0.13) }

    var atmosphere: String {
        switch id {
        case "chrome": return String(localized: "Métal liquide · bleu et rose")
        case "koi": return String(localized: "Timbres et vagues · bleu et rouge")
        case "estampe": return String(localized: "Papier d'estampe · indigo et brique")
        case "corbeau": return String(localized: "Noir d'encre · rouge profond")
        case "overdrive": return String(localized: "Nuit néon · rose et cyan")
        case "aquarelle": return String(localized: "Brume verte · feuilles et papier")
        case "herbier": return String(localized: "Planches botaniques · bleu franc")
        case "tokyo": return String(localized: "Bleu de gare · lignes blanches")
        case "blason": return String(localized: "Nuit royale · or et bleu")
        case "rose": return String(localized: "Magenta et violet · affiche tramée")
        case "vermillon": return String(localized: "Rouge vif · noir d'imprimerie")
        case "azur": return String(localized: "Plein ciel · nuages et cyan")
        case "sceau": return String(localized: "Encre noire · rouge et vert acide")
        case "clair": return String(localized: "Papier blanc · encre graphite")
        case "swiss": return String(localized: "Blanc, noir · rouge suisse")
        case "foret": return String(localized: "Sous-bois · sauge et rouge argile")
        case "braise": return String(localized: "Prune veloutée · cuivre doux")
        case "interieur": return String(localized: "Chêne fumé · lignes d'intérieur")
        case "soir": return String(localized: "Prune nocturne · lumière ambrée")
        case "genko": return String(localized: "Feuille d'exercice · cases vertes")
        case "riso": return String(localized: "Trame rose et bleue · impression décalée")
        case "contour": return String(localized: "Bleu nuit · kanji en courbes de niveau")
        default: return ""
        }
    }

    enum Backdrop: Equatable {
        case plain, seigaiha, paper, swiss, forest, embers, floorplan, dusk
        /// Lot du 24/11/2026 (maquette v3 choisie par NOxygen59) : fonds tirés de l'écriture et de l'école japonaises.
        case genko, riso, contour
    }

    /// Repère visuel du thème, utilisé dans les aperçus sans texte supplémentaire à traduire.
    var symbol: String {
        switch id {
        case "chrome": return "circle.hexagongrid"
        case "koi": return "water.waves"
        case "estampe": return "scroll"
        case "corbeau": return "bird"
        case "overdrive": return "bolt.fill"
        case "aquarelle": return "drop"
        case "herbier": return "leaf.fill"
        case "tokyo": return "tram"
        case "blason": return "shield"
        case "rose": return "photo.artframe"
        case "vermillon": return "circle.circle"
        case "azur": return "cloud"
        case "sceau": return "seal"
        case "clair": return "sun.max"
        case "swiss": return "square.grid.3x3"
        case "foret": return "leaf"
        case "braise": return "flame"
        case "interieur": return "chair.lounge"
        case "soir": return "moon.haze"
        case "genko": return "pencil.line"
        case "riso": return "circle.grid.3x3.fill"
        case "contour": return "scribble.variable"
        default: return "circle"
        }
    }

    // Planche de Claude Design choisie par NOxygen59 (14/12/2026) : 13 thèmes. Chaque couleur de fonction tient 4,5:1 sur les
    // trois fonds et sous le texte posé dessus (`ThemeContrastTests`).
    static let chrome = Theme(
        id: "chrome", name: String(localized: "Chrome liquide"),
        canvas: Color(hex: 0x080A18), surface: Color(hex: 0x141835), surfaceHigh: Color(hex: 0x222858),
        ink: Color(hex: 0xF0F1FF),
        read: Color(hex: 0x9DB0FF), annotate: Color(hex: 0xFFD98A), japanese: Color(hex: 0xFF9BE2),
        ai: Color(hex: 0xC9ABFF), cloud: Color(hex: 0x80E6F5), backdrop: .plain,
        onAccent: Color(hex: 0x0A0C1E), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 1.2, titleFace: .expanded, panelFill: .glass))

    static let koi = Theme(
        id: "koi", name: String(localized: "Koï"),
        canvas: Color(hex: 0xEDF3F7), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xDCE9F2),
        ink: Color(hex: 0x0E2540),
        read: Color(hex: 0x14609A), annotate: Color(hex: 0x805500), japanese: Color(hex: 0xB12A1E),
        ai: Color(hex: 0x55429E), cloud: Color(hex: 0x0B6A68), backdrop: .seigaiha,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x0E2540), shadowTint: Color(hex: 0x0E2540),
        secondaryLevel: 0.82, tertiaryLevel: 0.72,
        style: AppStyle(cornerScale: 0.15, titleFace: .named("HoeflerText-Black"), usesMaterials: false, panelEdge: .doubleLine))

    static let estampe = Theme(
        id: "estampe", name: String(localized: "Estampe"),
        canvas: Color(hex: 0xEFE6CF), surface: Color(hex: 0xFAF5E6), surfaceHigh: Color(hex: 0xE5DABC),
        ink: Color(hex: 0x1F2A2B),
        read: Color(hex: 0x1F4E79), annotate: Color(hex: 0x76520A), japanese: Color(hex: 0x9E3418),
        ai: Color(hex: 0x57457F), cloud: Color(hex: 0x3D5C2A), backdrop: .plain,
        isLight: true, onAccent: Color(hex: 0xFAF4E3), contrast: Color(hex: 0x1F2A2B), shadowTint: Color(hex: 0x1F2A2B),
        secondaryLevel: 0.82, tertiaryLevel: 0.72,
        style: AppStyle(cornerScale: 0.15, titleFace: .named("Cochin-Bold"), usesMaterials: false, panelEdge: .doubleLine))

    static let corbeau = Theme(
        id: "corbeau", name: String(localized: "Corbeau"),
        canvas: Color(hex: 0xE9E3DD), surface: Color(hex: 0xF8F5F1), surfaceHigh: Color(hex: 0xDDD5CD),
        ink: Color(hex: 0x0E0E0E),
        read: Color(hex: 0xB3141B), annotate: Color(hex: 0x6E4B00), japanese: Color(hex: 0x8F0F45),
        ai: Color(hex: 0x3E2E99), cloud: Color(hex: 0x0D5560), backdrop: .plain,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x0E0E0E), shadowTint: Color(hex: 0x0E0E0E),
        secondaryLevel: 0.82, tertiaryLevel: 0.72,
        style: AppStyle(cornerScale: 0, titleFace: .expanded, shadowKind: .hard(offset: 5), borderScale: 2, usesMaterials: false, panelEdge: .ink))

    static let overdrive = Theme(
        id: "overdrive", name: String(localized: "Overdrive"),
        canvas: Color(hex: 0x06030A), surface: Color(hex: 0x170A22), surfaceHigh: Color(hex: 0x2A1140),
        ink: Color(hex: 0xFFF0FA),
        read: Color(hex: 0xFF5FB4), annotate: Color(hex: 0xFFD45C), japanese: Color(hex: 0xFF9D8A),
        ai: Color(hex: 0xC39BFF), cloud: Color(hex: 0x62C8FF), backdrop: .plain,
        onAccent: Color(hex: 0x14041A), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 0.2, titleFace: .named("Futura-Bold"), borderScale: 1.5, usesMaterials: false, panelEdge: .glow, panelShape: .chamfered))

    static let aquarelle = Theme(
        id: "aquarelle", name: String(localized: "Aquarelle"),
        canvas: Color(hex: 0xE3E4E0), surface: Color(hex: 0xF5F5F2), surfaceHigh: Color(hex: 0xD6D9D0),
        ink: Color(hex: 0x20261F),
        read: Color(hex: 0x3F5E30), annotate: Color(hex: 0x6E4C0E), japanese: Color(hex: 0x8E3A2B),
        ai: Color(hex: 0x524872), cloud: Color(hex: 0x2C5862), backdrop: .plain,
        isLight: true, onAccent: Color(hex: 0xF8F8F4), contrast: Color(hex: 0x20261F), shadowTint: Color(hex: 0x20261F),
        secondaryLevel: 0.82, tertiaryLevel: 0.72,
        style: AppStyle(cornerScale: 1.2, titleFace: .named("Baskerville"), shadowKind: .none, usesMaterials: false))

    static let herbier = Theme(
        id: "herbier", name: String(localized: "Herbier"),
        canvas: Color(hex: 0xF2F1EA), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xE4E6DA),
        ink: Color(hex: 0x13203A),
        read: Color(hex: 0x1450B0), annotate: Color(hex: 0x855000), japanese: Color(hex: 0xB4231B),
        ai: Color(hex: 0x6B3A8E), cloud: Color(hex: 0x2B6A24), backdrop: .plain,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x13203A), shadowTint: Color(hex: 0x13203A),
        secondaryLevel: 0.82, tertiaryLevel: 0.72,
        style: AppStyle(cornerScale: 0, titleFace: .named("Rockwell-Bold"), shadowKind: .hard(offset: 5), usesMaterials: false))

    static let tokyo = Theme(
        id: "tokyo", name: String(localized: "Tokyo 1992"),
        canvas: Color(hex: 0x34609F), surface: Color(hex: 0x234A8A), surfaceHigh: Color(hex: 0x2F5A9E),
        ink: Color(hex: 0xFFFFFF),
        read: Color(hex: 0xD2F4FF), annotate: Color(hex: 0xFFE9AE), japanese: Color(hex: 0xFFDCD4),
        ai: Color(hex: 0xEADFFF), cloud: Color(hex: 0xD2F9DE), backdrop: .plain,
        onAccent: Color(hex: 0x10264D), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 0.1, titleFace: .named("Futura-Bold"), shadowKind: .none, usesMaterials: false, panelEdge: .doubleLine))

    static let blason = Theme(
        id: "blason", name: String(localized: "Blason"),
        canvas: Color(hex: 0x08080A), surface: Color(hex: 0x121328), surfaceHigh: Color(hex: 0x1D1F42),
        ink: Color(hex: 0xF7F1DC),
        read: Color(hex: 0xF5D45E), annotate: Color(hex: 0xFFB067), japanese: Color(hex: 0xFF9C92),
        ai: Color(hex: 0xBCADFF), cloud: Color(hex: 0x85B5FF), backdrop: .plain,
        onAccent: Color(hex: 0x0B0A06), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 0.2, titleFace: .named("Copperplate-Bold"), usesMaterials: false, panelEdge: .doubleLine))

    static let rose = Theme(
        id: "rose", name: String(localized: "Affiche rose"),
        canvas: Color(hex: 0x9C1562), surface: Color(hex: 0x2A1670), surfaceHigh: Color(hex: 0x3A2486),
        ink: Color(hex: 0xFFF4FA),
        read: Color(hex: 0xFFB7DC), annotate: Color(hex: 0xFFE59A), japanese: Color(hex: 0xFFD0C2),
        ai: Color(hex: 0xD9CCFF), cloud: Color(hex: 0xB5F0F0), backdrop: .plain,
        onAccent: Color(hex: 0x1E0E52), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 1.2, titleFace: .named("AmericanTypewriter-Bold"), usesMaterials: false))

    static let vermillon = Theme(
        id: "vermillon", name: String(localized: "Vermillon"),
        canvas: Color(hex: 0xFB3F2C), surface: Color(hex: 0xFFF1E8), surfaceHigh: Color(hex: 0xFFD8CB),
        ink: Color(hex: 0x120201),
        read: Color(hex: 0x1C0503), annotate: Color(hex: 0x2E1C00), japanese: Color(hex: 0x3A0016),
        ai: Color(hex: 0x1E0A45), cloud: Color(hex: 0x00252A), backdrop: .plain,
        isLight: true, onAccent: Color(hex: 0xFFF1E8), contrast: Color(hex: 0x120201), shadowTint: Color(hex: 0x120201),
        secondaryLevel: 0.92, tertiaryLevel: 0.85,
        style: AppStyle(cornerScale: 0.1, titleFace: .named("BodoniSvtyTwoITCTT-Bold"), shadowKind: .none, usesMaterials: false))

    static let azur = Theme(
        id: "azur", name: String(localized: "Azur"),
        canvas: Color(hex: 0x1233B4), surface: Color(hex: 0x0D2178), surfaceHigh: Color(hex: 0x19309A),
        ink: Color(hex: 0xFFFFFF),
        read: Color(hex: 0xA8F1FF), annotate: Color(hex: 0xFFE59C), japanese: Color(hex: 0xFFD0DF),
        ai: Color(hex: 0xE2D6FF), cloud: Color(hex: 0xC4F7D8), backdrop: .plain,
        onAccent: Color(hex: 0x0A1550), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 1.3, titleFace: .named("HoeflerText-BlackItalic"), panelFill: .glass))

    static let sceau = Theme(
        id: "sceau", name: String(localized: "Sceau"),
        canvas: Color(hex: 0x0A0506), surface: Color(hex: 0x180B0D), surfaceHigh: Color(hex: 0x2B1417),
        ink: Color(hex: 0xF5E9E6),
        read: Color(hex: 0xC9F26B), annotate: Color(hex: 0xFFBE6E), japanese: Color(hex: 0xFF8A80),
        ai: Color(hex: 0xD7A8FF), cloud: Color(hex: 0x83DCD0), backdrop: .plain,
        onAccent: Color(hex: 0x0E0708), secondaryLevel: 0.86, tertiaryLevel: 0.78,
        style: AppStyle(cornerScale: 0.15, titleFace: .named("Didot-Italic"), usesMaterials: false))

    static let foret = Theme(
        id: "foret", name: String(localized: "Forêt (rouge et vert)"),
        canvas: Color(hex: 0x101B17), surface: Color(hex: 0x1B2B24), surfaceHigh: Color(hex: 0x2A3B32),
        ink: Color(hex: 0xEFF4E9),
        read: Color(hex: 0x97CCA3), annotate: Color(hex: 0xE6C883), japanese: Color(hex: 0xF29587),
        ai: Color(hex: 0xC0BDD9), cloud: Color(hex: 0x94CBCD), backdrop: .forest)

    static let braise = Theme(
        id: "braise", name: String(localized: "Braise (prune et rouille)"),
        canvas: Color(hex: 0x1C151C), surface: Color(hex: 0x2C212B), surfaceHigh: Color(hex: 0x3D2E3B),
        ink: Color(hex: 0xF8EFEE),
        read: Color(hex: 0xF0A18C), annotate: Color(hex: 0xEEC481), japanese: Color(hex: 0xFFAAA1),
        ai: Color(hex: 0xCFADD6), cloud: Color(hex: 0xA6BCD9), backdrop: .embers)

    static let interieur = Theme(
        id: "interieur", name: String(localized: "Intérieur (plan et chêne)"),
        canvas: Color(hex: 0x1C1D1B), surface: Color(hex: 0x2B2C27), surfaceHigh: Color(hex: 0x3B3C34),
        ink: Color(hex: 0xF4F0E5),
        read: Color(hex: 0xD9BC93), annotate: Color(hex: 0xE7CF9D), japanese: Color(hex: 0xE9A58D),
        ai: Color(hex: 0xC4BDDC), cloud: Color(hex: 0xABC8CB), backdrop: .floorplan)

    static let soir = Theme(
        id: "soir", name: String(localized: "Lumière du soir"),
        canvas: Color(hex: 0x201A29), surface: Color(hex: 0x302639), surfaceHigh: Color(hex: 0x41344C),
        ink: Color(hex: 0xFCF0E7),
        read: Color(hex: 0xF2BF94), annotate: Color(hex: 0xEBD299), japanese: Color(hex: 0xF7A7A3),
        ai: Color(hex: 0xD0B9ED), cloud: Color(hex: 0xAFC9E8), backdrop: .dusk)

    // Lot du 24/11/2026 (maquette `THEMES-ORIGINAUX-v3`) : contrastes calculés, chaque couleur de fonction tient 4,5:1
    // sur les trois fonds et sous le texte posé dessus (`onAccent`).
    static let contour = Theme(
        id: "contour", name: String(localized: "Contour (kanji en relief)"),
        canvas: Color(hex: 0x10131C), surface: Color(hex: 0x1A1F2C), surfaceHigh: Color(hex: 0x252B3B),
        ink: Color(hex: 0xEEF0F6),
        read: Color(hex: 0x9DB8FF), annotate: Color(hex: 0xF0CC80), japanese: Color(hex: 0xFF9C8A),
        ai: Color(hex: 0xCDB8FF), cloud: Color(hex: 0x86D9C9), backdrop: .contour, onAccent: Color(hex: 0x10131C))

    static let genko = Theme(
        id: "genko", name: String(localized: "Genkō (cahier de kanji)"),
        canvas: Color(hex: 0xF3EEDD), surface: Color(hex: 0xFFFCF3), surfaceHigh: Color(hex: 0xE8E1CB),
        ink: Color(hex: 0x2A251E),
        read: Color(hex: 0x2D6A4C), annotate: Color(hex: 0x7A5600), japanese: Color(hex: 0xB3361F),
        ai: Color(hex: 0x4C479E), cloud: Color(hex: 0x285C85), backdrop: .genko,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x2A251E), shadowTint: Color(hex: 0x2A251E),
        secondaryLevel: 0.82, tertiaryLevel: 0.72)

    static let riso = Theme(
        id: "riso", name: String(localized: "Riso (affiche imprimée)"),
        canvas: Color(hex: 0xF5EFE4), surface: Color(hex: 0xFFFDF8), surfaceHigh: Color(hex: 0xECE3D3),
        ink: Color(hex: 0x1C1A33),
        read: Color(hex: 0x2F38B5), annotate: Color(hex: 0xA3470A), japanese: Color(hex: 0xC2106F),
        ai: Color(hex: 0x6A2BB8), cloud: Color(hex: 0x00706F), backdrop: .riso,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x1C1A33), shadowTint: Color(hex: 0x1C1A33),
        secondaryLevel: 0.82, tertiaryLevel: 0.72)

    /// Variante claire de la planche du 29/10/2026 : teintes de fonction foncées (texte blanc dessus, 4,5:1).
    static let clair = Theme(
        id: "clair", name: String(localized: "Clair (papier blanc)"),
        canvas: Color(hex: 0xF4F2EE), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xECE8E1),
        ink: Color(hex: 0x1B2226),
        read: Color(hex: 0x0F7466), annotate: Color(hex: 0x8A5A00), japanese: Color(hex: 0xB3372A),
        ai: Color(hex: 0x6347B8), cloud: Color(hex: 0x2563A8), backdrop: .paper,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x1B2226), shadowTint: Color(hex: 0x1B2226),
        secondaryLevel: 0.82, tertiaryLevel: 0.72)

    static let swiss = Theme(
        id: "swiss", name: String(localized: "Suisse (blanc et rouge)"),
        canvas: Color(hex: 0xF2F2F2), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xE6E6E6),
        ink: Color(hex: 0x111111),
        read: Color(hex: 0xC01F14), annotate: Color(hex: 0x8A5A00), japanese: Color(hex: 0x9E1B32),
        ai: Color(hex: 0x3F3FBF), cloud: Color(hex: 0x1F5FA8), backdrop: .swiss,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x111111), shadowTint: Color(hex: 0x111111),
        secondaryLevel: 0.82, tertiaryLevel: 0.72,
        style: AppStyle(cornerScale: 0, titleFace: .system(.heavy), shadowKind: .none, usesMaterials: false))

    static let all: [Theme] = [.chrome, .koi, .estampe, .corbeau, .overdrive, .aquarelle, .herbier, .tokyo, .blason, .rose, .vermillon, .azur, .sceau,
                               .clair, .swiss, .foret, .braise, .interieur, .soir, .genko, .riso, .contour]

    /// Thème en cours (lu par `Atelier`). Changé par `ThemeManager`.
    static var current: Theme = .chrome

    /// Couleurs du thème en cours pour le HTML du dictionnaire (`GlossaryRenderer.palette`).
    static var cssPalette: [String: String] {
        let t = current
        func hex(_ c: Color) -> String { UIColor(c).hexString }
        return ["fg": hex(t.ink), "bg": hex(t.surface), "bg2": hex(t.surfaceHigh), "jp": hex(t.japanese),
                "read": hex(t.read), "ann": hex(t.annotate), "ai": hex(t.ai)]
    }
}

/// Choix du thème, gardé entre deux lancements. Les valeurs publiées
/// rafraîchissent l'interface sans remplacer sa racine, afin de conserver les fenêtres et la navigation en cours.
@MainActor
final class ThemeManager: ObservableObject {
    /// Celui que `KyokashoApp` crée après la restauration, pour les vues qui ne peuvent pas compter sur l'environnement.
    private(set) static var shared: ThemeManager!

    @Published private(set) var theme: Theme
    @Published private(set) var effectiveTheme: Theme
    @Published private(set) var appearance = ThemeAppearance.stored
    /// Nuit affichée. « Comme l'iPad » la change seulement sur un écran sans livre ni feuille (`applyTextSizeIfIdle`).
    @Published private(set) var night = false
    @Published private var spacePalettes: [LibrarySpace: String] = [:]
    private var librarySpace: LibrarySpace

    private var documentSpace: LibrarySpace?
    private static let paletteIDs = Set(Theme.all.map(\.id))

    func paletteID(for space: LibrarySpace) -> String? { spacePalettes[space] }
    func theme(id: String) -> Theme { Theme.all.first { $0.id == id } ?? theme }

    /// Un thème tel qu'il est montré : clair, ou dans sa version de nuit.
    func shown(_ theme: Theme) -> Theme { night ? theme.atNight : theme }

    func select(_ appearance: ThemeAppearance) {
        UserDefaults.standard.set(appearance.rawValue, forKey: ThemeAppearance.key)
        self.appearance = appearance
        night = appearance.isNight
        refreshEffectiveTheme()
    }

    func selectPalette(_ id: String?, for space: LibrarySpace) {
        guard PersonalPadLibrary.isAvailable else { return }
        let valid = LibrarySpace.paletteID(id, available: Self.paletteIDs)
        guard id == nil || valid != nil else { return }
        spacePalettes[space] = valid
        UserDefaults.standard.set(valid, forKey: space.paletteKey)
        refreshEffectiveTheme()
    }

    func showLibrarySpace(_ space: LibrarySpace) {
        librarySpace = space
        refreshEffectiveTheme()
    }

    func showDocument(in space: LibrarySpace?) {
        documentSpace = space
        refreshEffectiveTheme()
        // Lecteur fermé (`AppModel.openDocumentId` à nil) : la taille de texte changée pendant la lecture s'applique.
        if space == nil { applyTextSizeIfIdle() }
    }

    /// Taille de texte d'iOS changée, pas encore appliquée. Reconstruire la racine recrée le lecteur (PDF rechargé) et
    /// ferme toute feuille ouverte (Réglages, tableau de bord, notes…) : on attend un écran sans livre ni feuille, puis
    /// on réessaie à la fermeture du livre, des Réglages (`applyAppearance`) ou au retour dans l'app (P-2, revue Codex).
    /// `documentSpace` suit la même condition que l'affichage du lecteur (`showsReader`, document présent).
    private var textSizePending = false
    private var observers: [NSObjectProtocol] = []
    private var textSizeRetry: Timer?

    /// Aussi pour « Comme l'iPad » : l'apparence d'iOS relue au retour dans l'app, appliquée sur le même écran libre.
    private func applyTextSizeIfIdle() {
        // Un seul minuteur à la fois : chaque appel (notification, retour dans l'app, minuteur) annule le précédent.
        textSizeRetry?.invalidate()
        textSizeRetry = nil
        let night = appearance.isNight
        guard textSizePending || night != self.night, documentSpace == nil else { return }
        // Feuille ouverte : aucune notification commune à leur fermeture ; on revient voir chaque seconde, et
        // seulement tant qu'une taille attend (revue Codex, passage 2 : Notes fermée, tailles mélangées sinon).
        // Le chat de l'accueil est une fenêtre de l'app : reconstruire la racine couperait sa réponse.
        let chat = ChatWindow.shared
        guard !Self.sheetPresented, chat.documentId == nil, !chat.general, !chat.listing else {
            textSizeRetry = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.applyTextSizeIfIdle() }
            }
            return
        }
        textSizePending = false
        if night != self.night {
            self.night = night
            refreshEffectiveTheme()
        }
        applyAppearance()
    }

    /// Une feuille, une alerte ou un plein écran est présenté par-dessus la racine.
    private static var sheetPresented: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    private func refreshEffectiveTheme() {
        let id = LibrarySpace.effectivePaletteID(general: theme.id, overrides: spacePalettes,
                                                library: librarySpace, document: documentSpace,
                                                available: Self.paletteIDs, enabled: PersonalPadLibrary.isAvailable)
        let next = shown(Theme.all.first { $0.id == id } ?? theme)
        if Theme.current != next { ThemeArt.clear() }
        Theme.current = next
        if next != effectiveTheme { effectiveTheme = next }
        styleWindows()
    }

    /// Apparence claire ou sombre du thème donnée aux fenêtres elles-mêmes. `preferredColorScheme` ne la donne qu'au
    /// contenu : les menus d'appui long, présentés par la fenêtre, suivaient le réglage d'iOS (menu noir, thème clair).
    private func styleWindows() {
        let style: UIUserInterfaceStyle = effectiveTheme.isLight ? .light : .dark
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows)
        where window.overrideUserInterfaceStyle != style {
            window.overrideUserInterfaceStyle = style
        }
    }

    /// Apparence choisie (palette générale, palettes d'espace et style), visible tout de suite dans Réglages → Thèmes qui
    /// observe ce gestionnaire. Les palettes d'espace en font partie : sans elles, choisir « Comme la palette générale »
    /// ou une autre carte d'espace ne reconstruisait rien à la fermeture des Réglages (recette iPad 1.5.0, point 2.3).
    var appearanceRevision: String {
        // La taille de texte d'iOS en fait partie : `Atelier.font` la lit à la construction des vues (P-2).
        choice + "|" + Atelier.textSizeCategory.rawValue
    }

    /// La même, sans la taille de texte : ce qui se choisit dans les Réglages.
    private var choice: String {
        let spaces = LibrarySpace.allCases.map { $0.rawValue + "=" + (spacePalettes[$0] ?? "") }.joined(separator: ",")
        return theme.id + "|" + spaces + (night ? "|nuit" : "")
    }
    private var appliedChoice = ""

    /// Thème réellement affiché : change aussi quand on passe d'un espace à l'autre (`themeRevision`).
    var effectiveRevision: String { effectiveTheme.id + (night ? "|nuit" : "") }
    /// Apparence appliquée à toute l'app : identité de la racine, mise à jour seulement à la fermeture des Réglages
    /// (`applyAppearance`). Les couleurs sont lues dans des valeurs globales que SwiftUI ne surveille pas : seule une
    /// reconstruction garantit que toutes les vues, UIKit et pages web comprises, prennent la nouvelle apparence ;
    /// la faire pendant le choix fermerait la feuille Réglages (revue Claude de 41e2ba5, constat 1).
    @Published private(set) var appliedAppearance: String = ""

    /// Fermeture des Réglages. Rien de choisi : une taille de texte reçue pendant un chat attend encore sa fin.
    func settingsClosed() {
        if appliedChoice == choice { applyTextSizeIfIdle() } else { applyAppearance() }
    }

    func applyAppearance() {
        appliedChoice = choice
        if appliedAppearance != appearanceRevision {
            effectiveTheme.style.applyToNavigationBars()
            appliedAppearance = appearanceRevision
        }
    }

    init() {
        // Créé après `KyokashoApp.init`, donc après la restauration : une ancienne sauvegarde peut ramener un ancien thème.
        Self.migrateStoredThemes()
        let id = UserDefaults.standard.string(forKey: "theme.id")
        let theme = Theme.all.first { $0.id == id } ?? .koi
        self.theme = theme
        effectiveTheme = theme
        night = ThemeAppearance.stored.isNight
        librarySpace = UserDefaults.standard.string(forKey: LibrarySpace.storageKey)
            .flatMap(LibrarySpace.init(rawValue:)) ?? .study
        if PersonalPadLibrary.isAvailable {
            for space in LibrarySpace.allCases {
                spacePalettes[space] = LibrarySpace.paletteID(UserDefaults.standard.string(forKey: space.paletteKey),
                                                             available: Self.paletteIDs)
            }
        }
        refreshEffectiveTheme()
        effectiveTheme.style.applyToNavigationBars()
        (appliedAppearance, appliedChoice) = (appearanceRevision, choice)
        Self.shared = self
        // Créé une seule fois (`@StateObject` de l'app) : les observateurs vivent autant que l'app. Plusieurs
        // notifications au même plafond ne reconstruisent rien (`applyAppearance` compare la révision).
        observers = [
            NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.textSizePending = true; self?.applyTextSizeIfIdle() }
            },
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.applyTextSizeIfIdle() }
            },
            // Première fenêtre de l'app, avant sa première image : film de lancement du thème.
            NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil,
                                                   queue: nil) { [weak self] note in
                guard let window = note.object as? UIWindow else { return }
                MainActor.assumeIsolated { if let self { LaunchFilm.play(on: window, theme: self.effectiveTheme.id) } }
            },
            // Fenêtre créée après ce gestionnaire (lancement, deuxième fenêtre).
            NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.styleWindows() }
            },
        ]
    }

    /// Thèmes remplacés : sans effet quand aucun ancien choix n'est enregistré.
    private static func migrateStoredThemes() {
        let defaults = UserDefaults.standard
        let changes = ThemeMigration.changes(available: paletteIDs, spaces: PersonalPadLibrary.isAvailable) { defaults.string(forKey: $0) }
        guard !changes.isEmpty else { return }
        // Valeur absente : la clé est retirée.
        for (key, id) in changes { defaults.set(id, forKey: key) }
        Diagnostics.log("Thèmes remplacés : \(changes.count) choix repris", "affichage")
    }

    /// Un seul thème pour toute l'app. L'espace principal n'a plus de choix à part (`ThemeMigration` a repris l'ancien) ;
    /// celui du manga se règle juste à côté.
    func select(_ theme: Theme) {
        UserDefaults.standard.set(theme.id, forKey: "theme.id")
        self.theme = theme
        refreshEffectiveTheme()
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Réglages → Thèmes : une carte par thème, avec son vrai fond, ses couleurs et ses formes.
struct ThemePickerView: View {
    /// iPad : le manga peut garder son propre thème.
    @State private var editsManga = false
    @ObservedObject private var themes: ThemeManager = ThemeManager.shared // voir `ThemeAppearancePicker`
    @AppStorage("appearance.themePatterns") private var patternsEnabled = true
    @AppStorage(ThemeScene.readerKey) private var readerDecor = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Choisis ton thème.").font(.title2.weight(.semibold))
                        .foregroundStyle(Atelier.textPrimary)
                    Text("Un thème change tout : couleurs, formes, titres et décor. Les pages du manuel ne changent jamais.")
                        .font(.subheadline).foregroundStyle(Atelier.textSecondary)
                    ThemeAppearancePicker().padding(.top, 8)
                    Toggle("Motifs de fond", isOn: $patternsEnabled)
                        .font(.subheadline).tint(Atelier.Tint.read).padding(.top, 8)
                    Toggle("Décor autour des pages", isOn: $readerDecor)
                        .font(.subheadline).tint(Atelier.Tint.read)
                    Text("Si tu choisis une couleur de fond pour la lecture, elle passe avant le décor.")
                        .font(.footnote).foregroundStyle(Atelier.textSecondary)
                    // Une installation déjà en anglais doit pouvoir revenir au français.
                    AppLanguagePicker()
                }
                if PersonalPadLibrary.isAvailable {
                    HStack(spacing: 4) {
                        segment(manga: false, title: String(localized: "Toute l'app"))
                        segment(manga: true, title: String(localized: "Manga"))
                    }
                    .padding(4)
                    .background(Atelier.surfaceHigh, in: Capsule())
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    if editsManga {
                        card(themes.shown(themes.theme), title: String(localized: "Comme toute l'app"),
                             selected: themes.paletteID(for: .manga) == nil) { themes.selectPalette(nil, for: .manga) }
                    }
                    ForEach(Theme.all) { theme in
                        card(themes.shown(theme), title: theme.name,
                             selected: (editsManga ? themes.paletteID(for: .manga) : themes.theme.id) == theme.id) {
                            if editsManga { themes.selectPalette(theme.id, for: .manga) } else { themes.select(theme) }
                        }
                    }
                }
            }
            .padding(22)
        }
        .background(Atelier.canvas)
        .navigationTitle("Thèmes et couleurs")
    }

    private func segment(manga: Bool, title: String) -> some View {
        let selected = editsManga == manga
        return Button { editsManga = manga } label: {
            Text(ui: title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Atelier.onAccentInk : Atelier.textPrimary)
                .background(selected ? Atelier.Tint.read : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func card(_ theme: Theme, title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.style.cornerScale * 14, style: .continuous)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ThemePreview(theme: theme, selected: selected)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ui: title).font(theme.style.titleFont(Atelier.scaled(17))).foregroundStyle(theme.ink)
                    Text(ui: theme.atmosphere).font(Atelier.font(12)).foregroundStyle(theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                .background(theme.surface)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(selected ? theme.read : theme.separator, lineWidth: selected ? 2 : 1))
            // Le motif de l'aperçu ne reçoit pas le toucher : sans forme déclarée, seul le nom choisissait la carte.
            .contentShape(shape)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(title)
        .accessibilityValue(selected ? String(localized: "Sélectionné") : theme.atmosphere)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
