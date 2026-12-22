// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Formulaire aux couleurs du thème. Le fond gris d'iOS se cache sur la page, mais la couleur des lignes se pose sur
/// chaque ligne : écrite page par page, elle manquait dans beaucoup de sous-pages des réglages (recette 1.8.4 (137)).
struct ThemedForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { Group { content }.listRowBackground(Atelier.surface) }
            .scrollContentBackground(.hidden).background(Atelier.canvas)
    }
}

/// Liste aux couleurs du thème : même règle que `ThemedForm`.
struct ThemedList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List { Group { content }.listRowBackground(Atelier.surface) }
            .scrollContentBackground(.hidden).background(Atelier.canvas)
    }
}
