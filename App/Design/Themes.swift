// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI
import UIKit

/// Préférences de l'accueil personnel, invisibles sur Mac et iPhone.
enum PersonalPadLibrary {
    static let compactDocumentsKey = "appearance.ipadLibrary.compactDocuments"

    static var isAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return UIDevice.current.userInterfaceIdiom == .pad && !ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }
}

/// Nouvelle présentation (refonte graphique, PLAN-REFONTE-001) : lecteur et accueil iPad redessinés ; leurs couleurs
/// restent celles du thème actif (avenant AV-REFONTE-01). Désactivée par défaut ; désactivée, tout redevient comme
/// avant. Clé à part : elle n'écrit jamais `theme.id`, `style.id` ni les palettes d'espace, et une ancienne version
/// qui ne la connaît pas l'ignore.
enum NewLayout {
    static let storageKey = "appearance.readerRefresh"
    static let defaultEnabled = false

    /// Réservée à l'iPad, comme l'accueil personnel (le Mac garde sa présentation).
    static var isAvailable: Bool { PersonalPadLibrary.isAvailable }
    static var isEnabled: Bool {
        isAvailable && (UserDefaults.standard.object(forKey: storageKey) as? Bool ?? defaultEnabled)
    }
}

/// Un thème = une palette : fonds, une couleur par fonction, un fond dessiné (`ThemeBackdrop`), et sa variante
/// (lot 3 des styles, planche choisie par NOxygen59 le 29/10/2026) : **nuit** (fonds sombres, tous les thèmes
/// d'origine), **clair** ou **sépia** (fonds clairs : interface iOS en mode clair, encres foncées).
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
    var backdrop: Backdrop = .grid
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

    /// Niveaux communs : une légende reste lisible sur le panneau le plus clair.
    var secondaryInk: Color { ink.opacity(secondaryLevel) }
    var tertiaryInk: Color { ink.opacity(tertiaryLevel) }
    var colorScheme: ColorScheme { isLight ? .light : .dark }
    var separator: Color { ink.opacity(0.13) }

    var atmosphere: String {
        switch id {
        case "atelier": return String(localized: "Graphite profond · menthe patinée")
        case "clair": return String(localized: "Papier blanc · encre graphite")
        case "papier": return String(localized: "Papier washi · encre bleue")
        case "sepia": return String(localized: "Papier ancien · encre brune")
        case "brutal": return String(localized: "Crème et encre · couleurs franches")
        case "swiss": return String(localized: "Blanc, noir · rouge suisse")
        case "synthwave": return String(localized: "Nuit violette · cyan et rose néon")
        case "terre": return String(localized: "Argile et lin · mousse et rouille")
        case "foret": return String(localized: "Sous-bois · sauge et rouge argile")
        case "braise": return String(localized: "Prune veloutée · cuivre doux")
        case "sable": return String(localized: "Sable chaud · crème et terre cuite")
        case "lagon": return String(localized: "Ardoise marine · jaune solaire")
        case "washi": return String(localized: "Papier fibreux · encre et céladon")
        case "architecte": return String(localized: "Bleu de Prusse · traits de craie")
        case "interieur": return String(localized: "Chêne fumé · lignes d'intérieur")
        case "soir": return String(localized: "Prune nocturne · lumière ambrée")
        case "encre": return String(localized: "Encre de charbon · laiton brossé")
        case "sakura": return String(localized: "Rose poudré · nuit de printemps")
        case "genko": return String(localized: "Feuille d'exercice · cases vertes")
        case "riso": return String(localized: "Trame rose et bleue · impression décalée")
        case "showa": return String(localized: "Café des années 70 · moutarde et avocat")
        case "kokuban": return String(localized: "Tableau vert · craies de couleur")
        case "contour": return String(localized: "Bleu nuit · kanji en courbes de niveau")
        default: return ""
        }
    }

    enum Backdrop: Equatable {
        case plain, grid, paper, engraving, blocks, swiss, neon, earth, forest, embers, dunes, waves
        case washi, blueprint, floorplan, dusk, ink, sakura
        /// Lot du 24/11/2026 (maquette v3 choisie par NOxygen59) : fonds tirés de l'écriture et de l'école japonaises.
        case genko, riso, showa, kokuban, contour
    }

    /// Repère visuel du thème, utilisé dans les aperçus sans texte supplémentaire à traduire.
    var symbol: String {
        switch id {
        case "atelier": return "pencil.and.ruler"
        case "clair": return "sun.max"
        case "papier": return "book"
        case "sepia": return "book.closed"
        case "brutal": return "square.stack.3d.up.fill"
        case "swiss": return "square.grid.3x3"
        case "synthwave": return "sunset" // `sun.horizon` n'existe qu'à partir d'iOS 17.
        case "terre": return "circle.hexagongrid"
        case "foret": return "leaf"
        case "braise": return "flame"
        case "sable": return "wind"
        case "lagon": return "water.waves"
        case "washi": return "doc.text"
        case "architecte": return "compass.drawing"
        case "interieur": return "chair.lounge"
        case "soir": return "moon.haze"
        case "encre": return "paintbrush.pointed"
        case "sakura": return "camera.macro"
        case "genko": return "pencil.line"
        case "riso": return "circle.grid.3x3.fill"
        case "showa": return "cup.and.saucer"
        case "kokuban": return "studentdesk"
        case "contour": return "mountain.2"
        default: return "circle"
        }
    }

    static let atelier = Theme(
        id: "atelier", name: String(localized: "Atelier (graphite)"),
        canvas: Color(hex: 0x101619), surface: Color(hex: 0x1C252A), surfaceHigh: Color(hex: 0x2A353C),
        ink: Color(hex: 0xEFF4F2),
        read: Color(hex: 0x81D8CB), annotate: Color(hex: 0xF0C775), japanese: Color(hex: 0xFA9A8D),
        ai: Color(hex: 0xBFB0EF), cloud: Color(hex: 0x91BDEC), backdrop: .grid)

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

    static let sable = Theme(
        id: "sable", name: String(localized: "Sable (orange et crème)"),
        canvas: Color(hex: 0x1C1914), surface: Color(hex: 0x2C261F), surfaceHigh: Color(hex: 0x3D342A),
        ink: Color(hex: 0xF8F1E5),
        read: Color(hex: 0xDEC39B), annotate: Color(hex: 0xE9C06C), japanese: Color(hex: 0xF2AE80),
        ai: Color(hex: 0xCDB9DE), cloud: Color(hex: 0xA8C8D4), backdrop: .dunes)

    static let lagon = Theme(
        id: "lagon", name: String(localized: "Lagon (jaune et ardoise)"),
        canvas: Color(hex: 0x111D21), surface: Color(hex: 0x1D2D33), surfaceHigh: Color(hex: 0x2C3F46),
        ink: Color(hex: 0xEBF4F2),
        read: Color(hex: 0xEAD66F), annotate: Color(hex: 0xE3C990), japanese: Color(hex: 0x99C7CB),
        ai: Color(hex: 0xBEB9E4), cloud: Color(hex: 0x78DCE0), backdrop: .waves)

    static let washi = Theme(
        id: "washi", name: String(localized: "Washi (papier et encre)"),
        canvas: Color(hex: 0x1D1C18), surface: Color(hex: 0x2C2A24), surfaceHigh: Color(hex: 0x3C3930),
        ink: Color(hex: 0xF5EFE1),
        read: Color(hex: 0xB8CCAA), annotate: Color(hex: 0xE1C38B), japanese: Color(hex: 0xEBA493),
        ai: Color(hex: 0xC9B9D9), cloud: Color(hex: 0xA6C2CD), backdrop: .washi)

    /// Grille d'architecte : le thème du manuel.
    static let architecte = Theme(
        id: "architecte", name: String(localized: "Architecte (plan bleu)"),
        canvas: Color(hex: 0x101E30), surface: Color(hex: 0x1D3046), surfaceHigh: Color(hex: 0x2B435D),
        ink: Color(hex: 0xEFF6FC),
        read: Color(hex: 0xA0D6F1), annotate: Color(hex: 0xEED39A), japanese: Color(hex: 0xF5A294),
        ai: Color(hex: 0xC6BDF1), cloud: Color(hex: 0xA3D8D0), backdrop: .blueprint)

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

    static let encre = Theme(
        id: "encre", name: String(localized: "Encre et or"),
        canvas: Color(hex: 0x101211), surface: Color(hex: 0x20221F), surfaceHigh: Color(hex: 0x30332D),
        ink: Color(hex: 0xF4F0E4),
        read: Color(hex: 0xD9C28C), annotate: Color(hex: 0xEDDAAB), japanese: Color(hex: 0xEBA496),
        ai: Color(hex: 0xCBBFE2), cloud: Color(hex: 0xB2C7D0), backdrop: .ink)

    static let sakura = Theme(
        id: "sakura", name: String(localized: "Sakura (nuit de printemps)"),
        canvas: Color(hex: 0x211921), surface: Color(hex: 0x302530), surfaceHigh: Color(hex: 0x423440),
        ink: Color(hex: 0xFBEFF3),
        read: Color(hex: 0xB9D1BF), annotate: Color(hex: 0xE9D0A8), japanese: Color(hex: 0xF1B1CB),
        ai: Color(hex: 0xD1C1EB), cloud: Color(hex: 0xB4CCE6), backdrop: .sakura)

    // Lot du 24/11/2026 (maquette `THEMES-ORIGINAUX-v3`) : contrastes calculés, chaque couleur de fonction tient 4,5:1
    // sur les trois fonds et sous le texte posé dessus (`onAccent`).
    static let showa = Theme(
        id: "showa", name: String(localized: "Shōwa (kissaten rétro)"),
        canvas: Color(hex: 0x261A13), surface: Color(hex: 0x35261C), surfaceHigh: Color(hex: 0x473425),
        ink: Color(hex: 0xFBEEDA),
        read: Color(hex: 0xF3B53F), annotate: Color(hex: 0xF29B5B), japanese: Color(hex: 0xFF8F78),
        ai: Color(hex: 0xD3B8F2), cloud: Color(hex: 0xA9D39A), backdrop: .showa, onAccent: Color(hex: 0x1E140D))

    static let kokuban = Theme(
        id: "kokuban", name: String(localized: "Kokuban (tableau de classe)"),
        canvas: Color(hex: 0x1E3832), surface: Color(hex: 0x27453E), surfaceHigh: Color(hex: 0x32544B),
        ink: Color(hex: 0xF2F4EE),
        read: Color(hex: 0xF2E38B), annotate: Color(hex: 0xF5C38A), japanese: Color(hex: 0xF7B3C2),
        ai: Color(hex: 0xD6C9F7), cloud: Color(hex: 0xA9D4F5), backdrop: .kokuban, onAccent: Color(hex: 0x15241F))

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

    /// Couleurs de la maquette Washi de la refonte (PLAN-REFONTE-001, AV-REFONTE-01) : papier, encre bleue. Identifiant
    /// distinct de `washi` (thème sombre d'origine, inchangé). Vert relevé à `1C7356` pour tenir 4,5:1 sur le fond.
    static let papier = Theme(
        id: "papier", name: String(localized: "Papier (encre bleue)"),
        canvas: Color(hex: 0xEEEDE8), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xF3F2EE),
        ink: Color(hex: 0x1E272C),
        read: Color(hex: 0x1C7356), annotate: Color(hex: 0x8A5A00), japanese: Color(hex: 0xB5402F),
        ai: Color(hex: 0x6347B8), cloud: Color(hex: 0x2C4A86), backdrop: .paper,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x1E272C), shadowTint: Color(hex: 0x1E272C),
        secondaryLevel: 0.82, tertiaryLevel: 0.72)

    /// Variante sépia de la planche du 29/10/2026.
    static let sepia = Theme(
        id: "sepia", name: String(localized: "Sépia (papier ancien)"),
        canvas: Color(hex: 0xEFE4D0), surface: Color(hex: 0xF8F0E1), surfaceHigh: Color(hex: 0xE6D8BE),
        ink: Color(hex: 0x3B2A1A),
        read: Color(hex: 0x1C6457), annotate: Color(hex: 0x845000), japanese: Color(hex: 0xA53A24),
        ai: Color(hex: 0x5E4A9E), cloud: Color(hex: 0x2F5F8A), backdrop: .engraving,
        isLight: true, onAccent: Color(hex: 0xFFF8EC), contrast: Color(hex: 0x3B2A1A), shadowTint: Color(hex: 0x3B2A1A),
        secondaryLevel: 0.82, tertiaryLevel: 0.75)

    // Palettes proposées par les styles du premier lot (S2, 29/10/2026).
    static let brutal = Theme(
        id: "brutal", name: String(localized: "Brutal (crème et encre)"),
        canvas: Color(hex: 0xFFF4D6), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xFFEFB0),
        ink: Color(hex: 0x111111),
        read: Color(hex: 0x0050C8), annotate: Color(hex: 0x8A4B00), japanese: Color(hex: 0xB0154F),
        ai: Color(hex: 0x5B2DB8), cloud: Color(hex: 0x006D5B), backdrop: .blocks,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x111111), shadowTint: Color(hex: 0x111111),
        secondaryLevel: 0.82, tertiaryLevel: 0.72)

    static let swiss = Theme(
        id: "swiss", name: String(localized: "Suisse (blanc et rouge)"),
        canvas: Color(hex: 0xF2F2F2), surface: Color(hex: 0xFFFFFF), surfaceHigh: Color(hex: 0xE6E6E6),
        ink: Color(hex: 0x111111),
        read: Color(hex: 0xC01F14), annotate: Color(hex: 0x8A5A00), japanese: Color(hex: 0x9E1B32),
        ai: Color(hex: 0x3F3FBF), cloud: Color(hex: 0x1F5FA8), backdrop: .swiss,
        isLight: true, onAccent: Color(hex: 0xFFFFFF), contrast: Color(hex: 0x111111), shadowTint: Color(hex: 0x111111),
        secondaryLevel: 0.82, tertiaryLevel: 0.72)

    static let synthwave = Theme(
        id: "synthwave", name: String(localized: "Synthwave (néon)"),
        canvas: Color(hex: 0x140A26), surface: Color(hex: 0x221238), surfaceHigh: Color(hex: 0x321C4E),
        ink: Color(hex: 0xF6EEFF),
        read: Color(hex: 0x5CF2E6), annotate: Color(hex: 0xFFD166), japanese: Color(hex: 0xFF6EC7),
        ai: Color(hex: 0xB69CFF), cloud: Color(hex: 0x7FB7FF), backdrop: .neon)

    static let terre = Theme(
        id: "terre", name: String(localized: "Terre (wabi-sabi)"),
        canvas: Color(hex: 0xE9E2D6), surface: Color(hex: 0xF3EEE5), surfaceHigh: Color(hex: 0xDDD3C3),
        ink: Color(hex: 0x2E2A24),
        read: Color(hex: 0x3F5A2E), annotate: Color(hex: 0x7A4A12), japanese: Color(hex: 0x8E3B2A),
        ai: Color(hex: 0x5A4A78), cloud: Color(hex: 0x3D5A6B), backdrop: .earth,
        isLight: true, onAccent: Color(hex: 0xFBF7EF), contrast: Color(hex: 0x2E2A24), shadowTint: Color(hex: 0x2E2A24),
        secondaryLevel: 0.82, tertiaryLevel: 0.75)

    static let all: [Theme] = [.atelier, .clair, .papier, .sepia, .brutal, .swiss, .synthwave, .terre, .washi, .architecte, .interieur, .soir, .encre, .sakura,
                               .foret, .braise, .sable, .lagon, .genko, .riso, .showa, .kokuban, .contour]

    /// Thème en cours (lu par `Atelier`). Changé par `ThemeManager`.
    static var current: Theme = .atelier

    /// Couleurs du thème en cours pour le HTML du dictionnaire (`GlossaryRenderer.palette`).
    static var cssPalette: [String: String] {
        let t = current
        func hex(_ c: Color) -> String { UIColor(c).hexString }
        return ["fg": hex(t.ink), "bg": hex(t.surface), "bg2": hex(t.surfaceHigh), "jp": hex(t.japanese),
                "read": hex(t.read), "ann": hex(t.annotate), "ai": hex(t.ai)]
    }
}

/// Choix de la palette (`Theme`) et du style (`AppStyle`), gardés entre deux lancements. Les valeurs publiées
/// rafraîchissent l'interface sans remplacer sa racine, afin de conserver les fenêtres et la navigation en cours.
@MainActor
final class ThemeManager: ObservableObject {
    @Published private(set) var theme: Theme
    @Published private(set) var style: AppStyle
    @Published private(set) var effectiveTheme: Theme
    @Published private var spacePalettes: [LibrarySpace: String] = [:]
    private var librarySpace: LibrarySpace

    private var documentSpace: LibrarySpace?
    private static let paletteIDs = Set(Theme.all.map(\.id))

    func paletteID(for space: LibrarySpace) -> String? { spacePalettes[space] }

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
    private var textSizeObservers: [NSObjectProtocol] = []
    private var textSizeRetry: Timer?

    private func applyTextSizeIfIdle() {
        // Un seul minuteur à la fois : chaque appel (notification, retour dans l'app, minuteur) annule le précédent.
        textSizeRetry?.invalidate()
        textSizeRetry = nil
        guard textSizePending, documentSpace == nil else { return }
        // Feuille ouverte : aucune notification commune à leur fermeture ; on revient voir chaque seconde, et
        // seulement tant qu'une taille attend (revue Codex, passage 2 : Notes fermée, tailles mélangées sinon).
        guard !Self.sheetPresented else {
            textSizeRetry = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.applyTextSizeIfIdle() }
            }
            return
        }
        textSizePending = false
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
        let next = Theme.all.first { $0.id == id } ?? theme
        Theme.current = next
        if next != effectiveTheme { effectiveTheme = next }
    }

    /// Apparence choisie (palette générale, palettes d'espace et style), visible tout de suite dans Réglages → Thèmes qui
    /// observe ce gestionnaire. Les palettes d'espace en font partie : sans elles, choisir « Comme la palette générale »
    /// ou une autre carte d'espace ne reconstruisait rien à la fermeture des Réglages (recette iPad 1.5.0, point 2.3).
    var appearanceRevision: String {
        let spaces = LibrarySpace.allCases.map { $0.rawValue + "=" + (spacePalettes[$0] ?? "") }.joined(separator: ",")
        // La taille de texte d'iOS en fait partie : `Atelier.font` la lit à la construction des vues (P-2).
        return theme.id + "|" + style.id + "|" + spaces + "|" + Atelier.textSizeCategory.rawValue
    }

    /// Palette réellement affichée et style : change aussi quand on passe d'un espace à l'autre (`themeRevision`).
    var effectiveRevision: String { effectiveTheme.id + "|" + style.id }
    /// Apparence appliquée à toute l'app : identité de la racine, mise à jour seulement à la fermeture des Réglages
    /// (`applyAppearance`). Les couleurs sont lues dans des valeurs globales que SwiftUI ne surveille pas : seule une
    /// reconstruction garantit que toutes les vues, UIKit et pages web comprises, prennent la nouvelle apparence ;
    /// la faire pendant le choix fermerait la feuille Réglages (revue Claude de 41e2ba5, constat 1).
    @Published private(set) var appliedAppearance: String = ""

    func applyAppearance() {
        if appliedAppearance != appearanceRevision { appliedAppearance = appearanceRevision }
    }

    init() {
        let id = UserDefaults.standard.string(forKey: "theme.id")
        let styleId = UserDefaults.standard.string(forKey: "style.id")
        let theme = Theme.all.first { $0.id == id } ?? .atelier
        let style = AppStyle.all.first { $0.id == styleId } ?? .atelier
        self.theme = theme
        self.style = style
        effectiveTheme = theme
        librarySpace = UserDefaults.standard.string(forKey: LibrarySpace.storageKey)
            .flatMap(LibrarySpace.init(rawValue:)) ?? .study
        if PersonalPadLibrary.isAvailable {
            for space in LibrarySpace.allCases {
                spacePalettes[space] = LibrarySpace.paletteID(UserDefaults.standard.string(forKey: space.paletteKey),
                                                             available: Self.paletteIDs)
            }
        }
        refreshEffectiveTheme()
        AppStyle.current = style
        appliedAppearance = appearanceRevision
        // Créé une seule fois (`@StateObject` de l'app) : les observateurs vivent autant que l'app. Plusieurs
        // notifications au même plafond ne reconstruisent rien (`applyAppearance` compare la révision).
        textSizeObservers = [
            NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.textSizePending = true; self?.applyTextSizeIfIdle() }
            },
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.applyTextSizeIfIdle() }
            },
        ]
    }

    /// Choisir un style applique aussi sa palette proposée (décision du 29/10/2026) ; une autre palette peut être
    /// choisie ensuite, elle est gardée jusqu'au prochain changement de style.
    func select(style: AppStyle) {
        guard style != self.style else { return }
        UserDefaults.standard.set(style.id, forKey: "style.id")
        AppStyle.current = style
        if let palette = Theme.all.first(where: { $0.id == style.defaultTheme }), palette != theme {
            UserDefaults.standard.set(palette.id, forKey: "theme.id")
            theme = palette
        }
        self.style = style
        refreshEffectiveTheme()
    }

    func select(_ theme: Theme) {
        guard theme != self.theme else { return }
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

/// Réglages → Apparence : le vrai motif reste visible au-dessus d'un échantillon d'interface.
struct ThemePickerView: View {
    @State private var editedSpace: LibrarySpace = .study
    @EnvironmentObject private var themes: ThemeManager
    @AppStorage("appearance.themePatterns") private var patternsEnabled = true
    @AppStorage(PersonalPadLibrary.compactDocumentsKey) private var compactDocuments = true
    @AppStorage(NewLayout.storageKey) private var newLayout = NewLayout.defaultEnabled

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if NewLayout.isAvailable {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Nouvelle présentation", isOn: $newLayout)
                            .font(Atelier.font(17, weight: .semibold))
                            .tint(Atelier.Tint.cloud)
                        Text("Lecteur et accueil redessinés, aux couleurs de ton thème. Désactivée, tout redevient comme avant.")
                            .font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                    }
                    .padding(16)
                    .atelierPanel()
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Choisis ton style.").font(.title2.weight(.semibold))
                        .foregroundStyle(Atelier.textPrimary)
                    Text("Le style donne les formes, les bordures, les ombres et les polices. Il propose sa palette ; tu peux en choisir une autre juste en dessous. Les pages du manuel ne changent jamais.")
                        .font(.subheadline).foregroundStyle(Atelier.textSecondary)
                    Toggle("Motifs de fond", isOn: $patternsEnabled)
                        .font(.subheadline).tint(Atelier.Tint.read).padding(.top, 8)
                    AppLanguagePicker()
                }
                if PersonalPadLibrary.isAvailable {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Thèmes par espace sur cet iPad").font(.headline)
                        spacePalettes
                        Toggle("Documents ouverts compacts", isOn: $compactDocuments)
                    }
                    .tint(Atelier.Tint.read)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    ForEach(AppStyle.featured) { style in
                        Button { themes.select(style: style) } label: { styleCard(style) }
                            .buttonStyle(PressScale())
                            .accessibilityLabel(style.name)
                            .accessibilityValue(themes.style == style ? String(localized: "Sélectionné") : style.summary)
                            .accessibilityAddTraits(themes.style == style ? .isSelected : [])
                    }
                }
                HStack {
                    Text("Sélectionné").foregroundStyle(Atelier.textSecondary)
                    Text(ui: themes.style.name).foregroundStyle(Atelier.textPrimary)
                }.font(.subheadline)
                DisclosureGroup("Palette") {
                if PersonalPadLibrary.isAvailable {
                    Text("La palette générale s’applique aux espaces qui utilisent la carte de repli.")
                        .font(.footnote).foregroundStyle(Atelier.textSecondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 18)], spacing: 18) {
                    ForEach(Theme.all) { theme in
                        Button { themes.select(theme) } label: { card(theme) }
                            .buttonStyle(PressScale())
                            .accessibilityLabel(theme.name)
                            .accessibilityValue(themes.theme == theme ? String(localized: "Sélectionné") : theme.atmosphere)
                            .accessibilityAddTraits(themes.theme == theme ? .isSelected : [])
                    }
                }.padding(.top, 12)
                }
                .font(.title3.weight(.semibold)).foregroundStyle(Atelier.textPrimary)
            }
            .padding(22)
        }
        .background(Atelier.canvas)
        .navigationTitle("Thèmes")
    }

    private var spacePalettes: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                spaceSegment(.study, title: String(localized: "Kyōkasho"))
                spaceSegment(.manga, title: String(localized: "Manga"))
            }
            .padding(4)
            .background(Atelier.surfaceHigh, in: Capsule())
            .frame(maxWidth: .infinity)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                ForEach(spaceCardOrder, id: \.self) { id in
                    if id.isEmpty {
                        spaceCard(themes.theme, id: nil, title: String(localized: "Comme la palette générale"))
                    } else if let theme = Theme.all.first(where: { $0.id == id }) {
                        spaceCard(theme, id: theme.id, title: theme.name)
                    }
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: spaceCardOrder)
        }
    }

    /// Ordre des cartes de l'espace : la palette choisie passe en tête ; désélectionnée, elle reprend sa place
    /// (recette iPad 1.5.0, point 2.2). Chaîne vide = carte « Comme la palette générale », déjà première.
    private var spaceCardOrder: [String] {
        SpacePaletteOrder.cards(all: Theme.all.map(\.id), selected: themes.paletteID(for: editedSpace))
    }

    private func spaceSegment(_ space: LibrarySpace, title: String) -> some View {
        let selected = editedSpace == space
        return Button { editedSpace = space } label: {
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

    private func spaceCard(_ theme: Theme, id: String?, title: String) -> some View {
        let selected = themes.paletteID(for: editedSpace) == id
        return Button { themes.selectPalette(id, for: editedSpace) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ThemePreview(theme: theme, style: themes.style, selected: selected)
                HStack {
                    Text(ui: title).font(.subheadline.weight(.semibold))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
                }
                .foregroundStyle(theme.ink)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface)
            }
            .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(14)))
            .overlay(RoundedRectangle(cornerRadius: Atelier.corner(14))
                .strokeBorder(selected ? theme.read : theme.separator, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Aperçu complet : mêmes motifs, couleurs, formes et relief que le style réellement choisi.
    private func styleCard(_ s: AppStyle) -> some View {
        let on = themes.style == s
        let palette = Theme.all.first { $0.id == s.defaultTheme } ?? .atelier
        let corner = 18 * s.cornerScale
        return VStack(alignment: .leading, spacing: 0) {
            ThemePreview(theme: palette, style: s, selected: on)
            VStack(alignment: .leading, spacing: 6) {
                Text(ui: s.name).font(.system(size: 16, weight: .semibold, design: s.fontDesign)).foregroundStyle(palette.ink)
                Text(ui: s.summary).font(.system(size: 12, design: s.fontDesign)).foregroundStyle(palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
            .background(palette.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(on ? palette.read : palette.separator, lineWidth: on ? 2 : 1))
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private func card(_ t: Theme) -> some View {
        let on = themes.theme == t
        return HStack(spacing: 12) {
            HStack(spacing: 3) {
                ForEach(Array([t.canvas, t.read, t.japanese].enumerated()), id: \.offset) { _, color in
                    Capsule().fill(color).frame(width: 12, height: 38)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(ui: t.name).font(Atelier.font(14, weight: .semibold)).foregroundStyle(t.ink)
                Text(ui: t.atmosphere).font(Atelier.font(11)).foregroundStyle(t.secondaryInk)
            }
            Spacer(minLength: 0)
            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(t.read)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .background(t.surface, in: RoundedRectangle(cornerRadius: Atelier.corner(14)))
        .overlay(RoundedRectangle(cornerRadius: Atelier.corner(14))
            .strokeBorder(on ? t.read : t.separator, lineWidth: on ? 2 : 1))
        .contentShape(RoundedRectangle(cornerRadius: Atelier.corner(14)))
    }
}
