// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs, police et formes d'« Overdrive » : néon rose et bleu sur nuit violette, Futura penché, coins coupés.
enum Overdrive {
    static let night = Color(hex: 0x06030A)
    static let panel = Color(hex: 0x170A22)
    static let pink = Color(hex: 0xFF5FB4)
    static let cyan = Color(hex: 0x62C8FF)
    static let yellow = Color(hex: 0xFFD45C)
    static let violet = Color(hex: 0xC39BFF)
    static let paper = Color(hex: 0xFFF0FA)
    static let ink = Color(hex: 0x14041A)
    /// Couleur d'une carte selon son rang : rose, bleu, jaune, violet, saumon.
    static let cards = [pink, cyan, yellow, violet, Color(hex: 0xFF9D8A)]

    static func font(_ size: CGFloat, bold: Bool = true) -> Font {
        LiningFont.lining(bold ? "Futura-Bold" : "Futura-Medium", size: size)
    }
}

extension HomeSkin {
    static let overdrive = HomeSkin(
        ink: Overdrive.paper, secondary: Overdrive.paper.opacity(0.86),
        selectedFill: LinearGradient(colors: [Overdrive.pink], startPoint: .top, endPoint: .bottom),
        selectedInk: Overdrive.ink, badge: Color(hex: 0xFF9D8A),
        panel: LinearGradient(colors: [Overdrive.panel], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Overdrive.cyan], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Overdrive.pink, Overdrive.yellow], startPoint: .leading, endPoint: .trailing),
        track: Color(hex: 0x2A1140), radius: 0, coverRadius: 2,
        commandFont: LiningFont.lining("Futura-Medium", size: 14))
}

/// Rectangle aux coins haut gauche et bas droit coupés en biais.
struct CutCorners: Shape {
    var cut: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
        path.closeSubpath()
        return path
    }
}

private extension View {
    /// Panneau à coins coupés : un filet de 2 pt (la couleur de `edge`) autour du fond de nuit.
    func cutPanel<Edge: ShapeStyle>(_ cut: CGFloat, edge: Edge) -> some View {
        padding(2)
            .background(CutCorners(cut: cut - 1).fill(Overdrive.panel).padding(2))
            .background(CutCorners(cut: cut).fill(edge))
    }

    /// Italique de Futura, que la police n'a pas en gras : le texte est penché.
    func slanted() -> some View { transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.2, d: 1, tx: 0, ty: 0)) }
}

/// Grand texte penché à double reflet rose et bleu.
private struct GlitchText: View {
    let text: String
    let size: CGFloat
    var shift: CGFloat = 5
    var body: some View {
        let label = Text(verbatim: text).font(Overdrive.font(size))
        label.foregroundStyle(Overdrive.paper)
            .background { label.foregroundStyle(Overdrive.pink).offset(x: shift).accessibilityHidden(true) }
            .background { label.foregroundStyle(Overdrive.cyan).offset(x: -shift).accessibilityHidden(true) }
            .slanted()
    }
}

/// Fond d'« Overdrive » : nuit, pixels roses en haut, bande rose et rayures jaunes en bas.
struct OverdriveBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Overdrive.night
                Canvas { context, _ in
                    // Pixels : une grille clairsemée, toujours la même (rang × nombre premier).
                    for i in 0..<70 {
                        let x = 760 + CGFloat(i * 37 % 34) * 10, y = CGFloat(i * 53 % 13) * 10
                        context.fill(Path(CGRect(x: x, y: y, width: 9, height: 9)),
                                     with: .color(Overdrive.pink.opacity(i % 3 == 0 ? 0.7 : 0.3)))
                    }
                }
                .frame(width: 1200, height: 140)
                Rectangle().fill(Overdrive.cyan.opacity(0.75)).frame(height: 18).padding(.leading, 660).offset(y: 86)
                VStack(alignment: .leading, spacing: 10) {
                    CutCorners(cut: 0).fill(Overdrive.pink).frame(height: 22)
                        .mask(alignment: .trailing) { Rectangle().padding(.trailing, 90) }
                    Canvas { context, size in
                        for x in stride(from: 0, to: size.width, by: 34) {
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + 14, y: size.height))
                            p.addLine(to: CGPoint(x: x + 30, y: 0)); p.addLine(to: CGPoint(x: x + 16, y: 0)); p.closeSubpath()
                            context.fill(p, with: .color(Overdrive.yellow))
                        }
                    }
                    .frame(width: 340, height: 26)
                }
                .frame(width: geo.size.width).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 2)
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// En-tête d'« Overdrive » : titre néon, onglets, puis Reprendre et la révision du jour dans des panneaux à coins coupés.
struct OverdriveHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private let skin = HomeSkin.overdrive
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "電脳 // KYŌKASHO").font(Overdrive.font(14)).tracking(4.2).foregroundStyle(Overdrive.cyan)
                        .padding(.leading, 6).accessibilityHidden(true)
                    GlitchText(text: "OVERDRIVE", size: wide ? 104 : 92).lineLimit(1).fixedSize().padding(.leading, 12)
                        .mockupEgg("overdrive").accessibilityAddTraits(.isHeader)
                    HStack(spacing: 24) {
                        HomeTabs(content: content, skin: skin)
                        HomeSystem(content: content, skin: skin)
                    }
                    .fixedSize().padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                        .homePanel(skin, radius: 0).frame(width: 352).transition(.opacity)
                }
            }
            .background(alignment: .topTrailing) {
                if let two = ThemeArt.image("overdrive-deux_bleu.png", width: 292) {
                    Image(uiImage: two).resizable().scaledToFit().frame(width: wide ? 370 : 300).rotationEffect(.degrees(8))
                        .blendMode(.screen).offset(x: 70, y: wide ? 60 : 110).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            blocks.padding(.top, 14)
            toolbar.padding(.top, 14)
            LocalAIEnergyCard(plain: true).padding(.leading, 6)
                .overlay(alignment: .leading) { Rectangle().fill(Overdrive.violet).frame(width: 4).allowsHitTesting(false) }
                .frame(maxWidth: 760, alignment: .leading).padding(.top, 8)
            if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 10)
            }
        }
        .padding(.top, max(24, top))
        .padding(.bottom, 8)
    }

    private var blocks: some View {
        HStack(alignment: .bottom, spacing: wide ? 36 : 18) {
            resume
            review.frame(width: reviewCollapsed ? nil : wide ? 482 : 320)
        }
    }

    private func fold(_ value: Binding<Bool>, _ collapsed: Bool) {
        withAnimation(.easeOut(duration: 0.22)) { value.wrappedValue = collapsed }
    }

    private func chevron(_ collapsed: Bool, _ label: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(13, weight: .bold)).foregroundStyle(tint)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }

    /// Bouton principal : aplat à coins coupés.
    private func action(_ title: String, fill: Color, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(verbatim: title.uppercased()).font(Overdrive.font(15, bold: false)).lineLimit(1).fixedSize()
                .padding(.horizontal, 24).frame(height: 46).foregroundStyle(Overdrive.ink)
                .background(CutCorners(cut: 10).fill(fill)).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }

    @ViewBuilder private var resume: some View {
        if let first = content.resume.first {
            if resumeCollapsed {
                HStack(spacing: 4) {
                    chevron(true, String(localized: "Déplier Reprendre"), Overdrive.pink) { fold($resumeCollapsed, false) }
                    ResumePills(items: content.resume)
                }
                .padding(.horizontal, 8).frame(height: 62).frame(maxWidth: .infinity, alignment: .leading)
                .cutPanel(16, edge: LinearGradient(colors: [Overdrive.pink, Overdrive.cyan], startPoint: .leading, endPoint: .trailing))
            } else {
                resumeCard(first)
            }
        }
    }

    private func resumeCard(_ document: LibraryDocument) -> some View {
        let close = model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet") : String(localized: "Retirer de Reprendre")
        let covers = HStack(spacing: 0) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 37, height: 52, radius: 2).frame(width: 44, height: 52).contentShape(Rectangle())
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
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                Text(verbatim: "▶\u{FE0E} " + String(localized: "Reprendre la lecture").uppercased()).font(Overdrive.font(14)).tracking(2.5)
                    .foregroundStyle(Overdrive.pink).lineLimit(1).minimumScaleFactor(0.7)
                chevron(false, String(localized: "Replier Reprendre"), Overdrive.pink) { fold($resumeCollapsed, true) }
            }
            .frame(height: 30)
            Text(verbatim: document.title).font(.custom("HiraginoSans-W8", size: wide ? 56 : 44)).foregroundStyle(skin.ink)
                .lineLimit(1).minimumScaleFactor(0.4)
            Text(verbatim: "P. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                .font(Overdrive.font(19)).foregroundStyle(skin.secondary).slanted()
            HomeSkinProgress(skin: skin, value: document.readingProgress, height: 12).frame(maxWidth: 340)
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                action(String(localized: "Continuer"), fill: Overdrive.pink) { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                // Tous les livres ouverts : au-delà de trois, la ligne défile.
                ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                    .frame(maxWidth: 3 * 44, alignment: .leading)
                Spacer(minLength: 0)
                HomeIcon(skin: skin, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 16)
        .frame(maxWidth: 760, minHeight: 272, maxHeight: 272, alignment: .topLeading)
        .background(alignment: .topTrailing) {
            if let cyber = ThemeArt.image("overdrive-cyber.png", width: 900) {
                Image(uiImage: cyber).resizable().scaledToFit().frame(width: wide ? 330 : 230).blendMode(.screen).opacity(0.95)
                    .padding(.trailing, 10).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .clipShape(CutCorners(cut: 32))
        .cutPanel(34, edge: LinearGradient(colors: [Overdrive.pink, Overdrive.cyan], startPoint: .leading, endPoint: .trailing))
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            if reviewCollapsed {
                HStack(spacing: 10) {
                    chevron(true, String(localized: "Déplier la révision"), Overdrive.yellow) { fold($reviewCollapsed, false) }
                    GlitchText(text: "\(count)", size: 30, shift: 2)
                    action(String(localized: "Commencer"), fill: Overdrive.yellow, run: content.review)
                }
                .padding(.horizontal, 10).frame(height: 62).fixedSize()
                .cutPanel(16, edge: Overdrive.cyan.opacity(0.8))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        Text(verbatim: String(localized: "Révision du jour").uppercased()).font(Overdrive.font(20)).foregroundStyle(Overdrive.yellow)
                            .lineLimit(1).minimumScaleFactor(0.7).slanted()
                        chevron(false, String(localized: "Replier la révision"), Overdrive.yellow) { fold($reviewCollapsed, true) }
                    }
                    .frame(height: 30)
                    HStack(spacing: 20) {
                        GlitchText(text: "\(count)", size: wide ? 110 : 80, shift: 4).lineLimit(1).minimumScaleFactor(0.4)
                        Text(verbatim: HomeDock.reviewLabel(count)).font(Overdrive.font(20, bold: false)).foregroundStyle(skin.secondary)
                            .lineLimit(2).slanted()
                    }
                    Spacer(minLength: 0)
                    action(String(localized: "Commencer"), fill: Overdrive.yellow, run: content.review)
                }
                .padding(.horizontal, 28).padding(.vertical, 18)
                .frame(maxWidth: .infinity, minHeight: 252, maxHeight: 252, alignment: .topLeading)
                .cutPanel(28, edge: Overdrive.cyan.opacity(0.8))
            }
        }
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)")
            .font(Overdrive.font(22)).foregroundStyle(skin.ink).lineLimit(1).fixedSize().slanted().padding(.trailing, 12)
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
    }
}

/// Carte d'« Overdrive » : rayures de sa couleur, numéro néon, couverture penchée à droite, coins coupés.
struct OverdriveCard: View {
    let document: LibraryDocument
    let image: UIImage?
    /// Rang dans sa section : couleur et numéro.
    let index: Int
    private let skin = HomeSkin.overdrive
    private var tint: Color { Overdrive.cards[index % Overdrive.cards.count] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 158).frame(maxWidth: .infinity)
                .overlay { stripes }
                .overlay(alignment: .trailing) {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 132).rotationEffect(.degrees(3))
                            .atelierShadow(opacity: 0.5, radius: 8, y: 6).padding(.trailing, 24)
                    } else {
                        ProgressView().tint(skin.secondary).padding(.trailing, 60)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    let number = Text(verbatim: String(format: "%02d", index + 1)).font(Overdrive.font(52))
                    number.foregroundStyle(Overdrive.paper)
                        .background { number.foregroundStyle(Overdrive.night).offset(x: 3, y: 3) }
                        .slanted().padding(.leading, 14).padding(.bottom, 2).accessibilityHidden(true)
                }
                .overlay(alignment: .bottomTrailing) {
                    if document.driveFileId != nil {
                        Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(12, weight: .bold)).padding(7)
                            .foregroundStyle(Overdrive.ink).background(Atelier.Tint.cloud, in: Circle()).padding(8)
                    }
                }
                .clipped()
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: document.title).font(.custom("HiraginoSans-W6", size: 14)).lineLimit(2).foregroundStyle(skin.ink)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                HStack(spacing: 8) {
                    Capsule().fill(skin.track).frame(height: 6)
                        .overlay(alignment: .leading) {
                            GeometryReader { geo in
                                Capsule().fill(tint).frame(width: max(6, geo.size.width * document.readingProgress))
                            }
                        }
                    Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                        .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(skin.secondary)
                }
                .frame(height: 16)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .frame(height: 246)
        .clipShape(CutCorners(cut: 18))
        .cutPanel(20, edge: tint)
    }

    /// Rayures en biais de la couleur de la carte : larges et vives, puis étroites et pâles.
    private var stripes: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(tint.opacity(0.15)))
            for x in stride(from: -size.height, to: size.width + size.height, by: 30) {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + 16, y: size.height))
                p.addLine(to: CGPoint(x: x + 16 + size.height * 0.47, y: 0)); p.addLine(to: CGPoint(x: x + size.height * 0.47, y: 0))
                p.closeSubpath()
                context.fill(p, with: .color(tint.opacity(0.9)))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
