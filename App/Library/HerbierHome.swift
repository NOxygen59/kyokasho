// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices d'« Herbier » : papier moucheté, bleu de planche, encre marine, vert de tige ; Rockwell.
enum Herbier {
    static let paper = Color(hex: 0xF2F1EA)
    static let plate = Color(hex: 0xFFFFFF)
    static let blue = Color(hex: 0x1450B0)
    static let navy = Color(hex: 0x13203A)
    static let green = Color(hex: 0x2B6A24)
    static let red = Color(hex: 0xB4231B)
    /// Planches posées au-dessus des couvertures, tour à tour.
    static let plates = ["herbier-pomme.png", "herbier-saule.png", "herbier-fleurs.png", "herbier-iris.png", "herbier-feuille.png"]

    static func rockwell(_ size: CGFloat) -> Font { LiningFont.lining("Rockwell-Bold", size: size) }
}

extension HomeSkin {
    static let herbier = HomeSkin(
        ink: Herbier.navy, secondary: Herbier.navy.opacity(0.8),
        selectedFill: LinearGradient(colors: [Herbier.blue], startPoint: .top, endPoint: .bottom),
        selectedInk: Herbier.plate, badge: Herbier.red,
        panel: LinearGradient(colors: [Herbier.plate], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Herbier.navy], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Herbier.green], startPoint: .leading, endPoint: .trailing),
        track: Color(hex: 0xE4E6DA), radius: 4, coverRadius: 0)
}

/// Planche posée, avec son ombre bleutée ; rien si l'image manque.
private struct HerbierPrint: View {
    let file: String
    let width: CGFloat
    var body: some View {
        StampImage(file: file, width: width, shadow: .clear).atelierShadow(opacity: 0.22, radius: 7, y: 8, tint: Color(hex: 0x0E2540))
    }
}

/// Encadré blanc bordé de marine, avec un bloc de couleur décalé derrière (Reprendre en bleu, révision en rouge).
private extension View {
    func herbierBox(_ color: Color) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Herbier.plate)
            .overlay { Rectangle().strokeBorder(Herbier.navy, lineWidth: Atelier.border(2)) }
            .background { color.offset(x: 9, y: 9) }
    }
}

/// Fond d'« Herbier » : papier moucheté de petits points.
struct HerbierBackdrop: View {
    var body: some View {
        Herbier.paper
            .overlay {
                Canvas { context, size in
                    // Points fixes (suite pseudo-aléatoire déterministe) : le fond ne change pas d'un dessin à l'autre.
                    var seed: UInt64 = 7
                    for _ in 0..<Int(size.width * size.height / 2600) {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let x = CGFloat(seed >> 40 & 0xFFFF) / 65535 * size.width
                        let y = CGFloat(seed >> 20 & 0xFFFF) / 65535 * size.height
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(Herbier.navy.opacity(0.12)))
                    }
                }
            }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Titre « HERBIER » à relief : une copie marine décalée, une blanche, le bleu par-dessus.
private struct HerbierTitle: View {
    let size: CGFloat
    var body: some View {
        let text = Text(verbatim: "HERBIER").font(Herbier.rockwell(size)).tracking(size * 0.06)
        ZStack(alignment: .topLeading) {
            ForEach(4..<8) { step in text.foregroundStyle(Herbier.navy).offset(x: CGFloat(step), y: CGFloat(step)) }
            text.foregroundStyle(Herbier.plate).offset(x: 3, y: 3)
            text.foregroundStyle(Herbier.blue)
        }
        .fixedSize().accessibilityAddTraits(.isHeader)
    }
}

/// En-tête d'« Herbier » : titre en relief, sous-titre japonais, commandes sur trois lignes.
struct HerbierHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.herbier
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                if wide {
                    HerbierTitle(size: 64).mockupEgg("herbier")
                    subtitle.padding(.leading, 100)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HerbierTitle(size: 64).mockupEgg("herbier")
                        HStack(alignment: .firstTextBaseline, spacing: 20) { subtitle }
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 10) {
                    if content.monitor {
                        ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                            .homePanel(skin, radius: 0).background(Herbier.blue.offset(x: 5, y: 5)).frame(width: 352).transition(.opacity)
                    }
                    if !wide { HerbierPrint(file: "herbier-planche.png", width: 290).rotationEffect(.degrees(4)) }
                }
            }
            .padding(.top, max(24, top) + 18)
            HStack(spacing: 14) {
                HomeTabs(content: content, skin: skin).fixedSize()
                HomeSystem(content: content, skin: skin).fixedSize()
                if wide { energy }
            }
            .padding(.top, wide ? 10 : 0)
            if !wide { energy.padding(.top, 10) }
            if wide {
                HStack(spacing: 6) {
                    caption; HomeFilters(content: content, skin: skin)
                    Spacer(minLength: 12)
                    HomeSpaces(content: content, skin: skin).fixedSize()
                    Spacer(minLength: 12)
                    HomeTools(content: content, skin: skin, searching: $searching)
                }
                .padding(.top, 8)
            } else {
                HStack(spacing: 6) { caption; HomeFilters(content: content, skin: skin) }.padding(.top, 10)
                HStack(spacing: 6) {
                    HomeSpaces(content: content, skin: skin)
                    Spacer(minLength: 12)
                    HomeTools(content: content, skin: skin, searching: $searching)
                }
            }
            if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 8)
            }
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder private var subtitle: some View {
        Text(verbatim: "植物図鑑").font(.custom("HiraginoSans-W8", size: 34)).foregroundStyle(Herbier.blue).accessibilityHidden(true)
        Text("Chaque manuel est une planche de la collection").font(Atelier.font(14, weight: .medium))
            .foregroundStyle(Herbier.navy.opacity(0.82)).lineLimit(2)
    }

    private var energy: some View {
        LocalAIEnergyCard(plain: true).padding(.horizontal, 8)
            .overlay { Rectangle().strokeBorder(Herbier.navy, style: StrokeStyle(lineWidth: Atelier.border(1), dash: [3, 3])) }
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)").font(Herbier.rockwell(20))
            .foregroundStyle(Herbier.navy).lineLimit(1).fixedSize().padding(.trailing, 8)
    }
}

/// Carte d'« Herbier » : une planche, la couverture penchée dessus, puis l'étiquette (numéro, catégorie, titre, progression).
struct HerbierCard: View {
    let document: LibraryDocument
    let image: UIImage?
    let index: Int

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .bottomTrailing) {
                    HerbierPrint(file: Herbier.plates[index % Herbier.plates.count], width: geo.size.width * 0.86)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    Group {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else {
                            ProgressView().tint(Herbier.navy)
                        }
                    }
                    .frame(width: geo.size.width * 0.34, height: geo.size.width * 0.46)
                    .atelierShadow(opacity: 0.3, radius: 6, y: 4)
                    .rotationEffect(.degrees(3)).offset(x: 4, y: 18)
                }
            }
            .frame(height: 250)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "No. " + String(format: "%02d", index + 1) + (document.category.map { " — " + $0.title } ?? ""))
                    .font(Herbier.rockwell(11)).foregroundStyle(Herbier.navy).lineLimit(1)
                Text(verbatim: document.title).font(.custom("HiraginoSans-W6", size: 13)).foregroundStyle(Herbier.navy).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
                HStack(spacing: 8) {
                    HomeSkinProgress(skin: .herbier, value: document.readingProgress, height: 3)
                    Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                        .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Herbier.navy).fixedSize()
                }
            }
            .padding(10).background(Herbier.plate)
            .overlay { Rectangle().strokeBorder(Herbier.navy, lineWidth: Atelier.border(1)) }
        }
        .padding(14).background(Herbier.plate)
        // Une seule ombre, celle de la planche : sans regroupement, chaque texte portait la sienne.
        .compositingGroup().atelierShadow(opacity: 0.08, radius: 4, y: 2)
        .overlay(alignment: .topTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Herbier.plate).background(Atelier.Tint.cloud, in: Circle()).padding(8)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Reprendre (bloc bleu) et révision (bloc rouge, planche posée) fixés en bas.
struct HerbierDock: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    static let height: CGFloat = 200

    var body: some View {
        HStack(alignment: .bottom, spacing: 22) {
            if let document = content.resume.first { resume(document) } else { Spacer(minLength: 0) }
            review.frame(width: width >= 1180 ? 420 : 300)
        }
        .frame(height: Self.height, alignment: .bottom).padding(.trailing, 9).padding(.bottom, 9)
    }

    private func fold(_ title: String, color: Color, collapsed: Binding<Bool>, label: String) -> some View {
        Button { withAnimation(.easeOut(duration: 0.22)) { collapsed.wrappedValue.toggle() } } label: {
            HStack(spacing: 10) {
                Text(verbatim: title).font(Herbier.rockwell(21)).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: collapsed.wrappedValue ? "chevron.up" : "chevron.down").font(Atelier.font(12, weight: .bold))
            }
            .foregroundStyle(color).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }

    private func button(_ title: LocalizedStringKey, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Herbier.plate).lineLimit(1).fixedSize()
                .padding(.horizontal, 22).frame(height: 46).background(fill, in: RoundedRectangle(cornerRadius: Atelier.corner(4)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }

    private func resume(_ document: LibraryDocument) -> some View {
        let close = model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet") : String(localized: "Retirer de Reprendre")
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
        return VStack(alignment: .leading, spacing: 8) {
            fold(String(localized: "Reprendre la lecture"), color: Herbier.blue, collapsed: $resumeCollapsed,
                 label: resumeCollapsed ? String(localized: "Déplier Reprendre") : String(localized: "Replier Reprendre"))
                .padding(.bottom, -6)
            if resumeCollapsed {
                ResumePills(items: content.resume)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(verbatim: document.title).font(.custom("HiraginoSans-W7", size: 44)).foregroundStyle(Herbier.navy).lineLimit(1).minimumScaleFactor(0.5)
                    Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                        .font(Atelier.font(16, weight: .semibold)).foregroundStyle(Herbier.navy.opacity(0.8)).fixedSize()
                }
                HomeSkinProgress(skin: HomeSkin(ink: Herbier.navy, secondary: Herbier.navy, selectedFill: HomeSkin.herbier.selectedFill,
                                                selectedInk: Herbier.plate, badge: Herbier.red, panel: HomeSkin.herbier.panel,
                                                edge: HomeSkin.herbier.edge,
                                                progress: LinearGradient(colors: [Herbier.blue], startPoint: .leading, endPoint: .trailing),
                                                track: Color(hex: 0xE4E6DA), radius: 4, coverRadius: 0),
                                 value: document.readingProgress, height: 8)
                Spacer(minLength: 4)
                HStack(spacing: 10) {
                    button("Continuer", fill: Herbier.blue) { model.openDocumentId = document.id }
                        .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                    Spacer(minLength: 4)
                    // Tous les livres ouverts : au-delà de trois, la ligne défile.
                    ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                        .frame(maxWidth: 3 * 48, alignment: .trailing)
                    HomeIcon(skin: .herbier, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
                }
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 16)
        .herbierBox(Herbier.blue)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            VStack(alignment: .leading, spacing: 4) {
                fold(String(localized: "Révision du jour"), color: Herbier.red, collapsed: $reviewCollapsed,
                     label: reviewCollapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"))
                if !reviewCollapsed {
                    HStack(alignment: .center, spacing: 12) {
                        Text(verbatim: "\(count)").font(Herbier.rockwell(64)).foregroundStyle(Herbier.navy).lineLimit(1).minimumScaleFactor(0.4)
                        Text(verbatim: HomeDock.reviewLabel(count)).font(Atelier.font(16, weight: .medium)).foregroundStyle(Herbier.navy.opacity(0.85))
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                button("Commencer", fill: Herbier.red, action: content.review)
            }
            .padding(.horizontal, 26).padding(.vertical, 16)
            .herbierBox(Herbier.red)
            .overlay(alignment: .topTrailing) {
                if width >= 1180 {
                    HerbierPrint(file: "herbier-planche.png", width: 130).rotationEffect(.degrees(4)).padding(.top, 54).padding(.trailing, 14)
                }
            }
        }
    }
}
