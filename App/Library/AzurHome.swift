// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

extension HomeSkin {
    private static let cyan = Color(hex: 0xA8F1FF)
    static let azur = HomeSkin(
        ink: Color(hex: 0xFFFFFF), secondary: Color(hex: 0xFFFFFF).opacity(0.86),
        selectedFill: LinearGradient(colors: [cyan], startPoint: .top, endPoint: .bottom),
        selectedInk: Color(hex: 0x0A1550), badge: Color(hex: 0xFFD0DF),
        panel: LinearGradient(colors: [Color(hex: 0x0D2178).opacity(0.93)], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [cyan.opacity(0.75)], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [cyan], startPoint: .leading, endPoint: .trailing),
        track: Color(hex: 0x19309A), radius: 22, coverRadius: 10, ring: cyan.opacity(0.16))
}

/// Ciel d'« Azur » : nuages en haut et en bas, fixes derrière la liste qui défile.
struct AzurBackdrop: View {
    /// Couleur d'un masque : seule son opacité compte.
    private static let opaque = Color(hex: 0x000000)
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color(hex: 0x1233B4)
                if let top = ThemeArt.image("azur-ciel_haut.jpg", width: 1560) {
                    Image(uiImage: top).resizable().scaledToFill().frame(width: max(geo.size.width, 1560) , height: 500).clipped()
                        .mask(LinearGradient(stops: [.init(color: Self.opaque, location: 0.6), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: geo.size.width, alignment: .leading)
                }
                if let bottom = ThemeArt.image("azur-ciel_bas.jpg", width: 1366) {
                    Image(uiImage: bottom).resizable().scaledToFill().frame(width: geo.size.width, height: 420).clipped()
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Self.opaque, location: 0.45)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }
}

/// En-tête d'« Azur » : logo au centre (paysage) ou à gauche (portrait), étoiles, puis les commandes sur un bandeau.
struct AzurHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.azur
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                VStack(alignment: wide ? .center : .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        HomeTabs(content: content, skin: skin).padding(.horizontal, 6).frame(height: 56).homePanel(skin, radius: 28)
                        HomeSystem(content: content, skin: skin).padding(.horizontal, 6).frame(height: 56).homePanel(skin, radius: 28)
                    }
                    .fixedSize().offset(x: -4).frame(maxWidth: .infinity, alignment: .leading)
                    logo.padding(.top, wide ? 0 : 40)
                }
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true,
                                         activitiesHeight: wide ? 90 : 64)
                        .homePanel(skin, radius: 21).frame(width: wide ? 352 : 340).offset(x: 4)
                        .padding(.top, wide ? 4 : 72)
                        .transition(.opacity)
                }
            }
            .background(alignment: .top) { stars }
            toolbar.padding(.top, wide ? 4 : 12)
            if wide {
                HStack(alignment: .center, spacing: 12) {
                    folders
                    Spacer(minLength: 0)
                    // Le conseil garde sa ligne : ce sont les dossiers qui défilent.
                    LocalAIEnergyCard(skin: skin).fixedSize().layoutPriority(1)
                }
                .padding(.top, 6)
            } else {
                folders.padding(.top, 14)
                LocalAIEnergyCard(skin: skin).padding(.top, 8)
            }
        }
        .padding(.top, max(24, top))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var folders: some View {
        if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
            HomeFolders(content: content, skin: skin)
        }
    }

    private var logo: some View {
        VStack(spacing: 2) {
            if let image = ThemeArt.image("azur-soulcalibur.png", width: 580) {
                Image(uiImage: image).resizable().scaledToFit().frame(width: wide ? 500 : 575)
                    .atelierShadow(opacity: 0.55, radius: 10, y: 8)
                    .mockupEgg("azur").accessibilityHidden(true)
            }
            Text(verbatim: "Azur").font(HomeLook.azur.display(42).smallCaps()).foregroundStyle(skin.ink)
                .modifier(HomeGlow(color: HomeLook.azur.glow)).padding(.top, wide ? -8 : 0)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: "青空の教科書").font(.custom("HiraMinProN-W6", size: 15)).tracking(7.5).foregroundStyle(skin.ink)
                .accessibilityHidden(true)
        }
        .frame(width: wide ? nil : 575)
    }

    /// Grandes étoiles du ciel, de part et d'autre du logo (paysage) ou sous le moniteur (portrait).
    private var stars: some View {
        let light = HomeSkin.light.opacity(0.92), cyan = Color(hex: 0x7FE3FF)
        return ZStack(alignment: .topLeading) {
            if wide {
                ForEach([CGFloat(228), width - 228 - 2 * HomeLook.margin], id: \.self) { x in
                    HomeSparkle().fill(light).frame(width: 280, height: 170).position(x: x - HomeLook.margin + 36, y: 180 - max(24, top))
                    HomeSparkle().fill(cyan).frame(width: 34, height: 34).position(x: x - HomeLook.margin + 36, y: 180 - max(24, top))
                }
            } else {
                HomeSparkle().fill(light).frame(width: 40, height: 40).position(x: 0, y: 106)
                HomeSparkle().fill(light).frame(width: 52, height: 52).position(x: 592, y: 268)
                HomeSparkle().fill(light.opacity(0.85)).frame(width: 104, height: 104).position(x: 784, y: 276)
                HomeSparkle().fill(cyan).frame(width: 24, height: 24).position(x: 784, y: 276)
            }
        }
        .frame(width: width - 2 * HomeLook.margin, height: 300, alignment: .topLeading)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)")
            .font(HomeLook.azur.display(24)).foregroundStyle(skin.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
    }

    private var toolbar: some View {
        let filters = HomeFilters(content: content, skin: skin), spaces = HomeSpaces(content: content, skin: skin)
        let tools = HomeTools(content: content, skin: skin, searching: $searching)
        return ViewThatFits(in: .horizontal) {
            if wide { HStack(spacing: 6) { caption; filters; Spacer(minLength: 12); spaces; Spacer(minLength: 12); tools } }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) { caption; filters }
                HStack(spacing: 6) { spaces; Spacer(minLength: 12); tools }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Atelier.corner(28), style: .continuous).fill(Color(hex: 0x0D2178).opacity(0.82)))
        .padding(.horizontal, -16)
    }
}
