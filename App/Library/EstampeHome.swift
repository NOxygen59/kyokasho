// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices d'« Estampe » : papier crème, encre verte, bleu de Prusse, sceau rouille ; Cochin et Mincho.
enum Estampe {
    static var paper: Color { .day(0xF3E9D2, night: 0x171C1E) }
    static var rail: Color { .day(0xFAF4E3, night: 0x20272A) }
    static var ink: Color { .day(0x1F2A2B, night: 0xEFE6CF) }
    static var blue: Color { .day(0x1F4E79, night: 0x8DBBE0) }
    static var rust: Color { .day(0x9E3418, night: 0xEE9A7C) }
    static var sun: Color { .day(0xC4552F, night: 0xA8482A) }
    static var light: Color { .day(0xFAF5E6, night: 0x20272A) }
    /// Colonne fixe de gauche, dans les deux orientations.
    static let side: CGFloat = 148
    /// Timbres accrochés au-dessus des couvertures, tour à tour.
    static let stamps = ["estampe-bluelight.png", "estampe-foret.png", "estampe-plage.png", "estampe-cascade.png",
                         "estampe-cheval.png", "estampe-tigre.png"]

    static func cochin(_ size: CGFloat, italic: Bool = false, bold: Bool = false) -> Font {
        LiningFont.lining(italic ? "Cochin-Italic" : bold ? "Cochin-Bold" : "Cochin", size: size)
    }
    static func mincho(_ size: CGFloat) -> Font { .custom("HiraMinProN-W6", size: size) }
}

extension HomeSkin {
    static var estampe: HomeSkin { HomeSkin(
        ink: Estampe.ink, secondary: Estampe.ink.opacity(0.75),
        selectedFill: LinearGradient(colors: [Estampe.blue], startPoint: .top, endPoint: .bottom),
        selectedInk: Estampe.light, badge: Estampe.rust,
        panel: LinearGradient(colors: [Estampe.light], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Estampe.ink.opacity(0.8)], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Estampe.blue], startPoint: .leading, endPoint: .trailing),
        track: .day(0xE5DABC, night: 0x2D3639), radius: 0, coverRadius: 0,
        commandFont: Estampe.cochin(17)) }
}

/// Image d'estampe posée, avec son ombre bleutée ; rien si l'image manque.
private struct EstampePrint: View {
    let file: String
    let width: CGFloat
    var body: some View {
        StampImage(file: file, width: width, shadow: .clear).atelierShadow(opacity: 0.22, radius: 7, y: 8, tint: Color(hex: 0x0E2540))
    }
}

/// Encadré à double filet d'encre (Reprendre, révision).
private extension View {
    /// `folded` : le cadre se resserre sur son contenu, au lieu de garder la hauteur de la carte dépliée.
    func estampeFrame(folded: Bool = false) -> some View {
        frame(maxWidth: .infinity, maxHeight: folded ? nil : .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: folded).background(Estampe.light)
            .overlay { Rectangle().strokeBorder(Estampe.ink, lineWidth: Atelier.border(1)).padding(6) }
            .overlay { Rectangle().strokeBorder(Estampe.ink, lineWidth: Atelier.border(1.5)) }
    }
}

/// Fond d'« Estampe » : papier rayé de fines lignes, soleil orangé en haut à droite.
struct EstampeBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 1180
            ZStack(alignment: .topLeading) {
                Estampe.paper
                Canvas { context, size in
                    var y: CGFloat = 0
                    while y < size.height {
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Estampe.ink.opacity(0.04)))
                        y += 8
                    }
                }
                Circle().fill(Estampe.sun).frame(width: wide ? 132 : 168, height: wide ? 132 : 168)
                    .position(x: geo.size.width - (wide ? 134 : 116), y: wide ? 112 : 128)
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Colonne fixe de gauche : titre vertical « 浮世絵の本棚 », sceau, onglets et commandes système.
struct EstampeSide: View {
    let content: HomeContent
    let top: CGFloat
    private let skin = HomeSkin.estampe

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ForEach(Array("浮世絵の本棚".enumerated()), id: \.offset) { _, character in
                    Text(verbatim: String(character)).font(Estampe.mincho(56))
                }
            }
            .foregroundStyle(Estampe.ink).fixedSize().mockupEgg("estampe").accessibilityHidden(true)
            .padding(.top, max(24, top) + 14)
            Text(verbatim: "版").font(Estampe.mincho(30)).foregroundStyle(Estampe.light)
                .frame(width: 58, height: 58).background(Estampe.rust, in: Rectangle()).padding(.top, 40).accessibilityHidden(true)
            Spacer(minLength: 20)
        }
        .frame(width: Estampe.side)
        .background(Estampe.rail.ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(Estampe.ink).frame(width: 1.5).ignoresSafeArea() }
    }
}

/// En-tête d'« Estampe » : grand titre, devise, commandes ; en portrait, le tigre accroché à côté du titre.
struct EstampeHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.estampe
    private var wide: Bool { width >= 1000 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: wide ? 0 : 6) {
                    Text(verbatim: "ESTAMPES").font(Estampe.cochin(wide ? 58 : 64, bold: true)).tracking(2).foregroundStyle(Estampe.ink)
                        .lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                    if !wide { motto }
                }
                .layoutPriority(1)
                if wide { motto.padding(.top, 30) } else { EstampePrint(file: "estampe-tigre.png", width: 112).padding(.top, 4) }
                Spacer(minLength: 8)
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                        .homePanel(skin, radius: 0).frame(width: 352).transition(.opacity)
                }
            }
            .padding(.top, max(24, top) + 6)
            HomeToolbar(content: content, skin: skin, searching: $searching) { caption }.padding(.top, wide ? 0 : 24)
            LocalAIEnergyCard(plain: true).padding(.top, wide ? 4 : 8)
            if !content.folders.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 10)
            }
            // La tringle où pendent les estampes.
            Rectangle().fill(Estampe.ink).frame(height: 7).padding(.top, 14).padding(.horizontal, -6).accessibilityHidden(true)
        }
    }

    private var motto: some View {
        Text("Ta bibliothèque, accrochée comme une série d'estampes").font(Estampe.cochin(15, italic: true))
            .foregroundStyle(Estampe.ink.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var caption: some View {
        Text(verbatim: String(localized: "Mes documents") + " — \(content.count)").font(Estampe.cochin(22, italic: true))
            .foregroundStyle(Estampe.ink).lineLimit(1).fixedSize().padding(.trailing, 8)
    }
}

/// Carte d'« Estampe » : une estampe pendue à son fil, la couverture posée dessus, puis titre, catégorie et progression.
struct EstampeCard: View {
    let document: LibraryDocument
    let image: UIImage?
    let index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .bottomTrailing) {
                    EstampePrint(file: Estampe.stamps[index % Estampe.stamps.count], width: geo.size.width * 0.92)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Group {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else {
                            ProgressView().tint(Estampe.ink)
                        }
                    }
                    .frame(width: geo.size.width * 0.46, height: geo.size.width * 0.64)
                    .atelierShadow(opacity: 0.3, radius: 6, y: 4)
                }
            }
            .frame(height: 256)
            .overlay(alignment: .top) { Rectangle().fill(Estampe.ink.opacity(0.7)).frame(width: 1, height: 16).offset(y: -16).accessibilityHidden(true) }
            .padding(.top, 16)
            Text(verbatim: document.title).font(Estampe.mincho(15)).foregroundStyle(Estampe.ink).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
            HStack(spacing: 8) {
                if let category = document.category {
                    Text(category.title).font(Estampe.cochin(14, italic: true)).foregroundStyle(Estampe.ink.opacity(0.7)).lineLimit(1)
                }
                HomeSkinProgress(skin: .estampe, value: document.readingProgress, height: 3)
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Estampe.ink).fixedSize()
            }
        }
        .overlay(alignment: .topTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Estampe.light).background(Atelier.Tint.cloud, in: Circle()).padding(.top, 22)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Reprendre et la révision fixés en bas ; en paysage, le Fuji à gauche.
struct EstampeDock: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private var wide: Bool { width >= 1000 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            if wide { EstampePrint(file: "estampe-fuji.png", width: 196) }
            if let document = content.resume.first { resume(document) } else { Spacer(minLength: 0) }
            review.frame(width: wide ? 266 : 250)
        }
        .frame(height: EstampeDock.height, alignment: .bottom)
    }

    static let height: CGFloat = 250

    private func fold(_ title: String, collapsed: Binding<Bool>, label: String) -> some View {
        Button { withAnimation(.easeOut(duration: 0.22)) { collapsed.wrappedValue.toggle() } } label: {
            HStack(spacing: 10) {
                Text(verbatim: title.uppercased()).font(Atelier.font(13, weight: .heavy)).tracking(2.6).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: collapsed.wrappedValue ? "chevron.up" : "chevron.down").font(Atelier.font(12, weight: .bold))
            }
            .foregroundStyle(Estampe.rust).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }

    private func button(_ title: LocalizedStringKey, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Estampe.light).lineLimit(1).fixedSize()
                .padding(.horizontal, 22).frame(height: 46).background(fill).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }

    private func resume(_ document: LibraryDocument) -> some View {
        let covers = HStack(spacing: 4) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 38, height: 52, radius: 0, marksOpen: true).frame(width: 44, height: 52).contentShape(Rectangle())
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
        return VStack(alignment: .leading, spacing: 10) {
            if resumeCollapsed {
                HStack(spacing: 16) {
                    fold(String(localized: "Reprendre"), collapsed: $resumeCollapsed, label: String(localized: "Déplier Reprendre")).fixedSize()
                    ResumePills(items: content.resume)
                }
            } else {
                fold(String(localized: "Reprendre la lecture"), collapsed: $resumeCollapsed, label: String(localized: "Replier Reprendre"))
                    .padding(.bottom, -8)
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(verbatim: document.title).font(Estampe.mincho(46)).foregroundStyle(Estampe.ink).lineLimit(1).minimumScaleFactor(0.5)
                    Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                        .font(Estampe.cochin(22)).foregroundStyle(Estampe.ink.opacity(0.8)).fixedSize()
                }
                // Place du timbre décoratif : il couvrait la fin du titre et le numéro de page.
                .padding(.trailing, 210)
                HomeSkinProgress(skin: .estampe, value: document.readingProgress, height: 5).frame(maxWidth: 300)
                Spacer(minLength: 4)
                HStack(spacing: 10) {
                    button("Continuer", fill: Estampe.blue) { model.openDocumentId = document.id }
                        .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                    // Tous les livres ouverts : au-delà de trois, la ligne défile.
                    ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                        .frame(maxWidth: 3 * 48, alignment: .leading)
                    Spacer(minLength: 4)
                    ResumeCloseButton(skin: .estampe, document: document)
                }
            }
        }
        .padding(.horizontal, 30).padding(.vertical, resumeCollapsed ? 9 : 20)
        .estampeFrame(folded: resumeCollapsed)
        .overlay(alignment: .topTrailing) {
            if !resumeCollapsed { EstampePrint(file: "estampe-starburster.png", width: 140).padding(.top, 34).padding(.trailing, 50) }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            VStack(alignment: .leading, spacing: 4) {
                if reviewCollapsed {
                    HStack(spacing: 8) {
                        fold("\(count)", collapsed: $reviewCollapsed, label: String(localized: "Déplier la révision"))
                        Spacer(minLength: 4)
                        button("Commencer", fill: Estampe.rust, action: content.review)
                    }
                } else {
                    fold(String(localized: "Révision du jour"), collapsed: $reviewCollapsed, label: String(localized: "Replier la révision"))
                    HStack(alignment: .lastTextBaseline, spacing: 12) {
                        Text(verbatim: "\(count)").font(Estampe.cochin(wide ? 100 : 70, bold: true)).foregroundStyle(Estampe.ink)
                            .lineLimit(1).minimumScaleFactor(0.4)
                        if !wide {
                            Text(verbatim: HomeDock.reviewLabel(count)).font(Estampe.cochin(18, italic: true)).foregroundStyle(Estampe.ink.opacity(0.8))
                        }
                    }
                    if wide {
                        Text(verbatim: HomeDock.reviewLabel(count)).font(Estampe.cochin(22, italic: true)).foregroundStyle(Estampe.ink.opacity(0.8))
                    }
                    Spacer(minLength: 4)
                    button("Commencer", fill: Estampe.rust, action: content.review)
                }
            }
            .padding(.horizontal, 26).padding(.vertical, reviewCollapsed ? 9 : 20)
            .estampeFrame(folded: reviewCollapsed)
        }
    }
}
