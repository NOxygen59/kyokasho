// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Réglages → Données → « Ce qui part en ligne » : ce qui reste sur l'iPad, ce qui utilise Internet et quand. Texte seulement.
/// Tout nouvel accès réseau de l'app doit avoir sa ligne ici : `test_online_usage_page` compte les fichiers qui en font.
struct OnlineUsageView: View {
    var body: some View {
        ThemedForm {
            Section("Reste sur l'iPad") {
                row("Livres, notes, dessins, cartes", icon: "books.vertical")
                row("Lecture du texte, IA et chat installés, dictionnaires", icon: "cpu")
            }
            Section("Part en ligne si tu t'en sers") {
                row("DeepL", "Le texte à traduire. Avec la traduction automatique, les définitions anglaises que tu cherches et qui n'ont pas encore de traduction.",
                    icon: "character.bubble")
                row("Prononciation en ligne", "Le mot et sa lecture, quand tu l'écoutes, en lecture automatique ou pour l'audio d'une carte.",
                    icon: "speaker.wave.2")
                row("Google Drive", "Liste et téléchargement de tes cours. Rien n'y est envoyé.", icon: "externaldrive.badge.icloud")
                row("Navigateur à côté", "Les sites que tu ouvres et ce que tu y écris.", icon: "globe")
                row("Modèles et dictionnaires", "Téléchargement seulement.", icon: "arrow.down.circle")
                row("Modèle de carte", "À l'affichage, si ton modèle charge une ressource en ligne, par exemple une image ou une police.", icon: "photo")
            }
            Section {
                row("Nouvelles versions", "Vérifiées à l'ouverture, pour l'app et les dictionnaires. Avec GitHub connecté, l'app peut aussi télécharger sa mise à jour.",
                    icon: "arrow.triangle.2.circlepath")
                row("Quota DeepL", "Demandé quand tu ouvres un livre ou ses réglages, après une traduction et quand tu l'actualises, si tu as une clé.", icon: "gauge")
            } header: {
                Text("Se fait tout seul")
            } footer: {
                Text("Rien de tes livres ne part avec ces vérifications.")
            }
            Section("Va où tu l'envoies") {
                row("Sauvegardes, exports, partages", "Vers le dossier ou l'app que tu choisis. Un dossier iCloud ou Google Drive met la copie en ligne.",
                    icon: "square.and.arrow.up")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Atelier.canvas)
        .navigationTitle("Ce qui part en ligne")
    }

    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey? = nil, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Atelier.textPrimary)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Atelier.textSecondary) }
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(Atelier.Tint.cloud)
        }
    }
}
