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

/// Titres d'« Azur » : Hoefler Text italique, chiffres à hauteur de capitale (sinon « 1 » se lit « I », comme dans
/// `AppStyle.titleFont`).
enum AzurFont {
    static func hoefler(_ size: CGFloat, black: Bool = true) -> Font {
        guard let font = UIFont(name: black ? "HoeflerText-BlackItalic" : "HoeflerText-Italic", size: size) else {
            return Atelier.font(size, weight: black ? .bold : .regular).italic()
        }
        let lining = [[UIFontDescriptor.FeatureKey.type: kNumberCaseType, .selector: kUpperCaseNumbersSelector]]
        return Font(UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: lining]), size: size))
    }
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

/// Texte lumineux des titres d'« Azur ». Le halo est un double flou : l'ombre en dur est réservée aux jetons de style.
private struct AzurGlow: ViewModifier {
    func body(content: Content) -> some View {
        content.background(content.foregroundStyle(Color(hex: 0x43C7FF)).blur(radius: 7).accessibilityHidden(true))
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
            Text(verbatim: "Azur").font(AzurFont.hoefler(42).smallCaps()).foregroundStyle(skin.ink)
                .modifier(AzurGlow()).padding(.top, wide ? -8 : 0)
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
            .font(AzurFont.hoefler(24)).foregroundStyle(skin.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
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

/// Reprendre et réviser, fixés en bas de l'écran comme dans Koï ; chacun se replie en pilule.
struct AzurDock: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private let skin = HomeSkin.azur
    private var wide: Bool { width >= 1180 }
    private static let cyan = Color(hex: 0xA8F1FF)
    static let height: CGFloat = 168

    var body: some View {
        HStack(alignment: .bottom, spacing: wide ? 30 : 14) {
            resume
            review
        }
        .padding(.horizontal, wide ? 24 : -4)
    }

    private func fold(_ value: Binding<Bool>, _ collapsed: Bool) {
        withAnimation(.easeOut(duration: 0.22)) { value.wrappedValue = collapsed }
    }

    private func heading(_ text: String, _ label: String, collapsed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: text).font(AzurFont.hoefler(22)).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(14, weight: .semibold))
            }
            .foregroundStyle(Self.cyan).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }

    @ViewBuilder private var resume: some View {
        if let first = content.resume.first {
            if resumeCollapsed {
                HStack(spacing: 4) {
                    heading(String(localized: "Reprendre"), String(localized: "Déplier Reprendre"), collapsed: true) { fold($resumeCollapsed, false) }
                    ResumePills(items: content.resume).clipShape(Capsule())
                }
                .padding(.horizontal, 18).frame(height: 62).frame(maxWidth: .infinity, alignment: .leading).homePanel(skin, radius: 31)
            } else {
                resumeCard(first)
            }
        }
    }

    private func resumeCard(_ document: LibraryDocument) -> some View {
        let close = model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet") : String(localized: "Retirer de Reprendre")
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                heading(String(localized: "Reprendre la lecture"), String(localized: "Replier Reprendre"), collapsed: false) { fold($resumeCollapsed, true) }
                    .padding(.vertical, -8)
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 46)).foregroundStyle(skin.ink)
                        .lineLimit(1).minimumScaleFactor(0.4)
                    Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                        .font(AzurFont.hoefler(21, black: false)).foregroundStyle(skin.ink).lineLimit(1).fixedSize()
                }
                HomeSkinProgress(skin: skin, value: document.readingProgress, height: 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let covers = HStack(spacing: 4) {
                ForEach(content.resume.dropFirst()) { other in
                    Button { model.openDocumentId = other.id } label: {
                        ResumeCover(document: other, width: 44, height: 62, radius: 2).frame(width: 44, height: 62).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .contextMenu {
                        Button(role: .destructive) { ResumeRow.remove(other, model: model) } label: {
                            Label(model.tabs.ids.contains(other.id) ? "Fermer l'onglet" : "Retirer de Reprendre", systemImage: "xmark")
                        }
                    }
                    .accessibilityLabel(Text("Reprendre « \(other.title) »"))
                }
            }
            // Tous les livres ouverts : au-delà de trois, la ligne défile.
            if wide {
                ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                    .frame(maxWidth: 3 * 48, alignment: .trailing)
            }
            VStack(spacing: 4) {
                HomeCommand(skin: skin, title: String(localized: "Continuer"), selected: true, padding: 24) { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                HomeIcon(skin: skin, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
        .padding(.horizontal, wide ? 36 : 28).padding(.vertical, 18)
        .frame(height: Self.height).homePanel(skin, radius: 40)
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            if reviewCollapsed {
                HStack(spacing: 10) {
                    heading(String(localized: "Réviser"), String(localized: "Déplier la révision"), collapsed: true) { fold($reviewCollapsed, false) }
                    Text(verbatim: "\(count)").font(AzurFont.hoefler(28)).foregroundStyle(skin.ink)
                    start
                }
                .padding(.horizontal, 18).frame(height: 62).homePanel(skin, radius: 31).fixedSize()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    heading(String(localized: "Révision du jour"), String(localized: "Replier la révision"), collapsed: false) { fold($reviewCollapsed, true) }
                        .padding(.vertical, -8)
                    HStack(spacing: 12) {
                        Text(verbatim: "\(count)").font(AzurFont.hoefler(52)).foregroundStyle(skin.ink)
                            .modifier(AzurGlow()).lineLimit(1).fixedSize()
                        Text(verbatim: HomeDock.reviewLabel(count)).font(Atelier.font(14, weight: .medium)).foregroundStyle(skin.secondary)
                            .lineLimit(2).frame(maxWidth: 90, alignment: .leading)
                        Spacer(minLength: 4)
                        start
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 22)
                .frame(width: wide ? 388 : 322, height: Self.height).homePanel(skin, radius: 40)
            }
        }
    }

    private var start: some View {
        Button(action: content.review) {
            Text("Commencer").font(Atelier.font(14, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 20).frame(height: 46).foregroundStyle(skin.selectedInk)
                .background(skin.badge, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PressScale())
    }
}

/// Arche : grand arrondi en haut, petits angles en bas (`UnevenRoundedRectangle` n'existe qu'à partir d'iOS 17).
struct ArchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    func path(in rect: CGRect) -> Path {
        let t = min(top, rect.width / 2, rect.height / 2), b = min(bottom, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + t))
        path.addArc(center: CGPoint(x: rect.minX + t, y: rect.minY + t), radius: t, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - t, y: rect.minY + t), radius: t, startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - b))
        path.addArc(center: CGPoint(x: rect.maxX - b, y: rect.maxY - b), radius: b, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + b, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + b, y: rect.maxY - b), radius: b, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Carte d'« Azur » : la couverture dans une arche de ciel, son rang en grand chiffre italique.
struct AzurCard: View {
    let document: LibraryDocument
    let image: UIImage?
    /// Rang dans sa section, à partir de 0.
    let index: Int
    private let skin = HomeSkin.azur

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 200).frame(maxWidth: .infinity)
                .overlay { sky }
                .overlay(alignment: .bottom) {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 142).atelierShadow(opacity: 0.4, radius: 8, y: 5)
                            .padding(.bottom, 14)
                    } else {
                        ProgressView().tint(skin.secondary).padding(.bottom, 60)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text(verbatim: "\(index + 1)").font(AzurFont.hoefler(48)).foregroundStyle(skin.ink)
                        .modifier(AzurGlow()).padding(.leading, 14).padding(.bottom, -2).accessibilityHidden(true)
                }
                .clipShape(ArchShape(top: 100, bottom: 10))
                .overlay(alignment: .bottomTrailing) {
                    if document.driveFileId != nil {
                        Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(12, weight: .bold)).padding(7)
                            .foregroundStyle(skin.selectedInk).background(Atelier.Tint.cloud, in: Circle()).padding(8)
                    }
                }
            Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 15)).lineLimit(2).foregroundStyle(skin.ink)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 36, alignment: .top)
                .padding(.horizontal, 6).padding(.top, 10)
            HStack(spacing: 8) {
                HomeSkinProgress(skin: skin, value: document.readingProgress)
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(skin.secondary)
            }
            .frame(height: 16).padding(.horizontal, 6).padding(.top, 8)
        }
        .padding(10).padding(.bottom, 8)
        .background(ArchShape(top: 114, bottom: 18).fill(skin.panel))
        .overlay { ArchShape(top: 114, bottom: 18).stroke(skin.edge, lineWidth: Atelier.border(1.5)).allowsHitTesting(false) }
        .background(ArchShape(top: 114, bottom: 18).stroke(skin.ring ?? .clear, lineWidth: Atelier.border(10)))
    }

    private var sky: some View {
        GeometryReader { geo in
            if let art = ThemeArt.image("azur-ciel_haut.jpg", width: 1560) {
                let h = geo.size.height * 2.6, w = h * art.size.width / art.size.height
                Image(uiImage: art).resizable().frame(width: w, height: h)
                    .offset(x: (geo.size.width - w) * CGFloat(index % 5) * 0.18, y: (geo.size.height - h) * 0.4)
            } else {
                Color(hex: 0x1233B4)
            }
        }
        // Le dessin déborde du cadre : il ne prend aucun toucher.
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
