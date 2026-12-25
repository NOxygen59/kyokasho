// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Pincer le texte sans furigana l'agrandit : la police grandit et le texte revient à la ligne, donc rien à faire défiler
/// de côté. Posé derrière le texte ; le texte à furigana (vue web) a son propre zoom.
///
/// Le geste est accroché au défilement du panneau, seul à recevoir les doigts partout, et ne démarre que sur le texte.
struct TextPinch: UIViewRepresentable {
    @Binding var scale: CGFloat

    func makeUIView(context: Context) -> Area { Area() }

    func updateUIView(_ view: Area, context: Context) {
        view.scale = scale
        view.onScale = { scale = $0 }
    }

    static func dismantleUIView(_ view: Area, coordinator: ()) { view.detach() }

    /// Repère derrière chaque ligne ou paragraphe : le texte change de hauteur, on retient donc un bloc et un point dedans.
    struct Block: UIViewRepresentable {
        final class Mark: UIView {}

        func makeUIView(context: Context) -> Mark {
            let view = Mark()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: Mark, context: Context) {}
    }

    final class Area: UIView, UIGestureRecognizerDelegate {
        var scale: CGFloat = 1
        var onScale: (CGFloat) -> Void = { _ in }
        private var startScale: CGFloat = 1
        /// Bloc sous les doigts, et hauteur du point dans ce bloc (0 en haut, 1 en bas).
        private weak var block: Block.Mark?
        private var fraction: CGFloat = 0
        /// Hauteur des doigts dans la partie visible du panneau.
        private var viewport: CGFloat = 0
        private lazy var pinch: UIPinchGestureRecognizer = {
            let gesture = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
            gesture.delegate = self
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            RubyWebView.Coordinator.enclosingScrollView(of: self)?.addGestureRecognizer(pinch)
        }

        func detach() { pinch.view?.removeGestureRecognizer(pinch) }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            // Appelée aussi pour les gestes du panneau : seul le pincement est limité au texte.
            gesture !== pinch || bounds.contains(gesture.location(in: self))
        }

        /// Le défilement à deux doigts et la sélection de texte ne bloquent pas le pincement.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPinchGestureRecognizer)
        }

        @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
            guard let outer = gesture.view as? UIScrollView else { return }
            switch gesture.state {
            case .began:
                // Le panneau suit le point sous les doigts : son propre défilement s'arrête, sinon les deux se disputent.
                outer.panGestureRecognizer.isEnabled = false
                outer.panGestureRecognizer.isEnabled = true
                startScale = scale
                hold(gesture.location(in: outer), in: outer)
            case .changed:
                // Un doigt levé avant l'autre : le centre saute sur le doigt restant, on garde le dernier à deux doigts.
                // Trackpad : aucun doigt compté, le centre est le pointeur.
                guard gesture.numberOfTouches != 1 else { return }
                viewport = gesture.location(in: outer).y - outer.contentOffset.y
                let new = PanelScroll.textScale(start: startScale, pinch: gesture.scale)
                if new != scale { scale = new; onScale(new) }
                keep(outer)
            case .ended, .cancelled:
                keep(outer)
            default: break
            }
        }

        private func hold(_ point: CGPoint, in outer: UIScrollView) {
            viewport = point.y - outer.contentOffset.y
            func distance(_ mark: Block.Mark) -> CGFloat {
                let frame = mark.convert(mark.bounds, to: outer)
                return max(frame.minY - point.y, point.y - frame.maxY, 0)
            }
            block = Self.marks(in: outer).min { distance($0) < distance($1) }
            guard let block, block.bounds.height > 0 else { return }
            fraction = min(max(block.convert(point, from: outer).y / block.bounds.height, 0), 1)
        }

        private static func marks(in view: UIView) -> [Block.Mark] {
            view.subviews.flatMap { ($0 as? Block.Mark).map { [$0] } ?? marks(in: $0) }
        }

        /// Après la remise en page par SwiftUI : défile pour que le point retenu soit de nouveau sous les doigts. Refait une
        /// image plus tard : SwiftUI n'a parfois pas encore posé la nouvelle taille au premier passage.
        private func keep(_ outer: UIScrollView, again: Bool = true) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (again ? 0 : 0.016)) { [weak self, weak outer] in
                guard let self, let outer, let block = self.block, block.window != nil else { return }
                outer.superview?.layoutIfNeeded()
                let top = block.convert(CGPoint.zero, to: outer).y
                RubyWebView.Coordinator.scroll(outer, to: PanelScroll.anchored(top: top, css: self.fraction * block.bounds.height,
                                                                              zoom: 1, viewport: self.viewport))
                if again { self.keep(outer, again: false) }
            }
        }
    }
}
