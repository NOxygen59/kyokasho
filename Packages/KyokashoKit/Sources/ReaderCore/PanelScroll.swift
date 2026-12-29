// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics

/// Défilement du panneau de texte autour d'une vue web qui prend toute la hauteur de son contenu.
public enum PanelScroll {
    /// Défilement qui remet le point `css` de la page à la hauteur `viewport` de la partie visible.
    /// `top` : haut de la vue web dans le contenu du panneau.
    public static func anchored(top: CGFloat, css: CGFloat, zoom: CGFloat, viewport: CGFloat) -> CGFloat {
        top + css * zoom - viewport
    }

    /// Agrandissement du texte sans furigana pendant un pincement : 1× à 3×, par pas de 5 % (le texte est remis en page à
    /// chaque pas).
    public static func textScale(start: CGFloat, pinch: CGFloat) -> CGFloat {
        min(max((start * pinch * 20).rounded() / 20, 1), 3)
    }

    /// Défilement borné au contenu ; `top` et `bottom` : marges du panneau.
    public static func clamped(_ y: CGFloat, content: CGFloat, viewport: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        min(max(y, -top), max(-top, content - viewport + bottom))
    }
}
