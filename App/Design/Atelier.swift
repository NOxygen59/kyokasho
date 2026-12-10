// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI
import UIKit

/// Système visuel « Atelier » : un outil de studio (graphite, panneaux flottants, grille fine),
/// une couleur par fonction pour qu'on sache toujours dans quel mode on est.
enum Atelier {
    // MARK: Couleurs

    // Lues dans le thème en cours (`Theme.current`, voir Themes.swift).
    static var canvas: Color { Theme.current.canvas }               // fond
    static var surface: Color { Theme.current.surface }             // panneaux
    static var surfaceHigh: Color { Theme.current.surfaceHigh }     // éléments posés sur un panneau
    static var hairline: Color { Theme.current.separator }
    static var textPrimary: Color { Theme.current.ink.opacity(0.96) }
    static var textSecondary: Color { Theme.current.secondaryInk }
    static var textTertiary: Color { Theme.current.tertiaryInk }
    /// Encres liées à la variante de la palette (nuit, clair, sépia) : sur une couleur de fonction, contraste, ombre.
    static var onAccentInk: Color { Theme.current.onAccent }
    static var contrastInk: Color { Theme.current.contrast }
    static var shadow: Color { Theme.current.shadowTint }
    /// Voile derrière une fenêtre, lu dans le style.
    static var scrim: Color { AppStyle.current.scrim }

    /// Une couleur par fonction.
    enum Tint {
        static var read: Color { Theme.current.read }           // lecture, navigation
        static var annotate: Color { Theme.current.annotate }   // stylo, surligneur, notes
        static var japanese: Color { Theme.current.japanese }   // japonais : texte, vocabulaire
        static var ai: Color { Theme.current.ai }               // IA, traduction
        static var cloud: Color { Theme.current.cloud }         // Drive, import
    }

    // MARK: Mesures

    // Forme : lue dans le style en cours (`AppStyle.current`, voir Styles.swift).
    /// Arrondi d'un élément d'interface : valeur d'origine (style Atelier) × `cornerScale` du style. Les dessins
    /// posés sur la page (sélection OCR, repères) n'en dépendent pas.
    static func corner(_ base: CGFloat) -> CGFloat { base * AppStyle.current.cornerScale }
    /// Même arrondi, limité à la demi-hauteur de l'élément. Obligatoire pour un calque UIKit (`layer.cornerRadius`) :
    /// contrairement à SwiftUI, UIKit ne le limite pas, et une pilule prend alors une forme de feuille pointue avec un
    /// style à formes gonflées (Wabi-Sabi, Glassmorphism ; recette 69).
    static func corner(_ base: CGFloat, height: CGFloat) -> CGFloat { min(corner(base), height / 2) }
    static var radius: CGFloat { corner(18) }
    static var smallRadius: CGFloat { corner(11) }
    /// Épaisseur d'une bordure d'interface : valeur d'origine × `borderScale` du style.
    static func border(_ base: CGFloat) -> CGFloat { base * AppStyle.current.borderScale }
    /// Matière d'iOS demandée, ou fond plein du panneau si le style n'utilise pas de flou.
    static func material(_ base: Material) -> AnyShapeStyle {
        AppStyle.current.usesMaterials ? AnyShapeStyle(base) : AnyShapeStyle(surface)
    }
    static let gap: CGFloat = 14
    /// Panneau d'étude ancré : 420 pt dans la nouvelle présentation (maquette E0), 372 sinon.
    static var panelWidth: CGFloat { NewLayout.isEnabled ? 420 : 372 }

    // MARK: Typographie

    /// Taille de texte d'iOS retenue pour l'interface (P-2, `PLAN-TEXTE-AGRANDI-001`) : celle des Réglages d'iOS,
    /// plafonnée au premier cran « Accessibilité » pour que barres et panneaux restent utilisables.
    static var textSizeCategory: UIContentSizeCategory {
        min(UIApplication.shared.preferredContentSizeCategory, .accessibilityMedium)
    }

    /// Taille d'interface `size` mise à l'échelle de la taille de texte d'iOS. À la taille par défaut (`.large`),
    /// l'échelle vaut 1 : rien ne change. Lue à la construction des vues ; un changement de taille dans iOS
    /// reconstruit l'interface (`ThemeManager.appearanceRevision`).
    static func scaled(_ size: CGFloat) -> CGFloat {
        UIFontMetrics.default.scaledValue(for: size,
                                          compatibleWith: UITraitCollection(preferredContentSizeCategory: textSizeCategory))
    }

    /// Police de l'interface : taille d'origine mise à l'échelle de la taille de texte d'iOS, famille du style
    /// (`AppStyle.fontDesign`). Le texte de la page (panneau OCR, taille choisie dans les réglages) n'en dépend pas.
    /// `design` absent : famille du style ; donné (chasse fixe, arrondie) : famille voulue, même taille suivie (P-2).
    static func font(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
        let size = scaled(size), design = design ?? AppStyle.current.fontDesign
        return .system(size: size, weight: weight, design: design)
    }
    static func display(_ size: CGFloat) -> Font {
        switch AppStyle.current.id {
        case "swiss", "brutalism": return font(size, weight: .heavy)
        case "cyberpunk", "synthwave": return font(size, weight: .bold)
        case "wabisabi", "luxury", "glass": return font(size, weight: .regular)
        default: return font(size, weight: .semibold)
        }
    }
    /// Petites étiquettes en capitales espacées, style plan d'architecte.
    static var label: Font { font(11, weight: .semibold).width(.expanded) }
    static var mono: Font { font(13, weight: .medium, design: .monospaced) }
    /// `Font.custom(_:size:)` suit déjà la taille de texte d'iOS (relative à `.body`) : rien à ajouter.
    static let jp = Font.custom("HiraginoSans-W3", size: 17)
}

// MARK: - Révision de l'apparence

private struct ThemeRevisionKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    /// Identité de la palette et du style **appliqués** (palette d'espace comprise), posée à la racine. Les couleurs
    /// d'`Atelier` sont lues dans des valeurs globales que SwiftUI ne surveille pas : un composant dont les entrées ne
    /// changent pas lit cette clé pour être redessiné quand la palette change. Vide hors racine SwiftUI (UIKit).
    var themeRevision: String {
        get { self[ThemeRevisionKey.self] }
        set { self[ThemeRevisionKey.self] = newValue }
    }
}

// MARK: - Panneau

struct AtelierPanel: ViewModifier {
    var padding: CGFloat = 0
    var radius: CGFloat = Atelier.radius
    /// Lu pour que SwiftUI redessine le panneau quand la palette change : ses entrées (marge, arrondi) restent égales,
    /// et un modificateur aux entrées inchangées n'est pas réévalué. Sans cela, la barre latérale, la recherche et le
    /// moniteur de l'accueil gardaient le fond sombre de l'espace quitté (recette iPad 1.5.0, point 2.5).
    @Environment(\.themeRevision) private var themeRevision

    func body(content: Content) -> some View {
        let _ = themeRevision
        return content
            .padding(padding)
            // Batterie / fluidité : pas de flou (invisible sous un fond presque opaque, mais recalculé
            // à chaque image quand la page défile derrière) et ombre portée par la forme seule
            // (sinon tout le contenu, textes et icônes, est redessiné à part pour la calculer).
            .background {
                let shape = StyledPanelShape(radius: radius, kind: AppStyle.current.panelShape)
                switch AppStyle.current.panelFill {
                case .solid:
                    shape.fill(Atelier.surface.opacity(0.97))
                        .atelierShadow(opacity: 0.28, radius: 16, y: 7)
                case .glass:
                    // Style Glassmorphism seulement : flou recalculé quand la page défile derrière (batterie, #20).
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(Atelier.surface.opacity(0.45)))
                        .atelierShadow(opacity: 0.28, radius: 16, y: 7)
                }
            }
            .overlay {
                let shape = StyledPanelShape(radius: radius, kind: AppStyle.current.panelShape)
                switch AppStyle.current.panelEdge {
                case .hairline: shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1))
                case .ink: shape.strokeBorder(Atelier.textPrimary, lineWidth: Atelier.border(1))
                case .doubleLine:
                    shape.strokeBorder(Atelier.Tint.read.opacity(0.8), lineWidth: Atelier.border(1))
                    shape.inset(by: 5).strokeBorder(Atelier.Tint.read.opacity(0.35), lineWidth: Atelier.border(0.5))
                case .glow: shape.strokeBorder(Atelier.Tint.read.opacity(0.8), lineWidth: Atelier.border(1))
                    .atelierGlow(Atelier.Tint.read.opacity(0.55))
                }
            }
    }
}

extension Text {
    /// Texte d'interface venu d'une variable (libellé passé à un composant) : traduit par le catalogue
    /// `Localizable.xcstrings` s'il y figure, sinon affiché tel quel. Réservé aux libellés de l'app, jamais au contenu
    /// de l'utilisateur (notes, texte des pages), qu'un passage par `LocalizedStringKey` pourrait transformer.
    init(ui key: String) { self.init(LocalizedStringKey(key)) }
}

extension View {
    /// Fenêtre d'iOS habillée par le style (#44, approche A choisie le 29/10/2026) : la feuille reste celle d'iOS
    /// (balayer pour fermer, clavier, VoiceOver, Stage Manager) ; son fond prend le fond du thème et ses coins suivent
    /// le style (arrondis d'iOS gardés pour Atelier, angles droits pour Swiss ou Brutalism). Ces deux réglages
    /// n'existent qu'à partir d'iOS 16.4 : en 16.0 à 16.3, la feuille garde l'apparence d'iOS, sans perte de fonction.
    @ViewBuilder
    func atelierSheet() -> some View {
        if #available(iOS 16.4, *) {
            presentationBackground(Atelier.canvas)
                .presentationCornerRadius(AppStyle.current.cornerScale == 1 ? nil : Atelier.radius)
        } else { self }
    }

    /// Famille du style appliquée aux styles de texte iOS (`.caption`, `.headline`…). `fontDesign` n'existe qu'à
    /// partir d'iOS 16.1 : en 16.0, ces textes gardent la famille d'iOS (les textes `Atelier.font` suivent quand même).
    @ViewBuilder
    func atelierFontDesign() -> some View {
        // Limite haute de la taille de texte d'iOS, la même que `Atelier.textSizeCategory` (P-2).
        if #available(iOS 16.1, *) {
            fontDesign(AppStyle.current.fontDesign).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } else { dynamicTypeSize(...DynamicTypeSize.accessibility1) }
    }

    /// Halo lumineux (bord néon du style Synthwave).
    func atelierGlow(_ color: Color) -> some View { shadow(color: color, radius: 8) }

    /// Ombre portée selon le style (`AppStyle.shadowKind`). Valeurs = celles d'origine pour une ombre douce ; appliquée
    /// là où l'était `.shadow`, donc au même calque (sur la forme seule pour les panneaux, voir `AtelierPanel`).
    @ViewBuilder
    func atelierShadow(opacity: Double, radius: CGFloat, y: CGFloat,
                       style: AppStyle = .current, tint: Color = Theme.current.shadowTint) -> some View {
        switch style.shadowKind {
        case .soft: shadow(color: tint.opacity(opacity), radius: radius, y: y)
        case .hard(let offset): shadow(color: tint.opacity(min(1, opacity * 2)), radius: 0, x: offset, y: offset)
        case .none: self
        }
    }

    /// Ombre d'une fenêtre ou d'une carte qui contient du texte : portée par une forme derrière le contenu. Posée sur le
    /// contenu, l'ombre franche de certains styles dédouble chaque texte (fenêtre OCR, capture du 04/11/2026).
    func atelierShapeShadow<S: Shape>(_ shape: S, opacity: Double, radius: CGFloat, y: CGFloat) -> some View {
        background { shape.fill(Atelier.surface).atelierShadow(opacity: opacity, radius: radius, y: y) }
    }

    func atelierPanel(padding: CGFloat = 0, radius: CGFloat = Atelier.radius) -> some View {
        modifier(AtelierPanel(padding: padding, radius: radius))
    }
}

/// Étiquette de section : « LECTURE », « TEXTE »…
struct AtelierLabel: View {
    let text: String
    var tint: Color = Atelier.textTertiary

    init(_ text: String, tint: Color = Atelier.textTertiary) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(ui: text).textCase(.uppercase).font(Atelier.label).tracking(1.2).foregroundStyle(tint)
    }
}

/// Bouton d'outil carré (barre d'outils verticale).
struct ToolButton: View {
    let icon: String
    let label: String
    var tint: Color = Atelier.Tint.read
    var active = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Atelier.font(19, weight: .medium))
                .frame(width: 46, height: 46)
                .foregroundStyle(active ? Atelier.onAccentInk.opacity(0.85) : Atelier.textPrimary)
                .background {
                    RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous)
                        .fill(active ? tint : Color.clear)
                }
                .overlay(alignment: .bottomTrailing) {
                    if !active {
                        Circle().fill(tint).frame(width: 5, height: 5).offset(x: -6, y: -6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Bouton rond d'une capsule (barre du haut).
struct CapsuleButton: View {
    let icon: String
    let label: String
    var active = false
    var tint: Color = Atelier.Tint.read
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(Atelier.font(17, weight: .medium))
                .frame(width: 40, height: 40)
                .foregroundStyle(active ? tint : Atelier.textPrimary)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Bouton plein, couleur de fonction.
struct AtelierButtonStyle: ButtonStyle {
    var tint: Color = Atelier.Tint.read

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Atelier.font(15, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .foregroundStyle(Atelier.onAccentInk.opacity(0.85))
            .background(tint, in: RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Fond de la bibliothèque et du dictionnaire : celui du thème en cours (`ThemeBackdrop`, quadrillé d'origine).
struct GridBackground: View {
    var body: some View {
        ThemeBackdrop(theme: Theme.current).ignoresSafeArea()
    }
}

/// Onglets en pastilles (panneau d'étude, filtres).
struct PillTabs<T: Hashable>: View {
    let items: [(T, String, String)]   // valeur, icône, titre
    @Binding var selection: T
    var tint: Color = Atelier.Tint.read

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                let (value, icon, title) = items[i]
                let on = value == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = value }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: icon).font(Atelier.font(13, weight: .semibold))
                        // Nom seulement sur l'onglet actif : jamais coupé, même dans un panneau étroit.
                        if on { Text(ui: title).font(Atelier.font(13, weight: .semibold)).lineLimit(1).fixedSize() }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .frame(maxWidth: on ? .infinity : nil)
                    .frame(minWidth: 40)
                    .foregroundStyle(on ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                    .background(on ? tint : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
            }
        }
        .padding(4)
        .background(Atelier.surfaceHigh, in: Capsule())
    }
}
