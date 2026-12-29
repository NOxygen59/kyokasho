// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Formulaire aux couleurs du thème : fond `canvas`, lignes `surface` sur la page et ses sous-pages, sans dépendre
/// de l'écran qui l'ouvre. SwiftUI ne propage pas un `listRowBackground` posé hors du formulaire (recette 1.6.0) ;
/// une ligne qui garde son propre fond (`listRowBackground`) n'est pas touchée.
struct ThemedForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View { Form { Group { content }.listRowBackground(Atelier.surface).listRowInsets(AppStyle.current.rowInsets) }.groupLook() }
}

/// Liste aux couleurs du thème : même règle que `ThemedForm`.
struct ThemedList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View { List { Group { content }.listRowBackground(Atelier.surface).listRowInsets(AppStyle.current.rowInsets) }.groupLook(margin: 20) }
}

extension View {
    /// Fond et groupes du thème, pour un `Form` ou une `List` (`margin: 20`) qui ne passe pas par `ThemedForm` ou `ThemedList`.
    func groupLook(margin: CGFloat = 4) -> some View { modifier(GroupLook(margin: margin)) }
}

extension AppStyle {
    /// Groupes cernés : le texte ne touche pas le trait. Ailleurs, la marge d'iPadOS (`nil`).
    fileprivate var rowInsets: EdgeInsets? { cornerScale == 0 ? EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16) : nil }
}

/// Thèmes à angles droits : des groupes carrés et cernés, comme les fenêtres. Les autres gardent les groupes arrondis.
private struct GroupLook: ViewModifier {
    /// Marge à ajouter de chaque côté : un formulaire a déjà la sienne, pas une liste.
    let margin: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if AppStyle.current.cornerScale == 0 {
            content.listStyle(.grouped).padding(.horizontal, margin).environment(\.defaultMinListRowHeight, 52).scrollContentBackground(.hidden).background { GroupFrames(color: UIColor(AppStyle.current.edgeColor)) }.background(Atelier.canvas)
        } else { content.scrollContentBackground(.hidden).background(Atelier.canvas) }
    }
}

/// Dessine le contour de chaque groupe par-dessus la liste. SwiftUI ne dit pas quelle ligne est la première ou la dernière de son groupe :
/// la place des lignes est lue dans la liste d'UIKit qu'il crée. Liste introuvable (autre iOS) : pas de contour, rien d'autre ne change.
private struct GroupFrames: UIViewRepresentable {
    let color: UIColor

    func makeUIView(context: Context) -> Finder { Finder() }
    func updateUIView(_ view: Finder, context: Context) { view.color = color }

    final class Finder: UIView {
        var color = UIColor.clear { didSet { redraw() } }
        private let outline = CAShapeLayer()
        private weak var list: UICollectionView?
        private var watch: NSKeyValueObservation?
        private var isWaiting = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            isUserInteractionEnabled = false
            redraw()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            redraw()
        }

        /// Au prochain passage : la liste est posée, et plusieurs demandes n'en font qu'une.
        private func redraw() {
            guard !isWaiting else { return }
            isWaiting = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                isWaiting = false
                if list == nil { attach() }
                draw()
            }
        }

        private func attach() {
            var parent = superview
            while let view = parent, list == nil {
                list = Self.find(in: view)
                parent = view.superview
            }
            guard let list else { return }
            outline.fillColor = nil
            outline.zPosition = 1
            list.layer.addSublayer(outline)
            watch = list.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.redraw() } }
        }

        private static func find(in view: UIView) -> UICollectionView? {
            if let list = view as? UICollectionView { return list }
            for child in view.subviews { if let list = find(in: child) { return list } }
            return nil
        }

        private func draw() {
            guard let list else { return }
            let path = CGMutablePath(), width = Atelier.border(1)
            for section in 0..<list.numberOfSections {
                let count = list.numberOfItems(inSection: section)
                guard count > 0, let first = list.layoutAttributesForItem(at: [section, 0]), let last = list.layoutAttributesForItem(at: [section, count - 1]) else { continue }
                path.addRect(first.frame.union(last.frame).insetBy(dx: width / 2, dy: width / 2))
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            (outline.path, outline.lineWidth, outline.strokeColor) = (path, width, color.cgColor)
            CATransaction.commit()
        }
    }
}
