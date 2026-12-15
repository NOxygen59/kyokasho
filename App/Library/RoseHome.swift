// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

extension HomeSkin {
    static let rose = HomeSkin(
        ink: RoseHome.paper, secondary: RoseHome.paper.opacity(0.86),
        selectedFill: LinearGradient(colors: [RoseHome.paper], startPoint: .top, endPoint: .bottom),
        selectedInk: RoseHome.magenta, badge: Color(hex: 0xFFD0C2),
        panel: LinearGradient(colors: [RoseHome.indigo], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [RoseHome.violet], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [RoseHome.pink], startPoint: .leading, endPoint: .trailing),
        track: Color(hex: 0x3A2486), radius: 22, coverRadius: 2,
        commandFont: LiningFont.lining("AmericanTypewriter-Semibold", size: 14))
}

/// Couleurs et police de « Rose » : magenta, indigo, rose pâle, American Typewriter.
enum RoseHome {
    static let magenta = Color(hex: 0x9C1562)
    static let indigo = Color(hex: 0x2A1670)
    static let violet = Color(hex: 0x6B47B8)
    static let pink = Color(hex: 0xFFB7DC)
    static let paper = Color(hex: 0xFFF4FA)
    static let deep = Color(hex: 0x1E0E52)
    static func font(_ size: CGFloat, bold: Bool = true) -> Font {
        LiningFont.lining(bold ? "AmericanTypewriter-Bold" : "AmericanTypewriter", size: size)
    }
}

/// En-tête de « Rose » : l'illustration « White Papers » encadrée au centre, Reprendre posé sur son bas, la révision
/// du jour en grand à droite (paysage) ou dessous (portrait).
struct RoseHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private let skin = HomeSkin.rose
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(verbatim: "Kyōkasho\n桃色版").font(RoseHome.font(34)).foregroundStyle(skin.ink).lineSpacing(-4)
                    .fixedSize().frame(width: wide ? 218 : 200, alignment: .leading).mockupEgg("rose").accessibilityAddTraits(.isHeader)
                HomeTabs(content: content, skin: skin).fixedSize()
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 12) {
                        HomeSystem(content: content, skin: skin).fixedSize()
                        if wide { monitor }
                    }
                    if !wide { monitor }
                }
            }
            HStack(alignment: .top, spacing: wide ? 24 : 20) {
                Text(verbatim: "THE WORLD OF\nMY TEXTBOOKS").font(RoseHome.font(wide ? 15 : 19)).tracking(1.5).lineSpacing(4)
                    .foregroundStyle(skin.ink).fixedSize().frame(width: wide ? 218 : 180, alignment: .leading)
                    .padding(.top, wide ? 30 : 20).accessibilityHidden(true)
                VStack(spacing: 14) {
                    hero
                    LocalAIEnergyCard(skin: skin)
                }
                .frame(maxWidth: 800)
                if wide { review.frame(width: 220).padding(.top, 24) }
            }
            .padding(.top, wide ? 0 : 6)
            if !wide { review.padding(.top, 16) }
            toolbar.padding(.top, 14)
            if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 8)
            }
        }
        .padding(.top, max(24, top) + 4)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var monitor: some View {
        if content.monitor {
            ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                .homePanel(skin, radius: 21).frame(width: 352).transition(.opacity)
        }
    }

    /// L'illustration et le logo : décor, ils ne prennent aucun toucher. Reprendre se pose sur leur bas.
    private var hero: some View {
        let height: CGFloat = wide ? 470 : 430
        return VStack(spacing: 0) {
            Color.clear.frame(height: height).frame(maxWidth: .infinity)
                .overlay {
                    Group {
                        if let art = ThemeArt.image("rose-quentin.jpg", width: 1302) {
                            Image(uiImage: art).resizable().scaledToFill()
                        } else {
                            RoseHome.magenta
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous)).padding(16)
                    .background(RoundedRectangle(cornerRadius: Atelier.corner(34), style: .continuous).fill(RoseHome.indigo))
                    .background(RoundedRectangle(cornerRadius: Atelier.corner(34), style: .continuous).stroke(RoseHome.violet, lineWidth: Atelier.border(10)))
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    if let logo = ThemeArt.image("rose-dorohedoro.png", width: 1181) {
                        Image(uiImage: logo).resizable().scaledToFit().frame(width: wide ? 560 : 500).offset(y: -22)
                            .atelierShadow(opacity: 0.45, radius: 10, y: 10).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            resume.padding(.horizontal, 40).padding(.top, -76)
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

    @ViewBuilder private var resume: some View {
        if let first = content.resume.first {
            if resumeCollapsed {
                HStack(spacing: 4) {
                    chevron(true, String(localized: "Déplier Reprendre"), skin.badge) { fold($resumeCollapsed, false) }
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
        let covers = HStack(spacing: 0) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 40, height: 56, radius: 2).frame(width: 44, height: 56).contentShape(Rectangle())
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
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 2) {
                    Text(verbatim: String(localized: "Reprendre la lecture").uppercased()).font(RoseHome.font(13)).tracking(1.6)
                        .foregroundStyle(skin.badge).lineLimit(1).minimumScaleFactor(0.7)
                    chevron(false, String(localized: "Replier Reprendre"), skin.badge) { fold($resumeCollapsed, true) }
                }
                .frame(height: 30).padding(.vertical, -4)
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 44)).foregroundStyle(skin.ink)
                        .lineLimit(1).minimumScaleFactor(0.4)
                    Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                        .font(RoseHome.font(17, bold: false)).foregroundStyle(skin.secondary).lineLimit(1).fixedSize()
                }
                HomeSkinProgress(skin: skin, value: document.readingProgress, height: 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Tous les livres ouverts : au-delà de deux, la ligne défile.
            ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                .frame(maxWidth: 2 * 44, alignment: .trailing)
            VStack(spacing: 2) {
                pill(String(localized: "Continuer"), fill: RoseHome.pink, ink: RoseHome.deep) { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                HomeIcon(skin: skin, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
        .padding(.horizontal, 30).padding(.vertical, 14)
        .frame(height: 150).background(RoundedRectangle(cornerRadius: Atelier.corner(26), style: .continuous).fill(RoseHome.indigo))
        .atelierShadow(opacity: 0.35, radius: 15, y: 18)
    }

    private func pill(_ title: String, fill: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(RoseHome.font(14)).lineLimit(1).fixedSize()
                .padding(.horizontal, 24).frame(height: 46).foregroundStyle(ink)
                .background(fill, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(PressScale())
    }

    /// La révision du jour, sans cadre : grand chiffre en paysage, une ligne en portrait.
    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            let start = pill(String(localized: "Commencer"), fill: RoseHome.paper, ink: RoseHome.magenta, action: content.review)
            let label = Text(verbatim: HomeDock.reviewLabel(count)).font(RoseHome.font(24)).foregroundStyle(skin.ink)
            if reviewCollapsed {
                HStack(spacing: 10) {
                    chevron(true, String(localized: "Déplier la révision"), skin.ink) { fold($reviewCollapsed, false) }
                    Text(verbatim: "\(count)").font(RoseHome.font(30)).foregroundStyle(skin.ink)
                    start
                }
                .fixedSize()
            } else {
                let heading = HStack(spacing: 2) {
                    Text("Révision du jour").font(RoseHome.font(17)).foregroundStyle(skin.ink).lineLimit(1).minimumScaleFactor(0.7)
                    chevron(false, String(localized: "Replier la révision"), skin.ink) { fold($reviewCollapsed, true) }
                }
                if wide {
                    VStack(alignment: .leading, spacing: 12) {
                        heading.frame(height: 30)
                        Text(verbatim: "\(count)").font(RoseHome.font(130)).foregroundStyle(skin.ink).lineLimit(1).minimumScaleFactor(0.4)
                        label.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        start
                    }
                } else {
                    HStack(spacing: 18) {
                        heading
                        Text(verbatim: "\(count)").font(RoseHome.font(64)).foregroundStyle(skin.ink).lineLimit(1).fixedSize()
                        label.lineLimit(2).frame(maxWidth: 160, alignment: .leading)
                        Spacer(minLength: 8)
                        start
                    }
                    .padding(.leading, 200)
                }
            }
        }
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)")
            .font(RoseHome.font(19)).foregroundStyle(skin.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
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

/// Carte de « Rose » : un morceau de l'illustration en bandeau, la couverture penchée qui déborde à droite.
struct RoseCard: View {
    let document: LibraryDocument
    let image: UIImage?
    /// Rang dans sa section : choisit le morceau de l'illustration.
    let index: Int
    private let skin = HomeSkin.rose

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 116).frame(maxWidth: .infinity)
                .overlay { band }
                .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 13)).lineLimit(2).foregroundStyle(skin.ink)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
                HStack(spacing: 8) {
                    HomeSkinProgress(skin: skin, value: document.readingProgress, height: 5)
                    Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                        .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(skin.secondary)
                }
                .frame(height: 16)
            }
            .padding(.trailing, 82).padding(.top, 8)
        }
        .padding(9).frame(height: 188)
        .background(RoundedRectangle(cornerRadius: Atelier.corner(22), style: .continuous).fill(RoseHome.indigo))
        .background(RoundedRectangle(cornerRadius: Atelier.corner(22), style: .continuous).stroke(RoseHome.violet, lineWidth: Atelier.border(6)))
        .overlay(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 84, height: 112).clipped()
                        .overlay { Rectangle().strokeBorder(RoseHome.paper, lineWidth: Atelier.border(3)) }
                        .rotationEffect(.degrees(3)).atelierShadow(opacity: 0.45, radius: 8, y: 6)
                } else {
                    ProgressView().tint(skin.secondary).frame(width: 84, height: 112)
                }
            }
            .padding(.top, 66).padding(.trailing, 4).allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(12, weight: .bold)).padding(7)
                    .foregroundStyle(RoseHome.deep).background(Atelier.Tint.cloud, in: Circle()).padding(8)
            }
        }
    }

    /// Morceau de l'illustration (`background-size: 330 %` de la maquette), à gauche ou à droite selon le rang.
    private var band: some View {
        GeometryReader { geo in
            if let art = ThemeArt.image("rose-quentin.jpg", width: 1302) {
                let w = geo.size.width * 3.3, h = w * art.size.height / art.size.width
                Image(uiImage: art).resizable().frame(width: w, height: h)
                    .offset(x: (geo.size.width - w) * CGFloat(index % 3) / 2, y: (geo.size.height - h) * CGFloat(index / 3 % 3) / 2)
            } else {
                RoseHome.magenta
            }
        }
        // Le dessin déborde du cadre : il ne prend aucun toucher.
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
