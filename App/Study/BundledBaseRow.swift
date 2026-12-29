// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import StudyKit
import SwiftUI

/// La base livrée avec l'app : ce qu'elle contient et le bouton pour l'installer ou la mettre à jour, comme le lexique livré. Toujours là
/// dans « Ma base » (`isFull`) ; dans la liste d'Étudier, seulement quand elle est nouvelle ou mieux vérifiée.
struct BundledBaseRow: View {
    let isFull: Bool

    @ObservedObject private var library = StudyLibrary.shared
    @State private var failure: String?

    var body: some View {
        if let state = library.bundledState, isFull || state == .new || state == .newer || failure != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Base fournie avec l'app").font(Atelier.display(isFull ? 20 : 16)).foregroundStyle(Atelier.textPrimary)
                    Spacer(minLength: 0)
                    if state == .installed { Label("Installée", systemImage: "checkmark").font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.textSecondary) }
                }
                Text(verbatim: failure ?? Self.detail(state)).font(Atelier.font(isFull ? 15 : 13)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true)
                if library.isInstalling {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Installation…").font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary) }.frame(minHeight: 44)
                } else if state != .installed {
                    Button(Self.action(state), action: install).buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).frame(minHeight: 44)
                }
            }
            .padding(isFull ? 0 : 8)
        }
    }

    private static func detail(_ state: BundledBase.State) -> String {
        switch state {
        case .new, .installed: return String(localized: "Du N5 au N1 : leçons, mots, kanjis et phrases vérifiées.")
        case .newer: return String(localized: "Une version mieux vérifiée est dans l'app. Tes choix et ton suivi restent.")
        case .partial: return String(localized: "Il manque des manuels de cette base. Les compléter ne change pas les autres.")
        }
    }

    private static func action(_ state: BundledBase.State) -> String {
        switch state {
        case .new, .installed: return String(localized: "Installer la base")
        case .newer: return String(localized: "Mettre la base à jour")
        case .partial: return String(localized: "Compléter")
        }
    }

    private func install() {
        failure = nil
        Task {
            do { try await library.installBundled() } catch { failure = String(localized: "Installation impossible : \(error.localizedDescription)") }
        }
    }
}
