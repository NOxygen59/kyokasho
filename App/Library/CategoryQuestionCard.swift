// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// « Livre, manuel ou manga ? » après chaque import (RET-039, #54). Fenêtre dessinée dans l'app, comme les confirmations de
/// la corbeille, et non une alerte d'iOS : iOS n'affiche qu'une alerte à la fois et perdait la question quand une erreur ou
/// une feuille occupait l'écran, ce qui bloquait ensuite l'ouverture des livres importés (AV-DIAG-016).
/// Posée seulement sur l'accueil (`RootView`), jamais sur le lecteur, dont les commandes clavier resteraient actives.
/// Ni le voile ni une touche ne la ferment : chaque document reçoit une réponse, « Plus tard » compris.
struct CategoryQuestionCard: View {
    @EnvironmentObject private var model: AppModel

    /// Une réponse ne vaut que pour le document affiché : une autre fenêtre de l'app a pu faire avancer la file.
    private func answer(_ document: LibraryDocument, _ action: () -> Void) {
        guard model.categoryQuestions.first?.id == document.id else { return }
        action()
    }

    private func content(_ document: LibraryDocument) -> some View {
        VStack(spacing: 12) {
            Text("Livre, manuel ou manga ?").font(.headline).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text("« \(document.title) » : la catégorie s'affiche sur l'accueil pour t'aider à te repérer. Tu pourras la changer dans « Ce document ».")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(spacing: 8) {
                ForEach(DocumentCategory.allCases, id: \.self) { category in
                    Button { answer(document) { model.answerCategory(category) } } label: { Text(category.title).frame(maxWidth: .infinity) }
                }
                Button { answer(document) { model.answerManga() } } label: { Text("Manga").frame(maxWidth: .infinity) }
                Button { answer(document) { model.answerCategory(nil) } } label: { Text("Plus tard").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered).controlSize(.large)
            .padding(.top, 4)
        }
        .padding(20)
    }

    var body: some View {
        if let document = model.categoryQuestions.first {
            ZStack {
                Atelier.scrim.opacity(0.35).ignoresSafeArea()
                // Texte très agrandi ou fenêtre basse : les quatre réponses restent atteignables en défilant.
                ViewThatFits(in: .vertical) {
                    content(document)
                    ScrollView { content(document) }
                }
                .frame(maxWidth: 340)
                .background(Atelier.material(.regularMaterial), in: RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous))
                .atelierShapeShadow(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous), opacity: 0.3, radius: 16, y: 6)
                .padding(16)
                .id(document.id)
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}

/// Lecture en cours : la question attend le retour à l'accueil ; cet avis passif le dit quelques secondes à chaque fin
/// d'import tant que la file n'est pas vide (un livre importé seul attend lui aussi la dernière réponse pour s'ouvrir).
struct CategoryQuestionNotice: View {
    @EnvironmentObject private var model: AppModel
    @State private var shown = false
    /// Une fin d'import pendant l'avis relance son délai.
    @State private var arrivals = 0

    var body: some View {
        Group {
            if shown {
                Text("Une question sur un import t'attend sur l'accueil.")
                    .font(Atelier.font(14, weight: .medium)).foregroundStyle(Atelier.textPrimary)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Atelier.material(.regularMaterial), in: Capsule())
                    .atelierShapeShadow(Capsule(), opacity: 0.3, radius: 12, y: 4)
                    .padding(.top, 12)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: model.importProgress == nil) { finished in
            guard finished, !model.categoryQuestions.isEmpty else { return }
            shown = true
            arrivals += 1
        }
        .task(id: arrivals) {
            guard arrivals > 0, (try? await Task.sleep(nanoseconds: 4_000_000_000)) != nil else { return }
            shown = false
        }
    }
}
