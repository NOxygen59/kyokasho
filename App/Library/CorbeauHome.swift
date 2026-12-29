// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices de « Corbeau » : papier, encre, rouge de timbre ; capitales larges et très grasses.
enum Corbeau {
    static var paper: Color { .day(0xE8E4DC, night: 0x141210) }
    static var ink: Color { .day(0x0E0E0E, night: 0xF1ECE6) }
    static var red: Color { .day(0xB3141B, night: 0x8F1218) }
    static var light: Color { .day(0xF8F5F1, night: 0xF1ECE6) }
    /// La nuit, l'encre devient claire : le grand bloc noir garde son fond sombre, le rouge des chiffres s'éclaircit.
    static var block: Color { .day(0x0E0E0E, night: 0x2B2623) }
    static var mark: Color { .day(0xB3141B, night: 0xFF7C78) }
    static var onInk: Color { .day(0xF8F5F1, night: 0x141210) }
    /// Largeur de la colonne fixe de gauche, en paysage.
    static let side: CGFloat = 384

    /// Capitales larges (la maquette prend Anybody étirée ; ici la police de l'app en largeur étendue).
    static func wide(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .default).width(.expanded) }
    static func sans(_ size: CGFloat) -> Font { LiningFont.lining("HelveticaNeue-Bold", size: size) }
}

extension HomeSkin {
    static var corbeau: HomeSkin { HomeSkin(
        ink: Corbeau.ink, secondary: Corbeau.ink.opacity(0.7),
        selectedFill: LinearGradient(colors: [Corbeau.ink], startPoint: .top, endPoint: .bottom),
        selectedInk: Corbeau.onInk, badge: Corbeau.mark,
        panel: LinearGradient(colors: [Corbeau.paper], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Corbeau.ink], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Corbeau.mark], startPoint: .leading, endPoint: .trailing),
        track: Color.day(0xD6D1C8, night: 0x3A332F), radius: 0, coverRadius: 0,
        commandFont: LiningFont.lining("HelveticaNeue-Bold", size: 15)) }
}

/// Image posée avec une ombre pleine décalée, de sa propre silhouette (le `drop-shadow` de la maquette).
struct StampImage: View {
    let file: String
    let width: CGFloat
    let shadow: Color
    var body: some View {
        if let image = ThemeArt.image(file, width: 460) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: width)
                .background {
                    Image(uiImage: image).renderingMode(.template).resizable().scaledToFit().frame(width: width)
                        .foregroundStyle(shadow).offset(x: 8, y: 8)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Bloc noir « 闇の世界 » et la révision du jour : colonne de gauche en paysage, haut de page en portrait.
struct CorbeauPanel: View {
    let content: HomeContent
    var big: CGFloat = 104
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: "闇の\n世界").font(.custom("HiraginoSans-W8", size: big)).lineSpacing(-big * 0.2)
                .foregroundStyle(Corbeau.light).fixedSize().accessibilityHidden(true)
            Text(verbatim: "A BLACK CROW FLIES\nHIGH UP IN THE SKY").font(Corbeau.sans(18)).lineSpacing(4)
                .foregroundStyle(Corbeau.light).fixedSize().padding(.top, 16).accessibilityHidden(true)
            HStack(spacing: 8) {
                Circle().fill(Corbeau.red).frame(width: 26, height: 26)
                Circle().fill(Corbeau.light).frame(width: 26, height: 26)
            }
            .padding(.top, 16).accessibilityHidden(true)
            if let count = content.reviewCount { review(count).padding(.top, 20) }
        }
        .padding(.horizontal, 36).padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background(Corbeau.block)
    }

    private func review(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.easeOut(duration: 0.22)) { reviewCollapsed.toggle() } } label: {
                HStack(spacing: 10) {
                    Text(verbatim: String(localized: "Révision du jour").uppercased()).font(Corbeau.sans(13)).tracking(2.6)
                    Image(systemName: reviewCollapsed ? "chevron.up" : "chevron.down").font(Atelier.font(13, weight: .bold))
                }
                .foregroundStyle(Corbeau.light).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel(reviewCollapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"))
            if !reviewCollapsed {
                Text(verbatim: "\(count) " + HomeDock.reviewLabel(count).uppercased()).font(Corbeau.wide(30)).foregroundStyle(Corbeau.light)
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            Button(action: content.review) {
                HStack(spacing: 6) { Text("Commencer").textCase(.uppercase); Image(systemName: "arrow.right") }
                    .font(Corbeau.sans(15)).foregroundStyle(Corbeau.red).padding(.horizontal, 20).frame(height: 46)
                    .background(Corbeau.light).contentShape(Rectangle())
            }
            .buttonStyle(PressScale()).padding(.top, 8)
        }
    }
}

/// Colonne fixe de gauche, en paysage : le grand timbre, le moniteur posé dessus, puis le bloc noir.
struct CorbeauSide: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let top: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            // Triple appui posé sur le timbre seul, sous le moniteur (relecture Codex de e94a686).
            StampImage(file: "corbeau-japon.png", width: Corbeau.side, shadow: .clear)
                .mockupEgg("corbeau")
                .overlay(alignment: .topLeading) { monitor.padding(.leading, 20).padding(.top, max(18, top) + 6) }
                // Le timbre rétrécissait un peu quand le clavier s'ouvrait.
                .layoutPriority(1)
            CorbeauPanel(content: content)
        }
        .frame(width: Corbeau.side).frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var monitor: some View {
        if content.monitor {
            ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                .homePanel(.corbeau, radius: 0).frame(width: 344)
                .background(Corbeau.block.offset(x: 6, y: 6)).transition(.opacity)
        }
    }
}

/// En-tête de « Corbeau » : grand titre rouge, filets noirs, commandes sur deux lignes ; en portrait, le bloc noir et le
/// timbre au-dessus (en paysage, ils sont dans la colonne fixe `CorbeauSide`).
struct CorbeauHeader: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.homeHasSide) private var hasSide
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.corbeau

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasSide {
                title.padding(.top, max(24, top) + 6)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 18) {
                        title.padding(.top, max(24, top) + 20)
                        CorbeauPanel(content: content, big: 100).frame(height: 468).padding(.leading, -HomeLook.margin)
                    }
                    .frame(maxWidth: 556)
                    StampImage(file: "corbeau-japon.png", width: 420, shadow: .clear)
                        .mockupEgg("corbeau")
                        .overlay(alignment: .topTrailing) { monitor.padding(.trailing, 36).padding(.top, max(18, top) + 6) }
                        .padding(.trailing, -HomeLook.margin)
                }
                .padding(.bottom, 12)
            }
            Rectangle().fill(Corbeau.ink).frame(height: 5).padding(.top, 14)
            HomeToolbar(content: content, skin: skin, searching: $searching) { caption }.padding(.vertical, 6)
            LocalAIEnergyCard(plain: true).padding(.horizontal, 10).background(Color.day(0xDAD5CC, night: 0x2B2623)).frame(maxWidth: 666, alignment: .leading)
                .padding(.top, 2)
            if !content.folders.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 10)
            }
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private var monitor: some View {
        if content.monitor {
            ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                .homePanel(skin, radius: 0).frame(width: 344)
                .background(Corbeau.block.offset(x: 6, y: 6)).transition(.opacity)
        }
    }

    private var title: some View {
        Text(verbatim: String(localized: "Bibliothèque").uppercased()).font(Corbeau.wide(hasSide ? 82 : 66)).foregroundStyle(Corbeau.mark)
            .lineLimit(1).minimumScaleFactor(0.4).accessibilityAddTraits(.isHeader)
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)").font(Corbeau.sans(15))
            .foregroundStyle(skin.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
    }
}

/// Les deux timbres posés à droite de la liste ; la liste leur laisse sa marge (`HomeGridRoom`).
struct CorbeauStamps: View {
    let width: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            StampImage(file: "corbeau-corbeau.png", width: width, shadow: Corbeau.block)
            StampImage(file: "corbeau-oiseau.png", width: width, shadow: Corbeau.red).padding(.top, -10)
        }
        .padding(.top, 10)
    }
}

/// Ligne de la liste de « Corbeau » : rang en grand, couverture, titre, progression, filet noir dessous.
struct CorbeauRow: View {
    let document: LibraryDocument
    let image: UIImage?
    let index: Int
    private var tint: Color { index == 0 ? Corbeau.mark : Corbeau.ink }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Text(verbatim: String(format: "%02d", index + 1)).font(Corbeau.wide(32)).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6).frame(width: 82, alignment: .leading).accessibilityHidden(true)
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 42, height: 58).atelierShadow(opacity: 0.3, radius: 3, y: 2)
                } else {
                    ProgressView().tint(Corbeau.ink).frame(width: 42, height: 58)
                }
            }
            .frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: document.title).font(.custom("HiraginoSans-W6", size: 16)).foregroundStyle(Corbeau.ink).lineLimit(2)
                if let category = document.category {
                    Text(category.title).font(Atelier.font(13, weight: .medium)).foregroundStyle(Corbeau.ink.opacity(0.75))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Rectangle().fill(Color.day(0xD6D1C8, night: 0x3A332F)).frame(width: 122, height: 8)
                    .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: max(4, 122 * document.readingProgress)) }
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Corbeau.ink).frame(minWidth: 44, alignment: .leading)
            }
            .padding(.leading, 12)
            // Place du repère « Ouvert » ou « Dans Reprendre » et du rond de sélection, en haut à droite (relecture Codex de e94a686).
            .padding(.trailing, 44)
        }
        .padding(.vertical, 8).frame(height: 74)
        .overlay(alignment: .bottom) { Rectangle().fill(Corbeau.ink).frame(height: 2) }
        .overlay(alignment: .bottomTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Corbeau.onInk).background(Atelier.Tint.cloud, in: Circle()).padding(6)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Reprendre, rouge, fixé en bas de l'écran : le titre, sa progression, et la page en très grand.
struct CorbeauDock: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false

    var body: some View {
        if let first = content.resume.first {
            if resumeCollapsed {
                HStack(spacing: 4) {
                    chevron(true)
                    ResumePills(items: content.resume)
                }
                .padding(.horizontal, 14).frame(height: 62).frame(maxWidth: .infinity, alignment: .leading).background(Corbeau.red)
            } else {
                card(first)
            }
        }
    }

    private func chevron(_ collapsed: Bool) -> some View {
        Button { withAnimation(.easeOut(duration: 0.22)) { resumeCollapsed = !collapsed } } label: {
            Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(13, weight: .bold)).foregroundStyle(Corbeau.light)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(collapsed ? String(localized: "Déplier Reprendre") : String(localized: "Replier Reprendre"))
    }

    private func card(_ document: LibraryDocument) -> some View {
        let covers = HStack(spacing: 4) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 40, height: 56, radius: 0, marksOpen: true).frame(width: 44, height: 56).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .appContextMenu {
                    Button(role: .destructive) { ResumeRow.remove(other, model: model) } label: {
                        ResumeRemoveLabel(document: other)
                    }
                }
                .accessibilityLabel(Text("Reprendre « \(other.title) »"))
            }
        }
        return HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text(verbatim: String(localized: "Reprendre la lecture").uppercased()).font(Corbeau.sans(13)).tracking(2.6)
                        .foregroundStyle(Corbeau.light).lineLimit(1).minimumScaleFactor(0.7)
                    chevron(false)
                }
                .frame(height: 30)
                Text(verbatim: document.title).font(.custom("HiraginoSans-W8", size: width >= 1180 ? 56 : 48)).foregroundStyle(Corbeau.light)
                    .lineLimit(1).minimumScaleFactor(0.4)
                Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(18, weight: .medium)).foregroundStyle(Corbeau.light)
                Rectangle().fill(Corbeau.light.opacity(0.35)).frame(height: 6)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in Rectangle().fill(Corbeau.light).frame(width: geo.size.width * document.readingProgress) }
                    }
                    .frame(maxWidth: 420)
                HStack(spacing: 16) {
                    Button { model.openDocumentId = document.id } label: {
                        HStack(spacing: 6) { Text("Continuer").textCase(.uppercase); Image(systemName: "arrow.right") }
                            .font(Corbeau.sans(15)).foregroundStyle(Corbeau.red).padding(.horizontal, 22).frame(height: 46)
                            .background(Corbeau.light).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale()).accessibilityLabel(Text("Reprendre « \(document.title) »"))
                    // Tous les livres ouverts : au-delà de trois, la ligne défile.
                    ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                        .frame(maxWidth: 3 * 48, alignment: .leading)
                    ResumeCloseButton(skin: HomeSkin.corbeau.inverted, document: document)
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: document.pageLabel(document.lastPageIndex)).font(Corbeau.wide(180)).foregroundStyle(Corbeau.light)
                .lineLimit(1).minimumScaleFactor(0.3).frame(maxWidth: 330, alignment: .trailing).accessibilityHidden(true)
        }
        .padding(.horizontal, 34).padding(.vertical, 22)
        .frame(height: width >= 1180 ? 260 : 200).background(Corbeau.red)
    }
}

private extension HomeSkin {
    /// Commandes claires sur le rouge du dock.
    var inverted: HomeSkin {
        HomeSkin(ink: Corbeau.light, secondary: Corbeau.light, selectedFill: selectedFill, selectedInk: selectedInk, badge: badge,
                 panel: panel, edge: edge, progress: progress, track: track, radius: radius, coverRadius: coverRadius)
    }
}
