// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI
import UIKit

/// Forme d'un thème : arrondis, titres, relief, bordure, verre. Chaque `Theme` porte la sienne : choisir un thème choisit
/// tout (décision de NOxygen59 du 14/12/2026 : un seul choix, plus de style et de palette mélangés).
/// Elle habille toute l'app, lecteur compris, jamais les pages du manuel (PDF, papier, encre des notes, exports).
struct AppStyle: Equatable {
    // MARK: Forme
    /// Facteur appliqué à tous les arrondis de l'interface (`Atelier.corner`) : 1 = arrondis d'origine, 0 = angles droits.
    var cornerScale: CGFloat = 1

    // MARK: Typographie
    /// Police des titres d'écran seulement (`Atelier.display`) ; les commandes gardent la police du système.
    enum TitleFace: Equatable {
        case system(Font.Weight)
        /// Système en largeur étendue (iOS 16.0).
        case expanded
        /// Police fournie par iOS 16, nom PostScript. Absente, le titre prend la police du système (jamais vide).
        case named(String)
    }
    var titleFace: TitleFace = .system(.semibold)

    // MARK: Relief et bordure
    /// Ombres portées : douces (valeurs d'origine), dures et décalées, ou aucune.
    enum ShadowKind: Equatable { case soft, hard(offset: CGFloat), none }
    var shadowKind: ShadowKind = .soft
    /// Facteur des épaisseurs de bordure de l'interface (`Atelier.border`) : 1 = d'origine.
    var borderScale: CGFloat = 1
    /// Matières floutées d'iOS (pilules, fenêtres d'avertissement). `false` : fond plein du panneau à la place.
    var usesMaterials = true
    /// Fond des panneaux (`AtelierPanel`) : plein (d'origine) ou verre flouté (plus coûteux en GPU).
    enum PanelFill: Equatable { case solid, glass }
    var panelFill: PanelFill = .solid
    /// Bord des panneaux : trait fin (d'origine), encre pleine, double filet ou néon de la couleur de lecture.
    enum PanelEdge: Equatable { case hairline, ink, glow, doubleLine }
    var panelEdge: PanelEdge = .hairline
    /// Silhouette des panneaux d'interface ; aucune incidence sur les pages et zones OCR.
    enum PanelShape: Equatable { case rounded, chamfered }
    var panelShape: PanelShape = .rounded

    // MARK: Voile
    /// Voile derrière une fenêtre au premier plan (les encres claires ou foncées viennent de la palette, `Theme`).
    var scrim: Color = .black

    /// Forme du thème en cours (lue par `Atelier`).
    static var current: AppStyle { Theme.current.style }

    /// Contour des fenêtres et des groupes de réglages.
    var edgeColor: Color {
        switch panelEdge {
        case .hairline: return Atelier.hairline
        case .ink: return Atelier.textPrimary
        case .doubleLine, .glow: return Atelier.Tint.read.opacity(0.8)
        }
    }

    /// Titre des barres de navigation : la police du thème. Lu par UIKit à la création de chaque barre.
    func applyToNavigationBars() {
        func font(_ size: CGFloat) -> UIFont {
            switch titleFace {
            case .system(let weight): return .systemFont(ofSize: size, weight: weight == .heavy ? .heavy : .bold)
            case .expanded: return .systemFont(ofSize: size, weight: .black, width: .expanded)
            case .named(let name): return UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: .bold)
            }
        }
        UINavigationBar.appearance().titleTextAttributes = [.font: font(17)]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: font(26)]
    }

    /// Police d'un titre à la taille donnée, déjà mise à l'échelle.
    func titleFont(_ size: CGFloat) -> Font {
        switch titleFace {
        case .system(let weight): return .system(size: size, weight: weight, design: .default)
        case .expanded: return .system(size: size, weight: .black, design: .default).width(.expanded)
        case .named(let name):
            guard let font = UIFont(name: name, size: size) else { return .system(size: size, weight: .bold, design: .default) }
            // Chiffres à hauteur de capitale : avec ceux d'origine de Hoefler Text, « 1 » se lisait « I ».
            let lining = [[UIFontDescriptor.FeatureKey.type: kNumberCaseType, .selector: kUpperCaseNumbersSelector]]
            return Font(UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: lining]), size: size))
        }
    }
}

/// Vide un champ de recherche. Des kana pas encore validés y restaient : le clavier japonais les remettait. Il les valide d'abord, puis le champ se vide.
@MainActor func clearSearchField(_ clear: @escaping @MainActor () -> Void) {
    UIApplication.shared.sendAction(#selector(UITextInput.unmarkText), to: nil, from: nil, for: nil)
    DispatchQueue.main.async(execute: clear)
}
