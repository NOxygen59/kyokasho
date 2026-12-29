// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Numéro de page tapé au clavier (demande de NOxygen59 du 14/12/2026 : les boutons + et − sont trop lents).
public enum PageNumberInput {
    /// Numéro ramené dans `range`, ou `nil` si le texte n'est pas un nombre (champ vide : on garde la valeur d'avant).
    /// Les chiffres pleine largeur du clavier japonais (« １２ ») sont acceptés.
    public static func value(_ text: String, in range: ClosedRange<Int>) -> Int? {
        let digits = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        // Trop grand pour un `Int` : c'est la dernière page.
        return min(max(Int(digits) ?? range.upperBound, range.lowerBound), range.upperBound)
    }
}
