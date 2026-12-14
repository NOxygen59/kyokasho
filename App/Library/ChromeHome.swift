// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

extension HomeSkin {
    static let light = Color(hex: 0xFFFFFF)
    static let chrome = HomeSkin(
        ink: Color(hex: 0xF0F1FF), secondary: Color(hex: 0xF0F1FF).opacity(0.86),
        selectedFill: LinearGradient(stops: [.init(color: light, location: 0), .init(color: Color(hex: 0x9DB0FF), location: 0.6),
                                             .init(color: Color(hex: 0xC9ABFF), location: 1)], startPoint: .top, endPoint: .bottom),
        selectedInk: Color(hex: 0x0A0C1E), badge: Color(hex: 0xFF9BE2),
        // Le flou de la maquette (sous un fond opaque à 82-90 %) ne se voit presque pas et coûte à chaque image : sans lui, un
        // peu plus opaque.
        panel: LinearGradient(colors: [Color(hex: 0x2A3070).opacity(0.88), Color(hex: 0x10132B).opacity(0.94)],
                              startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1)),
        edge: LinearGradient(colors: [Color(hex: 0xDCCBFF).opacity(0.6), Color(hex: 0xC9ABFF).opacity(0.35)], startPoint: .top, endPoint: .center),
        progress: LinearGradient(colors: [Color(hex: 0x9DB0FF), Color(hex: 0xFF9BE2)], startPoint: .leading, endPoint: .trailing),
        track: light.opacity(0.14), radius: 22, coverRadius: 16)
}

/// Accueil de « Chrome liquide » : sphère chromée derrière le titre, la reprise et la révision à gauche (paysage) ou côte à
/// côte (portrait). Il défile avec la liste.
struct ChromeHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    /// Largeur de la fenêtre, et hauteur de l'heure.
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.chrome
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Le moniteur compte dans la hauteur du haut de page : déplié, il pousse la suite au lieu de la couvrir.
            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        HomeTabs(content: content, skin: skin).padding(.horizontal, 6).frame(height: 56).homePanel(skin, radius: 28)
                        HomeSystem(content: content, skin: skin).padding(.horizontal, 6).frame(height: 56).homePanel(skin, radius: 28)
                    }
                    .fixedSize().offset(x: -4)
                    if wide { LocalAIEnergyCard(plain: true, skin: skin).frame(maxWidth: 690).padding(.top, 8) }
                    title.padding(.top, wide ? 10 : 40)
                    // En paysage, les blocs restent à gauche : le moniteur peut descendre à côté d'eux.
                    if wide, content.full { ChromeBlocks(content: content, wide: true).padding(.top, 14) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true,
                                         activitiesHeight: wide ? 110 : 64)
                        .homePanel(skin, radius: 21).frame(width: wide ? 352 : 340).offset(x: 4)
                        .padding(.top, wide ? 4 : 72)
                        .transition(.opacity)
                }
            }
            if !wide {
                LocalAIEnergyCard(skin: skin).padding(.top, 34)
                if content.full { ChromeBlocks(content: content, wide: false).padding(.top, 14) }
            }
            toolbar.padding(.top, wide ? 10 : 22)
            if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 8)
            }
        }
        .padding(.top, max(28, top + 4))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) { decor }
    }

    /// Place de la maquette, comptée du bord de l'écran.
    private var decor: some View {
        let art = wide ? CGRect(x: 476, y: -20, width: 960, height: 795) : CGRect(x: 384, y: -10, width: 860, height: 713)
        return ZStack(alignment: .topLeading) {
            if let image = ThemeArt.image("chrome-decor.png", width: 960) {
                Image(uiImage: image).resizable().frame(width: art.width, height: art.height)
                    .mockupEgg("chrome").offset(x: width - (wide ? 1366 : 1024) + art.minX - HomeLook.margin, y: art.minY)
            }
            Group {
                Sparkle().fill(HomeSkin.light.opacity(0.9)).frame(width: 44, height: 44).offset(x: wide ? 526 : 570, y: wide ? 168 : 130)
                Sparkle().fill(HomeSkin.light.opacity(0.7)).frame(width: 18, height: 18).offset(x: wide ? 503 : 548, y: wide ? 227 : 187)
            }
            .offset(x: -HomeLook.margin).allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }

    private var title: some View {
        let name = content.space == .manga ? "AIDOKU (2)" : String(localized: "Bibliothèque")
        let file = content.space == .manga ? "chrome-titre-manga.png" : "chrome-titre-\(GlyphText<EmptyView>.language).png"
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "教科書 · 液体クローム").font(Atelier.font(13, weight: .semibold)).tracking(3.9)
                .foregroundStyle(skin.badge).padding(.leading, 4).accessibilityHidden(true)
            GlyphText(file: file, text: name, height: wide ? 149 : 172) {
                Text(verbatim: name).font(Atelier.display(64)).lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(skin.selectedFill)
            }
            // Même place sans l'image (chinois) : le moniteur déplié ne descend pas sur la suite.
            .frame(height: wide ? 149 : 172, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
        }
    }

    private var caption: some View {
        HStack(spacing: 7) {
            GlyphText(file: "anybody-documents-\(GlyphText<EmptyView>.language).png", text: String(localized: "Mes documents"), height: 18.7, template: true) {
                Text("Mes documents").font(Atelier.display(17)).lineLimit(1).fixedSize()
            }
            Capsule().frame(width: 11, height: 2.5).accessibilityHidden(true)
            GlyphNumber(value: content.count, size: 17, color: skin.ink)
        }
        .foregroundStyle(skin.ink).padding(.trailing, 8)
    }

    private var toolbar: some View {
        let filters = HomeFilters(content: content, skin: skin)
        // Blocs repliés, cette commande se pose sur l'image : elle a son fond.
        let spaces = HomeSpaces(content: content, skin: skin).homePanel(skin, radius: skin.radius)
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

/// Étoile à quatre branches creusées.
private struct Sparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = rect.width / 2, k = r * 0.14
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        return path
    }
}

/// Reprendre et réviser. Chacun se replie en pilule ; le choix est partagé avec les autres accueils.
private struct ChromeBlocks: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let wide: Bool
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private let skin = HomeSkin.chrome
    private static let cyan = Color(hex: 0x80E6F5)

    var body: some View {
        if wide {
            VStack(alignment: .leading, spacing: 10) { resume; review }.frame(width: 460, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 14) {
                resume
                review.frame(width: content.resume.isEmpty || reviewCollapsed ? nil : 368)
            }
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

    private func heading(_ text: String, _ tint: Color, _ label: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 2) {
            Text(verbatim: text).textCase(.uppercase).font(Atelier.font(12, weight: .bold)).tracking(2.4).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
            chevron(false, label, tint, action: action)
        }
        .frame(height: 22)
    }

    @ViewBuilder private var resume: some View {
        if let first = content.resume.first {
            if resumeCollapsed {
                HStack(spacing: 4) {
                    chevron(true, String(localized: "Déplier Reprendre"), Self.cyan) { fold($resumeCollapsed, false) }
                    ResumePills(items: content.resume).clipShape(Capsule())
                }
                .padding(.horizontal, 8).frame(height: 62).frame(maxWidth: .infinity, alignment: .leading).homePanel(skin, radius: 31)
            } else {
                resumeCard(first)
            }
        }
    }

    private func resumeCard(_ document: LibraryDocument) -> some View {
        let close = model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet") : String(localized: "Retirer de Reprendre")
        return VStack(alignment: .leading, spacing: 8) {
            heading(String(localized: "Reprendre la lecture"), Self.cyan, String(localized: "Replier Reprendre")) { fold($resumeCollapsed, true) }
            Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 40)).foregroundStyle(skin.ink).lineLimit(1).minimumScaleFactor(0.5)
                .frame(height: 48, alignment: .leading)
            Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                .font(Atelier.font(14, weight: .medium).monospacedDigit()).foregroundStyle(skin.secondary)
            HomeSkinProgress(skin: skin, value: document.readingProgress, height: 8)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                HomeCommand(skin: skin, title: String(localized: "Continuer"), selected: true, padding: 24) { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                HomeIcon(skin: skin, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
                Spacer(minLength: 0)
                ForEach(content.resume.dropFirst().prefix(3)) { other in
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
        }
        .padding(.horizontal, 26).padding(.vertical, 18)
        .frame(height: wide ? 224 : 232).homePanel(skin, radius: 30)
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            if wide || reviewCollapsed {
                HStack(spacing: 10) {
                    chevron(reviewCollapsed, reviewCollapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"), skin.ink) {
                        fold($reviewCollapsed, !reviewCollapsed)
                    }
                    GlyphNumber(value: count, size: 30, color: skin.ink)
                    Text(verbatim: HomeDock.reviewLabel(count)).font(Atelier.font(14, weight: .semibold)).foregroundStyle(skin.secondary)
                        .lineLimit(1).fixedSize()
                    if !reviewCollapsed { Spacer(minLength: 8) }
                    start
                }
                .padding(.horizontal, 8).frame(height: 62).homePanel(skin, radius: 31)
                .fixedSize(horizontal: reviewCollapsed, vertical: false)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    heading(String(localized: "Révision du jour"), skin.badge, String(localized: "Replier la révision")) { fold($reviewCollapsed, true) }
                    GlyphNumber(value: count, size: 60, color: skin.ink)
                    Text(verbatim: HomeDock.reviewLabel(count)).font(Atelier.font(14, weight: .medium)).foregroundStyle(skin.secondary)
                    Spacer(minLength: 0)
                    start
                }
                .padding(.horizontal, 26).padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 232).homePanel(skin, radius: 30)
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

/// Carte d'un document : sa couverture posée sur un morceau de l'image du thème.
struct ChromeCard: View {
    let document: LibraryDocument
    let image: UIImage?
    private let skin = HomeSkin.chrome
    /// Morceaux de la maquette, en part de l'image.
    private static let crops: [UnitPoint] = [UnitPoint(x: 0.08, y: 0.12), UnitPoint(x: 0.62, y: 0.08), UnitPoint(x: 0.4, y: 0.5),
                                             UnitPoint(x: 0.9, y: 0.6), UnitPoint(x: 0.12, y: 0.88)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 164).frame(maxWidth: .infinity)
                .overlay { art }
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().frame(height: 142).atelierShadow(opacity: 0.4, radius: 8, y: 5)
                    } else {
                        ProgressView().tint(skin.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: skin.coverRadius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: skin.coverRadius, style: .continuous).strokeBorder(HomeSkin.light.opacity(0.25)) }
                .overlay(alignment: .bottomTrailing) {
                    if document.driveFileId != nil {
                        Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(12, weight: .bold)).padding(7)
                            .foregroundStyle(skin.selectedInk).background(Atelier.Tint.cloud, in: Circle()).padding(8)
                    }
                }
            Text(verbatim: document.title).font(Atelier.font(14, weight: .bold)).lineLimit(2).foregroundStyle(skin.ink)
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                .padding(.horizontal, 2).padding(.top, 8).padding(.bottom, 4)
            HStack(spacing: 8) {
                HomeSkinProgress(skin: skin, value: document.readingProgress)
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(skin.secondary)
            }
            .frame(height: 16)
        }
        .padding(9).padding(.bottom, 4).homePanel(skin, radius: 24)
    }

    private var art: some View {
        GeometryReader { geo in
            if let art = ThemeArt.image("chrome-chrome.jpg", width: 740) {
                let w = geo.size.width * 3.2, h = w * art.size.height / art.size.width
                // Toujours le même morceau pour un même livre, quel que soit l'ordre de la liste.
                let crop = Self.crops[document.id.utf8.reduce(0) { $0 &+ Int($1) } % Self.crops.count]
                Image(uiImage: art).resizable().frame(width: w, height: h)
                    .offset(x: (geo.size.width - w) * crop.x, y: (geo.size.height - h) * crop.y)
            }
        }
        // Le cadre coupe le dessin, pas les touchers : l'image, bien plus grande, prenait ceux des commandes au-dessus.
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
