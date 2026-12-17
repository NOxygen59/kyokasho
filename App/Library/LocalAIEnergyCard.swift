// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI

/// Carte de l'accueil sur la consommation de l'IA locale (RET-018, #21) ; règle d'affichage : ``LocalAIEnergyNotice``.
struct LocalAIEnergyCard: View {
    static let acknowledgedKey = "ai.energyNoticeAcknowledged"

    /// Accueil d'un thème : sans fond (`plain`), ou sur le panneau du thème.
    var plain = false
    var skin: HomeSkin?

    @AppStorage(LocalAIEnergyCard.acknowledgedKey) private var acknowledged = false
    @ObservedObject private var center = AITaskCenter.shared
    @ObservedObject private var analysis = DocumentAnalysisService.shared
    @State private var onBattery = false

    /// Modèles MLX (lourds) ; les moteurs ONNX légers ne comptent pas.
    private var modelInstalled: Bool {
        ([ModelSpec.glmocr, .ovisocr2] + ModelSpec.duoModels + PageTranslator.models).contains { ModelStore.shared.isInstalled($0) }
            || !LocalModels.specs().isEmpty   // modèles importés (revue R2 MODLOC E3, n°2)
    }

    private var state: LocalAIEnergyNotice {
        LocalAIEnergyNotice.state(modelInstalled: modelInstalled, acknowledged: acknowledged,
                                  aiActive: !center.jobs.isEmpty || analysis.progress != nil, onBattery: onBattery)
    }

    /// Lu pour être redessiné quand la palette change (voir `EnvironmentValues.themeRevision`) : sans cela, le texte
    /// gardait l'encre claire d'un thème sombre sur un thème clair (recette iPad 1.5.1, point 1.1).
    @Environment(\.themeRevision) private var themeRevision
    var body: some View {
        let _ = themeRevision
        Group {
            switch state {
            case .hidden:
                EmptyView()
            case .general:
                // Large : une ligne discrète ; colonne étroite : le bouton passe dessous.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        message(lines: 1).fixedSize()
                        Spacer(minLength: 0)
                        dismiss
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        message(lines: nil)
                        dismiss
                    }
                    // Sur le panneau arrondi d'un thème, le texte collait au bord du haut (NOxygen59, 15/12/2026).
                    .padding(.top, skin == nil || plain ? 0 : 12)
                }
                .padding(.leading, plain ? 4 : 14).padding(.trailing, 6).padding(.vertical, skin == nil ? 4 : 0)
                .modifier(Frame(plain: plain, skin: skin))
                .transition(.opacity)
            case .activeOnBattery:
                Label("IA locale en cours sur batterie", systemImage: "bolt.batteryblock")
                    .font(Atelier.font(12, weight: .semibold)).foregroundStyle(Atelier.Tint.ai)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous))
                    .accessibilityHint("La batterie baisse vite pendant ce travail")
            }
        }
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            updateBattery()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
            updateBattery()
        }
    }

    private struct Frame: ViewModifier {
        let plain: Bool
        let skin: HomeSkin?
        func body(content: Content) -> some View {
            if plain { content } else if let skin { content.homePanel(skin, radius: skin.radius) } else {
                content.background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous))
            }
        }
    }

    private func updateBattery() {
        onBattery = UIDevice.current.batteryState == .unplugged
    }

    private func message(lines: Int?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.batteryblock").font(Atelier.font(17, weight: .semibold)).foregroundStyle(Atelier.Tint.ai)
            Text("L'IA locale chauffe l'iPad et vide vite la batterie : branche-le pour les longues analyses.")
                .font(Atelier.font(13, weight: .medium)).foregroundStyle(Atelier.textPrimary).lineLimit(lines)
        }
    }

    private var dismiss: some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { acknowledged = true } } label: {
            Text("Compris").font(Atelier.font(13, weight: .bold)).foregroundStyle(Atelier.Tint.read)
                .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}
