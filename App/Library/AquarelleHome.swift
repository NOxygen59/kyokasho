// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices d'« Aquarelle » : papier gris clair, encre verte, Baskerville.
enum Aquarelle {
    static let paper = Color(hex: 0xE3E4E0)
    static let ink = Color(hex: 0x20261F)
    static let green = Color(hex: 0x3F5E30)
    /// Couleur d'un masque : seule son opacité compte.
    static let opaque = Color(hex: 0x000000)

    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        LiningFont.lining(italic ? "Baskerville-Italic" : "Baskerville", size: size)
    }
}

extension HomeSkin {
    static let aquarelle = HomeSkin(
        ink: Aquarelle.ink, secondary: Aquarelle.ink.opacity(0.82),
        selectedFill: LinearGradient(colors: [Aquarelle.green], startPoint: .top, endPoint: .bottom),
        selectedInk: Aquarelle.paper, badge: Color(hex: 0x8E3A2A),
        panel: LinearGradient(colors: [Color(hex: 0xFFFFFF).opacity(0.55)], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Aquarelle.ink.opacity(0.18)], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Aquarelle.green], startPoint: .leading, endPoint: .trailing),
        track: Aquarelle.ink.opacity(0.14), radius: 22, coverRadius: 0,
        commandFont: Aquarelle.serif(16))
}

/// Fond d'« Aquarelle » : l'arbre à droite et le viaduc en bas, fondus dans le papier (multiplication).
struct AquarelleBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, tree = min(880, w * 0.86)
            ZStack(alignment: .topLeading) {
                Aquarelle.paper
                if let image = ThemeArt.image("aquarelle-viaduc.jpg", width: 800) {
                    Image(uiImage: image).resizable().frame(width: w, height: w * 0.37)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Aquarelle.opaque, location: 0.4)],
                                             startPoint: .top, endPoint: .bottom))
                        .blendMode(.multiply)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                if let image = ThemeArt.image("aquarelle-arbre2.jpg", width: 442) {
                    Image(uiImage: image).resizable().frame(width: tree, height: tree * 0.93)
                        .mask(RadialGradient(stops: [.init(color: Aquarelle.opaque, location: 0.66), .init(color: .clear, location: 1)],
                                             center: .center, startRadius: 0, endRadius: tree * 0.58))
                        .blendMode(.multiply)
                        .offset(x: w - tree * 0.92, y: w >= 1180 ? 40 : -10)
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// En-tête d'« Aquarelle » : sobre, tout à gauche de l'arbre ; Reprendre se lit comme une phrase.
struct AquarelleHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private let skin = HomeSkin.aquarelle
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 28) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(verbatim: "Kyōkasho").font(Aquarelle.serif(30)).foregroundStyle(Aquarelle.ink)
                    Text(verbatim: "教科書").font(.custom("HiraMinProN-W3", size: 17)).foregroundStyle(Aquarelle.ink)
                }
                .fixedSize().mockupEgg("aquarelle").accessibilityAddTraits(.isHeader)
                if wide { HomeTabs(content: content, skin: skin).fixedSize() }
                Spacer(minLength: 8)
                HomeSystem(content: content, skin: skin).fixedSize()
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                        .homePanel(skin, radius: 21).frame(width: 352).transition(.opacity)
                }
            }
            if !wide { HomeTabs(content: content, skin: skin).fixedSize().padding(.top, 12) }
            VStack(alignment: .leading, spacing: 0) {
                resume.padding(.top, wide ? 18 : 40)
                review.padding(.top, 16)
                LocalAIEnergyCard(skin: skin).frame(maxWidth: 690, alignment: .leading).padding(.top, 4)
                toolbar.padding(.top, 14)
                if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                    HomeFolders(content: content, skin: skin).padding(.top, 8)
                }
            }
            .frame(maxWidth: wide ? 722 : .infinity, alignment: .leading)
        }
        .padding(.top, max(24, top) + 12)
        .padding(.bottom, 16)
    }

    private func fold(_ value: Binding<Bool>, _ collapsed: Bool) {
        withAnimation(.easeOut(duration: 0.22)) { value.wrappedValue = collapsed }
    }

    private func chevron(_ collapsed: Bool, _ label: String) -> some View {
        Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(13, weight: .semibold))
            .frame(width: 44, height: 44).contentShape(Rectangle()).accessibilityLabel(label)
    }

    @ViewBuilder private var resume: some View {
        if let document = content.resume.first {
            VStack(alignment: .leading, spacing: 8) {
                Button { fold($resumeCollapsed, !resumeCollapsed) } label: {
                    HStack(spacing: 2) {
                        Text("Reprendre la lecture").font(Aquarelle.serif(20, italic: true))
                        chevron(resumeCollapsed, resumeCollapsed ? String(localized: "Déplier Reprendre") : String(localized: "Replier Reprendre"))
                    }
                    .foregroundStyle(Aquarelle.green).contentShape(Rectangle())
                }
                .buttonStyle(PressScale()).padding(.vertical, -8)
                if resumeCollapsed {
                    ResumePills(items: content.resume)
                } else {
                    card(document)
                }
            }
        }
    }

    private func card(_ document: LibraryDocument) -> some View {
        let close = model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet") : String(localized: "Retirer de Reprendre")
        let page = document.pageLabel(document.lastPageIndex)
        let covers = HStack(spacing: 4) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 38, height: 52, radius: 0).frame(width: 44, height: 52).contentShape(Rectangle())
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
        return VStack(alignment: .leading, spacing: 12) {
            // La maquette continue par une phrase inventée sur le livre : ici, son vrai titre.
            Text(verbatim: String(localized: "Vous reprenez à la page \(page),") + "\n" + String(localized: "dans « \(document.title) »."))
                .font(Aquarelle.serif(wide ? 40 : 38)).foregroundStyle(Aquarelle.ink).lineSpacing(4)
                .lineLimit(3).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
            HomeSkinProgress(skin: skin, value: document.readingProgress, height: 3).frame(width: 380)
            HStack(spacing: 16) {
                Button { model.openDocumentId = document.id } label: {
                    Text(verbatim: String(localized: "Continuer") + " " + document.title).font(Aquarelle.serif(16)).lineLimit(1)
                        .padding(.horizontal, 26).frame(height: 46).frame(maxWidth: 300)
                        .foregroundStyle(Aquarelle.paper).background(Aquarelle.green, in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(PressScale()).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                // Tous les livres ouverts : au-delà de trois, la ligne défile.
                ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                    .frame(maxWidth: 3 * 48, alignment: .leading)
                HomeIcon(skin: skin, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            HStack(spacing: 10) {
                Button { fold($reviewCollapsed, !reviewCollapsed) } label: {
                    chevron(reviewCollapsed, reviewCollapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"))
                        .foregroundStyle(Aquarelle.ink)
                }
                .buttonStyle(PressScale())
                Text(verbatim: reviewCollapsed ? "\(count)"
                     : String(localized: "Révision du jour") + " — \(count) " + HomeDock.reviewLabel(count))
                    .font(Aquarelle.serif(20, italic: true)).foregroundStyle(Aquarelle.ink).lineLimit(1).minimumScaleFactor(0.7)
                Button(action: content.review) {
                    Text("Commencer").font(Aquarelle.serif(16)).lineLimit(1).fixedSize().padding(.horizontal, 22).frame(height: 46)
                        .foregroundStyle(Aquarelle.ink).overlay { Capsule().strokeBorder(Aquarelle.ink.opacity(0.35), lineWidth: Atelier.border(1)) }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScale())
            }
            .padding(.leading, -10)
        }
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)").font(Aquarelle.serif(24, italic: true))
            .foregroundStyle(Aquarelle.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) { caption; HomeFilters(content: content, skin: skin) }
            HStack(spacing: 6) {
                HomeSpaces(content: content, skin: skin)
                Spacer(minLength: 12)
                HomeTools(content: content, skin: skin, searching: $searching)
            }
        }
    }
}

/// Ligne de la liste d'« Aquarelle » : couverture, titre en Mincho, catégorie en italique, fine progression verte.
struct AquarelleRow: View {
    let document: LibraryDocument
    let image: UIImage?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 42, height: 58).atelierShadow(opacity: 0.25, radius: 4, y: 2)
                } else {
                    ProgressView().tint(Aquarelle.ink).frame(width: 42, height: 58)
                }
            }
            .frame(width: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: document.title).font(.custom("HiraMinProN-W3", size: 21)).foregroundStyle(Aquarelle.ink).lineLimit(2)
                if let category = document.category {
                    Text(category.title).font(Aquarelle.serif(14, italic: true)).foregroundStyle(Aquarelle.ink.opacity(0.82))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                HomeSkinProgress(skin: .aquarelle, value: document.readingProgress, height: 2)
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Aquarelle.ink)
            }
            .frame(width: 244)
            // Place du repère « Ouvert » ou « Dans Reprendre », en haut à droite (relecture Codex de e94a686).
            .padding(.trailing, 32)
        }
        .padding(.vertical, 9).frame(minHeight: 76)
        .overlay(alignment: .top) { Rectangle().fill(Aquarelle.ink.opacity(0.2)).frame(height: 1) }
        .overlay(alignment: .bottomTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Aquarelle.paper).background(Atelier.Tint.cloud, in: Circle()).padding(4)
            }
        }
        .contentShape(Rectangle())
    }
}
