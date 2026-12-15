// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

extension HomeSkin {
    private static let gold = Color(hex: 0xF5D45E)
    static let blason = HomeSkin(
        ink: Color(hex: 0xF7F1DC), secondary: Color(hex: 0xF7F1DC).opacity(0.86),
        selectedFill: LinearGradient(colors: [gold], startPoint: .top, endPoint: .bottom),
        selectedInk: Color(hex: 0x0B0A06), badge: Color(hex: 0xFF9C92),
        panel: LinearGradient(colors: [Color(hex: 0x121328)], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [gold], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [gold, Color(hex: 0xFFB067)], startPoint: .leading, endPoint: .trailing),
        track: Color(hex: 0x1D1F42), radius: 0, coverRadius: 2,
        innerLine: gold.opacity(0.42), commandFont: LiningFont.lining("Copperplate-Bold", size: 14))
}

/// Fond de « Blason » : nuit, halo bleu derrière le cœur couronné, double filet d'or au bord de l'écran.
struct BlasonBackdrop: View {
    var body: some View {
        ZStack {
            Color(hex: 0x08080A)
            RadialGradient(colors: [Color(hex: 0x344EE6).opacity(0.55), .clear], center: UnitPoint(x: 0.5, y: 0.17),
                           startRadius: 0, endRadius: 480)
            Rectangle().strokeBorder(HomeLook.blason.accent.opacity(0.85), lineWidth: Atelier.border(1)).padding(16)
            Rectangle().strokeBorder(HomeLook.blason.accent.opacity(0.4), lineWidth: Atelier.border(1)).padding(23)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// En-tête de « Blason » : onglets en colonne à gauche, cœur couronné au centre, « BIBLIOTHÈQUE » en Copperplate d'or.
struct BlasonHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.blason
    private let look = HomeLook.blason
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                logo.padding(.top, wide ? -16 : -4).padding(.leading, wide ? 0 : 200)
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: "教科書 · 紋章").font(.custom("HiraMinProN-W6", size: 14)).tracking(4.2)
                            .foregroundStyle(look.accent).padding(.leading, 10).accessibilityHidden(true)
                        HomeTabs(content: content, skin: skin, vertical: true)
                        if !wide { HomeSystem(content: content, skin: skin).padding(.top, 6) }
                    }
                    .fixedSize()
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 10) {
                        if wide { HomeSystem(content: content, skin: skin) }
                        if content.monitor {
                            ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true,
                                                 activitiesHeight: 64)
                                .homePanel(skin, radius: 0).frame(width: 350)
                                .transition(.opacity)
                        }
                    }
                }
            }
            title.padding(.top, wide ? 0 : 6)
            toolbar.padding(.top, 12)
            if wide {
                HStack(alignment: .center, spacing: 12) {
                    LocalAIEnergyCard(plain: true).frame(maxWidth: 660)
                    Spacer(minLength: 0)
                    folders
                }
                .padding(.top, 6)
            } else {
                LocalAIEnergyCard(plain: true).padding(.top, 8)
                folders.padding(.top, 8)
            }
        }
        .padding(.top, max(24, top) + 8)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var folders: some View {
        if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
            HomeFolders(content: content, skin: skin)
        }
    }

    /// Le cœur couronné : décor, il ne prend aucun toucher.
    @ViewBuilder private var logo: some View {
        if let image = ThemeArt.image("blason-blason.png", width: 760) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: 600).blendMode(.screen)
                .allowsHitTesting(false).mockupEgg("blason").accessibilityHidden(true)
        }
    }

    private var title: some View {
        Text(verbatim: String(localized: "Bibliothèque").uppercased()).font(look.display(54)).tracking(12)
            .foregroundStyle(look.accent).lineLimit(1).minimumScaleFactor(0.5)
            .modifier(HomeGlow(color: look.glow))
            .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)")
            .font(look.display(17)).foregroundStyle(skin.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
    }

    private var toolbar: some View {
        let filters = HomeFilters(content: content, skin: skin), spaces = HomeSpaces(content: content, skin: skin)
        let tools = HomeTools(content: content, skin: skin, searching: $searching)
        return ViewThatFits(in: .horizontal) {
            if wide { HStack(spacing: 6) { caption; filters; Spacer(minLength: 12); spaces; Spacer(minLength: 12); tools } }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) { caption; filters }
                HStack(spacing: 6) { spaces; Spacer(minLength: 12); tools }
            }
        }
    }
}
