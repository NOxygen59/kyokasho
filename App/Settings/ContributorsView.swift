// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Qui a aidé, et à quoi. Une personne n'est ajoutée ici qu'avec son accord ; sa photo reste hors du dépôt.
struct ContributorsView: View {
    var body: some View {
        ThemedForm {
            Section("Personnes") {
                row("NOxygen59", "NO", String(localized: "Créateur de Kyōkasho. Décide, et teste chaque version sur son iPad."), Atelier.Tint.read)
            }
            Section("Intelligences artificielles") {
                row("Claude", "C", String(localized: "Anthropic. A écrit la première version. Planifie, code et vérifie."), Atelier.Tint.annotate, corner: 10)
                row("Codex", "Cx", String(localized: "OpenAI. A codé des parties de l'app et relu les étapes sensibles."), Atelier.Tint.cloud, corner: 10)
                row("GLM", "G", String(localized: "Z.ai. A relu les changements avant leur envoi."), Atelier.Tint.ai, corner: 10)
                row("DeepSeek", "D", String(localized: "A analysé les problèmes et le code."), Atelier.Tint.read, corner: 10)
                row(String(localized: "Qwen et Gemini"), "Q", String(localized: "Alibaba et Google. Ont participé, ne sont plus utilisés pour le développement."), Atelier.Tint.ai, corner: 10)
            }
            Section("Artistes") {
                Text("Liste à venir").foregroundStyle(Atelier.textSecondary)
            }
            Section {
                VStack(spacing: 6) {
                    Text(verbatim: "日本").font(Atelier.font(28, weight: .bold)).foregroundStyle(Atelier.textPrimary)
                    Text("Fait au Japon par un Français").font(.subheadline).foregroundStyle(Atelier.textSecondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Contributeurs")
    }

    /// Personne : pastille ronde. IA : pastille carrée aux coins du thème.
    private func row(_ name: String, _ initials: String, _ role: String, _ tint: Color, corner: CGFloat? = nil) -> some View {
        HStack(spacing: 13) {
            Text(verbatim: initials).font(Atelier.font(16, weight: .bold)).foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: corner.map(Atelier.corner) ?? 21))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.headline).foregroundStyle(Atelier.textPrimary)
                Text(verbatim: role).font(.subheadline).foregroundStyle(Atelier.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
