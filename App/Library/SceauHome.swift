// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices de « Sceau » : nuit pourpre, rose corail, jaune acide ; Didot italique et Mincho.
enum Sceau {
    static let night = Color(hex: 0x0A0506)
    static let panel = Color(hex: 0x180B0D)
    static let row = Color(hex: 0x2B1417)
    static let pink = Color(hex: 0xFF8A80)
    static let acid = Color(hex: 0xE5EE1E)
    static let bone = Color(hex: 0xF5E9E6)
    static let line = Color(hex: 0xC8432E)
    /// Colonne fixe de droite, en paysage.
    static let side: CGFloat = 640

    static func didot(_ size: CGFloat) -> Font { LiningFont.lining("Didot-Italic", size: size) }
    static func mincho(_ size: CGFloat) -> Font { .custom("HiraMinProN-W6", size: size) }
    /// Rang en chiffres financiers japonais (壱, 弐…), puis en chiffres arabes au-delà de dix.
    static func numeral(_ index: Int) -> String {
        let kanji = ["壱", "弐", "参", "肆", "伍", "陸", "漆", "捌", "玖", "拾"]
        return index < kanji.count ? kanji[index] : "\(index + 1)"
    }
}

extension HomeSkin {
    static let sceau = HomeSkin(
        ink: Sceau.bone, secondary: Sceau.bone.opacity(0.86),
        selectedFill: LinearGradient(colors: [Sceau.pink], startPoint: .top, endPoint: .bottom),
        selectedInk: Sceau.night, badge: Sceau.pink,
        panel: LinearGradient(colors: [Sceau.panel], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Sceau.line.opacity(0.8)], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Sceau.acid], startPoint: .leading, endPoint: .trailing),
        track: Sceau.bone.opacity(0.18), radius: 0, coverRadius: 0,
        commandFont: LiningFont.lining("Didot", size: 16))
}

/// Cadre double, filet corail : panneaux et tableau de « Sceau ».
private extension View {
    func sceauFrame() -> some View {
        background(Sceau.panel)
            .overlay { Rectangle().strokeBorder(Sceau.line.opacity(0.55), lineWidth: Atelier.border(1)).padding(6) }
            .overlay { Rectangle().strokeBorder(Sceau.line.opacity(0.8), lineWidth: Atelier.border(1)) }
    }
}

/// Fond de « Sceau » : nuit, lueur pourpre derrière le logo, âme jaune à peine visible en bas à gauche.
struct SceauBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Sceau.night
                RadialGradient(colors: [Color(hex: 0xBE1446).opacity(0.55), .clear], center: .center, startRadius: 0, endRadius: 520)
                    .frame(width: 1040, height: 1040).position(x: geo.size.width - 340, y: 250)
                if let image = ThemeArt.image("sceau-ame_jaune.png", width: 353) {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 620).opacity(0.07)
                        .position(x: 120, y: geo.size.height - 120)
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Logo « Soul Eater » jaune avec son halo.
private struct SceauLogo: View {
    let width: CGFloat
    var body: some View {
        if let image = ThemeArt.image("sceau-souleater_jaune.png", width: 1030) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: width)
                // Halo jaune : copie floue du logo, sans ombre portée.
                .background { Image(uiImage: image).resizable().scaledToFit().frame(width: width).blur(radius: 18).opacity(0.45) }
                .overlay(alignment: .topLeading) { HomeSparkle().fill(Sceau.acid).frame(width: 34, height: 38).offset(x: -10, y: 30) }
                .overlay(alignment: .bottomTrailing) { HomeSparkle().fill(Sceau.acid).frame(width: 40, height: 44).offset(x: 20, y: -60) }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Petite âme rouge, décor du coin bas droit.
private struct SceauSoul: View {
    let width: CGFloat
    var body: some View {
        if let image = ThemeArt.image("sceau-ame_rouge.png", width: 353) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: width).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Bouton jaune plein (« Rouvrir le livre ») ou cerné de corail (« Commencer »).
private struct SceauButton: View {
    let title: LocalizedStringKey
    var filled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Sceau.didot(16)).foregroundStyle(filled ? Sceau.night : Sceau.pink).lineLimit(1).fixedSize()
                .padding(.horizontal, 22).frame(height: 46)
                .background(filled ? Sceau.acid : .clear)
                .overlay { if !filled { Rectangle().strokeBorder(Sceau.pink, lineWidth: Atelier.border(1.5)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

/// Titre de panneau en capitales espacées, avec son chevron pour replier.
private struct SceauFold: View {
    let title: String
    let color: Color
    @Binding var collapsed: Bool
    let label: String
    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.22)) { collapsed.toggle() } } label: {
            HStack(spacing: 10) {
                Text(verbatim: title.uppercased()).font(Atelier.font(13, weight: .heavy)).tracking(3.2).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(12, weight: .bold))
            }
            .foregroundStyle(color).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }
}

/// Reprendre : titre en grand Mincho, page en Didot, barre jaune, « Rouvrir le livre » et les autres livres.
private struct SceauResume: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    var wide = true
    @AppStorage(ResumeRow.collapsedKey) private var collapsed = false

    var body: some View {
        if let document = content.resume.first {
            VStack(alignment: .leading, spacing: 10) {
                SceauFold(title: String(localized: "Reprendre la lecture"), color: Sceau.acid, collapsed: $collapsed,
                          label: collapsed ? String(localized: "Déplier Reprendre") : String(localized: "Replier Reprendre"))
                    .padding(.bottom, -8)
                if collapsed { ResumePills(items: content.resume) } else { card(document) }
            }
            .padding(.horizontal, 30).padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading).sceauFrame()
        }
    }

    private func card(_ document: LibraryDocument) -> some View {
        let page = Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
            .font(Sceau.didot(24)).foregroundStyle(Sceau.bone.opacity(0.86))
        let covers = HStack(spacing: 4) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 38, height: 52, radius: 0, marksOpen: true).frame(width: 44, height: 52).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .contextMenu {
                    Button(role: .destructive) { ResumeRow.remove(other, model: model) } label: {
                        ResumeRemoveLabel(document: other)
                    }
                }
                .accessibilityLabel(Text("Reprendre « \(other.title) »"))
            }
        }
        let title = Text(verbatim: document.title).font(Sceau.mincho(wide ? 56 : 46)).foregroundStyle(Sceau.bone).lineLimit(1).minimumScaleFactor(0.5)
        return VStack(alignment: .leading, spacing: 12) {
            if wide {
                title
                page
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 18) { title; page.fixedSize() }
            }
            HomeSkinProgress(skin: .sceau, value: document.readingProgress, height: 6)
            HStack(spacing: 10) {
                SceauButton(title: "Rouvrir le livre") { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                Spacer(minLength: 4)
                // Tous les livres ouverts : au-delà de trois, la ligne défile.
                ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                    .frame(maxWidth: 3 * 48, alignment: .trailing)
                ResumeCloseButton(skin: .sceau, document: document)
            }
        }
    }
}

/// Révision du jour : le nombre en Didot, « cartes à collecter », « Commencer » cerné.
private struct SceauReview: View {
    let content: HomeContent
    @AppStorage(HomeDock.reviewCollapsedKey) private var collapsed = false

    var body: some View {
        if let count = content.reviewCount {
            VStack(alignment: .leading, spacing: 4) {
                SceauFold(title: String(localized: "Révision du jour"), color: Sceau.pink, collapsed: $collapsed,
                          label: collapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"))
                HStack(alignment: .lastTextBaseline, spacing: 14) {
                    Text(verbatim: "\(count)").font(Sceau.didot(collapsed ? 28 : 60)).foregroundStyle(Sceau.bone).lineLimit(1)
                    if !collapsed {
                        Text(count == 1 ? "carte à collecter" : "cartes à collecter").font(Sceau.didot(22))
                            .foregroundStyle(Sceau.bone.opacity(0.86)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer(minLength: 10)
                    SceauButton(title: "Commencer", filled: false, action: content.review).alignmentGuide(.lastTextBaseline) { $0[.bottom] - 14 }
                }
            }
            .padding(.horizontal, 30).padding(.top, 8).padding(.bottom, 18).frame(maxWidth: .infinity, alignment: .leading).sceauFrame()
        }
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// Une seule sélection par processus, même si le thème est démonté puis réaffiché.
@MainActor
final class SceauCollection: ObservableObject {
    static let shared = SceauCollection()
    static let key = "appearance.sceau.nextVolume"
    struct Volume {
        let number: Int
        let perfect: Bool
        var file: String { "sceau-\(perfect ? "vol" : "original")-\(number).jpg" }
    }
    static let catalogue = ((1...17).map { Volume(number: $0, perfect: true) }
                       + (1...25).map { Volume(number: $0, perfect: false) })
    private let books = catalogue.filter { ThemeArt.url($0.file) != nil }
    @Published private(set) var volume: Volume?
    private init() { advance() }
    func advance() {
        guard !books.isEmpty else { return }
        let index = max(0, UserDefaults.standard.integer(forKey: Self.key)) % books.count
        volume = books[index]
        UserDefaults.standard.set((index + 1) % books.count, forKey: Self.key)
    }
}

/// Planche du triple toucher. Le catalogue est indépendant du tome affiché dans la bibliothèque.
struct SceauPoster: View {
    let landscape: Bool
    private let paper = Color(hex: 0xFFF0CE)
    private let red = Color(hex: 0xEB3325)
    private let ink = Color(hex: 0x100D10)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let unit = min(w, h)
            let cell = min((landscape ? w * 0.60 : w * 0.93) / 7,
                           (landscape ? h * 0.92 : h * 0.74) / 9.45)
            let gap = cell * 0.045
            ZStack {
                ink
                if landscape {
                    HStack(spacing: unit * 0.035) {
                        titleBlock(size: min(w * 0.33, unit * 0.49))
                        wall(cell: cell, gap: gap)
                    }
                } else {
                    VStack(spacing: unit * 0.03) {
                        titleBlock(size: min(w * 0.9, h * 0.7))
                        wall(cell: cell, gap: gap)
                    }
                }
                Rectangle().strokeBorder(red, lineWidth: unit * 0.002).padding(unit * 0.017)
            }
            .frame(width: w, height: h)
        }
    }

    private func wall(cell: CGFloat, gap: CGFloat) -> some View {
        VStack(spacing: gap) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<7, id: \.self) { column in
                        let book = SceauCollection.catalogue[row * 7 + column]
                        ZStack {
                            if let image = ThemeArt.image(book.file, width: cell) {
                                Image(uiImage: image).resizable().scaledToFit()
                            } else {
                                Text(verbatim: String(format: "%02d", book.number))
                                    .font(Sceau.didot(cell * 0.38)).foregroundStyle(paper)
                            }
                        }
                        .frame(width: cell, height: cell * 1.52)
                    }
                }
            }
        }
    }

    private func titleBlock(size: CGFloat) -> some View {
        let scale = landscape ? size : size * 0.50
        return VStack(spacing: scale * 0.045) {
            if landscape {
                HStack {
                    Text(verbatim: "月刊少年ガンガン").tracking(scale * 0.006)
                    Spacer()
                    Text(verbatim: "42 COVERS")
                }.font(.system(size: scale * 0.035, weight: .bold, design: .monospaced))
                Rectangle().fill(red).frame(height: 2)
                ZStack {
                    Circle().fill(RadialGradient(colors: [Color(hex: 0x89151F), ink], center: .center,
                                                 startRadius: 0, endRadius: scale * 0.49))
                    SceauLogo(width: scale * 0.91).rotationEffect(.degrees(-8))
                }.frame(height: scale * 0.86)
                Text(verbatim: "ソウルイーター").font(Sceau.mincho(scale * 0.074)).tracking(scale * 0.048)
                Text(verbatim: "大久保 篤").font(Sceau.mincho(scale * 0.049)).tracking(scale * 0.018).foregroundStyle(red)
                Rectangle().fill(paper.opacity(0.45)).frame(height: 1).padding(.vertical, scale * 0.05)
                HStack {
                    SceauSoul(width: scale * 0.18)
                    Spacer()
                    legend(scale)
                }
            } else {
                HStack {
                    SceauLogo(width: scale * 0.72)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 12) {
                        Text(verbatim: "ソウルイーター").font(Sceau.mincho(scale * 0.072)).tracking(4)
                        Text(verbatim: "大久保 篤").font(Sceau.mincho(scale * 0.048)).foregroundStyle(red)
                        legend(scale)
                    }
                }
            }
        }
        .frame(width: size)
        .foregroundStyle(paper)
    }

    private func legend(_ scale: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: scale * 0.014) {
            Text(verbatim: "17   PERFECT EDITION")
            Text(verbatim: "25   ORIGINAL EDITION")
        }.font(.system(size: scale * 0.039, weight: .heavy, design: .monospaced))
    }
}

private struct SceauGallery: View {
    @ObservedObject private var collection = SceauCollection.shared
    @Environment(\.locale) private var locale
    var body: some View {
        if let book = collection.volume, let cover = ThemeArt.image(book.file, width: 380) {
            let edition = book.perfect ? "PERFECT EDITION" : "ORIGINAL EDITION"
            let number = String(format: "%02d", book.number)
            Button { collection.advance() } label: {
                HStack(alignment: .bottom, spacing: 20) {
                    VStack(spacing: 16) {
                        Text("VOL.").font(Atelier.font(12, weight: .bold)).tracking(2)
                        Text(verbatim: number).font(Sceau.didot(52))
                        Rectangle().frame(width: 1).foregroundStyle(Sceau.line)
                        Text(verbatim: "大\n久\n保\n篤").font(Sceau.mincho(19)).lineSpacing(5)
                    }
                    .frame(width: 68).foregroundStyle(Sceau.bone)
                    VStack(spacing: 15) {
                        Image(uiImage: cover).resizable().scaledToFit()
                            .overlay { Rectangle().strokeBorder(Sceau.bone.opacity(0.35)) }
                            .background { Sceau.bone.offset(x: 5, y: 4) }
                            .background { Sceau.line.offset(x: 10, y: 8) }
                            .atelierShapeShadow(Rectangle(), opacity: 0.48, radius: 18, y: 12)
                        HStack(spacing: 12) {
                            Text(verbatim: edition).font(Atelier.font(13, weight: .heavy)).tracking(2.4)
                            Image(systemName: "arrow.right").font(.headline)
                        }.foregroundStyle(Sceau.bone).padding(.top, 6)
                    }.frame(maxWidth: 370)
                    SceauSoul(width: 60)
                }.padding(12).contentShape(Rectangle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel(Text(verbatim: "Soul Eater · \(edition) · Vol. \(number)"))
            .accessibilityHint(Text(verbatim: locale.identifier.hasPrefix("fr") ? "Afficher la couverture suivante" : "Show next cover"))
        } else {
            SceauLogo(width: 320)
        }
    }
}

private struct SceauMasthead: View {
    /// Portrait : côte à côte, le logo officiel tombait à moins de 80 points de large.
    let stacked: Bool

    var body: some View {
        // `AnyLayout` : la rotation change la disposition sans refaire les logos.
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 18)) : AnyLayout(HStackLayout(spacing: 30))
        layout {
            // Lettres claires : le logo d'origine, noir, demandait un fond blanc (retour de la recette 1.8.5 (138)).
            if let mark = ThemeArt.image("sceau-officiel-nuit.png", width: 310) {
                Image(uiImage: mark).resizable().scaledToFit().frame(maxWidth: stacked ? 250 : 275)
                    .accessibilityLabel("Soul Eater")
            }
            SceauLogo(width: 206)
        }
        .padding(.bottom, 10)
        .mockupEgg("sceau")
    }
}
#endif

/// Colonne fixe de droite, en paysage : logo, Reprendre, révision, et l'âme rouge en bas.
struct SceauSide: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let top: CGFloat

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Spacer()
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                        .homePanel(.sceau, radius: 0).frame(width: 352).transition(.opacity)
                }
            }
            .frame(minHeight: 44)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            SceauGallery()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, content.space == .study && content.reviewCount == nil ? 200 : 0)
            SceauResume(content: content)
            SceauReview(content: content)
            #else
            SceauLogo(width: 470).mockupEgg("sceau").padding(.bottom, 12)
            SceauResume(content: content)
            SceauReview(content: content)
            Spacer(minLength: 0)
            HStack { Spacer(); SceauSoul(width: 72) }
            #endif
        }
        .padding(.top, max(24, top)).padding(.trailing, HomeLook.margin - 2).padding(.leading, 12).padding(.bottom, 12)
        .frame(width: Sceau.side)
    }

}

/// En-tête de « Sceau » : titre, devise, onglets et commandes ; en portrait, le logo à droite.
struct SceauHeader: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.homeHasSide) private var hasSide
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.sceau

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                if !hasSide {
                    SceauGallery().frame(width: 350, height: 250)
                    Spacer(minLength: 8)
                }
                // Même identité pendant la rotation pour garder la planche secrète ouverte.
                VStack(alignment: .trailing, spacing: 6) {
                    if !hasSide && content.monitor {
                        ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                            .homePanel(skin, radius: 0).frame(width: 352).transition(.opacity)
                    }
                    SceauMasthead(stacked: !hasSide)
                }
                #else
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "ソウルイーター").font(Sceau.mincho(15)).tracking(7.5).foregroundStyle(Sceau.pink).accessibilityHidden(true)
                    Text(verbatim: "SOUL EATER").font(.system(size: 62, weight: .bold, design: .default).width(.expanded))
                        .foregroundStyle(Sceau.bone).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                    Text(verbatim: "CONSUME.  COLLECT.  CONTROL.").font(.system(size: 19, weight: .heavy, design: .default).width(.expanded))
                        .foregroundStyle(Sceau.acid).lineLimit(1).minimumScaleFactor(0.6).accessibilityHidden(true)
                }
                .fixedSize(horizontal: false, vertical: true)
                if !hasSide {
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 6) {
                        if content.monitor {
                            ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                                .homePanel(skin, radius: 0).frame(width: 352).transition(.opacity)
                        }
                        SceauLogo(width: 300).mockupEgg("sceau")
                    }
                }
                #endif
            }
            .padding(.top, max(24, top) + 6)
            LocalAIEnergyCard(skin: skin).padding(.top, 14)
            HomeToolbar(content: content, skin: skin, searching: $searching) {
                Text(verbatim: String(localized: "Mes documents") + " — \(content.count)").font(Sceau.didot(24))
                    .foregroundStyle(Sceau.bone).lineLimit(1).fixedSize().padding(.trailing, 8)
            }
            .padding(.top, 14)
            if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 8)
            }
        }
        .padding(.bottom, 12)
    }
}

/// Reprendre et la révision fixés en bas, en portrait (en paysage, ils sont dans la colonne de droite).
struct SceauDock: View {
    @Environment(\.homeHasSide) private var hasSide
    let content: HomeContent

    var body: some View {
        if !hasSide {
            VStack(spacing: 14) {
                SceauResume(content: content, wide: false)
                HStack(alignment: .bottom, spacing: 20) {
                    SceauReview(content: content).frame(maxWidth: 640)
                    Spacer(minLength: 0)
                    SceauSoul(width: 110)
                }
            }
        }
    }
}

/// Tableau de « Sceau » : les lignes dans le cadre double.
struct SceauBoard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 14).padding(.vertical, 12).sceauFrame()
    }
}

/// Ligne de « Sceau » : rang en kanji, couverture, titre, catégorie en italique, progression jaune.
struct SceauRow: View {
    @Environment(\.homeHasSide) private var hasSide
    let document: LibraryDocument
    let image: UIImage?
    let index: Int

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Text(verbatim: Sceau.numeral(index)).font(.custom("HiraMinProN-W6", size: 40)).foregroundStyle(index == 0 ? Sceau.acid : Sceau.pink)
                .lineLimit(1).minimumScaleFactor(0.5).frame(width: 78, alignment: .center).accessibilityHidden(true)
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 52, height: 72)
                } else {
                    ProgressView().tint(Sceau.bone).frame(width: 52, height: 72)
                }
            }
            .frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: document.title).font(Sceau.mincho(18)).foregroundStyle(Sceau.bone).lineLimit(2)
                if let category = document.category {
                    Text(category.title).font(Sceau.didot(16)).foregroundStyle(Sceau.bone.opacity(0.8))
                }
                // Compteur à l'écart de l'icône Drive, en bas à droite (relecture Codex de d5b1e56).
                if hasSide { progress.padding(.top, 2).padding(.trailing, 30) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !hasSide { progress.frame(width: 300).padding(.leading, 12) }
        }
        .padding(.vertical, 10).padding(.trailing, 14).frame(minHeight: 92)
        .background(index == 0 ? Sceau.row : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Sceau.line.opacity(0.4)).frame(height: 1).padding(.leading, 18) }
        .overlay(alignment: .bottomTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Sceau.bone).background(Atelier.Tint.cloud, in: Circle()).padding(4)
            }
        }
        .contentShape(Rectangle())
    }

    private var progress: some View {
        HStack(spacing: 8) {
            HomeSkinProgress(skin: .sceau, value: document.readingProgress, height: 2)
            Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Sceau.bone).fixedSize()
        }
    }
}
