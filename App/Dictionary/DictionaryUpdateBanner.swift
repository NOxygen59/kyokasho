// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import SwiftUI

/// Notification en haut de la bibliothèque, comme celle de la mise à jour de l'app : elle reste, y compris d'un
/// lancement à l'autre, jusqu'à la réponse de l'utilisateur. Une fenêtre d'alerte se perdait si les nouveautés
/// s'ouvraient au même moment (recette 1.4.0, essai 3.4).
struct DictionaryUpdateBanner: View {
    @ObservedObject private var service = DictionaryCatalogService.shared
    @EnvironmentObject private var dictionaries: DictionaryModel

    /// Lu pour être redessiné quand la palette change (voir `EnvironmentValues.themeRevision`) : sans cela, le texte
    /// gardait l'encre claire d'un thème sombre sur un thème clair (recette iPad 1.5.1, point 1.1).
    @Environment(\.themeRevision) private var themeRevision
    /// Suite lancée depuis ce bandeau : donne « 2 sur 3 », et limite le message d'échec à ces mises à jour.
    @State private var launched: [String] = []
    @State private var failed: [String] = []

    var body: some View {
        let _ = themeRevision
        // Arrive en glissant depuis le haut et pousse l'accueil vers le bas, comme la notification de mise à jour de l'app.
        VStack(spacing: 0) { content }
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: service.offeredUpdates)
            // Fin de la suite (le service enchaîne les dictionnaires sans repasser par `nil`). Une annulation n'a pas d'erreur.
            .onChange(of: service.working == nil) { finished in
                guard finished else { return }
                // Un échec déjà affiché reste jusqu'à « OK » ou un nouvel essai qui n'échoue pas.
                failed = (failed + launched).filter { service.errors[$0] != nil }
                launched = []
            }
    }

    /// Téléchargement pour la première moitié, installation pour la seconde ; le lexique fourni n'a pas de téléchargement.
    private func fraction(_ id: String, _ phase: DictionaryCatalogService.Phase) -> Double {
        switch phase {
        case .index: return 0
        case .download(let part): return part / 2
        case .importing(let part): return id == BundledLexicon.resource ? part : 0.5 + part / 2
        }
    }

    /// Un dictionnaire supprimé n'a plus d'ancienne version : son échec n'est pas montré. Lexique fourni : n'importe
    /// laquelle de ses langues compte, car changer la langue de l'app propose l'autre.
    private func isInstalled(_ id: String) -> Bool {
        if id == BundledLexicon.resource { return dictionaries.dictionaries.contains { BundledLexicon.language(forTitle: $0.title) != nil } }
        return DictionaryCatalog.entries.contains { $0.id == id && service.installed($0, in: dictionaries) != nil }
    }

    private func name(_ id: String) -> String {
        id == BundledLexicon.resource ? BundledLexicon.name : DictionaryCatalog.entries.first { $0.id == id }?.name ?? id
    }

    private func progress(_ id: String, _ phase: DictionaryCatalogService.Phase) -> some View {
        let state = DictionaryUpdateProgress(id: id, in: launched, fraction: fraction(id, phase))
        return HStack(spacing: 12) {
            Image(systemName: "character.book.closed.fill").font(Atelier.font(22)).foregroundStyle(Atelier.Tint.japanese)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(verbatim: name(id))
                    if state.count > 1 { Text("\(state.position) sur \(state.count)").foregroundStyle(Atelier.textSecondary) }
                    Spacer()
                    Text(state.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
                .font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                ProgressView(value: state.fraction).progressViewStyle(.linear).tint(Atelier.Tint.japanese)
                Group {
                    switch phase {
                    case .index: Text("Recherche de la dernière version…")
                    case .download: Text("Téléchargement")
                    case .importing: Text("Installation")
                    }
                }
                .font(.footnote).foregroundStyle(Atelier.textSecondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .atelierPanel(radius: 16)
        .padding(.horizontal, Atelier.gap).padding(.top, 8)
    }

    @ViewBuilder
    private var content: some View {
        let failed = failed.filter(isInstalled)
        if let working = service.working {
            // Après « Mettre à jour » : la notification ne disparaît pas sans rien dire pendant l'import.
            progress(working.id, working.phase)
        } else if !failed.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(Atelier.font(22)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pas mis à jour : \(failed.map(name).joined(separator: ", "))").font(Atelier.font(15, weight: .semibold))
                        .foregroundStyle(Atelier.textPrimary)
                    Text("L'ancienne version est gardée. Pour réessayer : catalogue, « Rechercher des mises à jour ».")
                        .font(.footnote).foregroundStyle(Atelier.textSecondary)
                }
                Spacer()
                Button("OK") { self.failed = [] }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .atelierPanel(radius: 16)
            .padding(.horizontal, Atelier.gap).padding(.top, 8)
        } else if !service.offeredUpdates.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "character.book.closed.fill").font(Atelier.font(22)).foregroundStyle(Atelier.Tint.japanese)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dictionnaires à mettre à jour").font(Atelier.font(15, weight: .semibold))
                        .foregroundStyle(Atelier.textPrimary)
                    Text("Une nouvelle version est disponible : \(service.offeredNames(in: dictionaries).joined(separator: ", ")).")
                        .font(.footnote).foregroundStyle(Atelier.textSecondary).lineLimit(2)
                }
                Spacer()
                Button("Ignorer") { service.dismissOfferedUpdates() }.foregroundStyle(Atelier.textSecondary)
                Button("Mettre à jour") {
                    launched = service.offeredUpdates
                    service.installOfferedUpdates(model: dictionaries)
                    if service.working == nil { launched = [] } // Tous supprimés entre-temps : rien n'est parti.
                }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .atelierPanel(radius: 16)
            .padding(.horizontal, Atelier.gap).padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
