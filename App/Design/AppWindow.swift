// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Fenêtre de l'app posée sur un écran (PLAN-FENETRES-APP-001, E2) : on la déplace par son en-tête, on l'agrandit par son
/// coin, on la met en plein écran. Ce qu'il y a derrière reste visible et utilisable. Même calcul que la fenêtre Texte
/// (`FloatingPanelGeometry`). Trop étroit (Split View) : elle prend toute la place.
///
/// Un seul `content()` pour toutes les formes : déplacer ou agrandir ne reconstruit pas le contenu (texte tapé gardé).
struct AppWindow<Content: View>: View {
    let title: String
    let area: CGSize
    /// Taille de la première ouverture ; ensuite, la dernière choisie.
    let initial: CGSize
    let minimum: CGSize
    /// Sous cette largeur, la fenêtre prend toute la place : flottante, elle ne laisserait rien voir derrière elle.
    let narrowBelow: CGFloat
    /// Place de la première ouverture ; `nil` : au milieu.
    let start: CGPoint?
    /// Vrai : quitte le plein écran (il faut toucher ce qu'il y a derrière).
    let leavesFull: Bool
    /// En-tête touché ou déplacé : la fenêtre passe devant l'autre.
    let onFront: () -> Void
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    /// Position et taille choisies, séparées : déplacer la fenêtre réduite par le clavier ne change pas sa taille.
    @AppStorage private var x: Double
    @AppStorage private var y: Double
    @AppStorage private var width: Double
    @AppStorage private var height: Double
    @State private var full = false
    @GestureState private var move: CGSize = .zero
    @GestureState private var resize: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `key` : préfixe des réglages où la position et la taille sont retenues.
    init(key: String, title: String, area: CGSize, initial: CGSize,
         minimum: CGSize = CGSize(width: Atelier.panelWidth, height: 320), narrowBelow: CGFloat = 720, start: CGPoint? = nil,
         leavesFull: Bool = false, onFront: @escaping () -> Void = {}, onClose: @escaping () -> Void,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.area = area
        self.initial = initial
        self.minimum = minimum
        self.narrowBelow = narrowBelow
        self.start = start
        self.leavesFull = leavesFull
        self.onFront = onFront
        self.onClose = onClose
        self.content = content
        // Négatif : jamais choisi.
        _x = AppStorage(wrappedValue: -1, "\(key).x")
        _y = AppStorage(wrappedValue: -1, "\(key).y")
        _width = AppStorage(wrappedValue: -1, "\(key).width")
        _height = AppStorage(wrappedValue: -1, "\(key).height")
    }

    var body: some View {
        let narrow = area.width < narrowBelow
        let floating = !full && !narrow
        let base = FloatingPanelGeometry.opening(origin: x < 0 ? start : CGPoint(x: x, y: y),
                                                 size: width < 0 ? nil : CGSize(width: width, height: height),
                                                 initial: initial, area: area, minimum: minimum)
        let resized = FloatingPanelGeometry.resized(base, by: resize, area: area, minimum: minimum)
        let shown = floating ? FloatingPanelGeometry.moved(resized, by: move, area: area, minimum: minimum)
            : CGRect(origin: .zero, size: area).insetBy(dx: narrow ? 0 : Atelier.gap, dy: narrow ? 0 : Atelier.gap)
        let shape = RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous)
        VStack(spacing: 0) {
            header(narrow: narrow)
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($move) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        let end = FloatingPanelGeometry.moved(base, by: value.translation, area: area, minimum: minimum)
                        store { x = end.minX; y = end.minY }
                        onFront()
                    }, including: floating ? .all : .subviews)
                .simultaneousGesture(TapGesture().onEnded(onFront))
            Divider().overlay(Atelier.hairline)
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: max(0, shown.width), height: max(0, shown.height))
        .background(Atelier.surface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)).allowsHitTesting(false))
        .atelierShapeShadow(shape, opacity: 0.35, radius: 24, y: 10)
        .overlay(alignment: .bottomTrailing) { if floating { corner(base) } }
        .offset(x: shown.minX, y: shown.minY)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.92), value: full)
        .onChange(of: leavesFull) { if $0 { full = false } }
        .transaction { if move != .zero || resize != .zero { $0.animation = nil } }
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.textPrimary).lineLimit(1)
            Spacer(minLength: 8)
            if !narrow {
                button(full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                       full ? String(localized: "Quitter le plein écran") : String(localized: "Plein écran")) { full.toggle() }
            }
            button("xmark", String(localized: "Fermer"), action: onClose)
        }
        .padding(.leading, 16).padding(.trailing, 6)
        .background(Atelier.surfaceHigh.opacity(0.6))
        .contentShape(Rectangle())
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func corner(_ base: CGRect) -> some View {
        Image(systemName: "arrow.down.right.and.arrow.up.left")
            .rotationEffect(.degrees(90))
            .font(Atelier.font(11, weight: .bold))
            .foregroundStyle(Atelier.textTertiary)
            .frame(width: 28, height: 28)
            .background(Circle().fill(Atelier.surfaceHigh))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .offset(x: 18, y: 18)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($resize) { value, state, _ in state = value.translation }
                .onEnded { value in
                    let end = FloatingPanelGeometry.resized(base, by: value.translation, area: area, minimum: minimum)
                    store { x = end.minX; y = end.minY; width = end.width; height = end.height }
                })
            .accessibilityLabel("Redimensionner la fenêtre")
    }

    /// Le rectangle enregistré est celui de l'aperçu : aucune animation ne doit le rejouer au relâchement.
    private func store(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}
