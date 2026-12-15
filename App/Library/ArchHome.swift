// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Ce qui distingue les accueils en arches (« Azur », « Blason ») : leurs cartes et leur dock sont communs.
extension HomeLook {
    /// Titres et chiffres : Hoefler Text italique (« Azur »), Copperplate (« Blason »).
    func display(_ size: CGFloat, black: Bool = true) -> Font {
        self == .blason ? LiningFont.lining(black ? "Copperplate-Bold" : "Copperplate", size: size)
            : LiningFont.lining(black ? "HoeflerText-BlackItalic" : "HoeflerText-Italic", size: size)
    }

    /// Couleur des intitulés et du bouton principal.
    var accent: Color { self == .blason ? Color(hex: 0xF5D45E) : Color(hex: 0xA8F1FF) }
    /// Halo des titres et des grands chiffres.
    var glow: Color { self == .blason ? Color(hex: 0x344EE6) : Color(hex: 0x43C7FF) }
    var dockRadius: CGFloat { self == .blason ? 0 : 40 }
    /// Rayons de l'arche : grand arrondi en haut, angles du bas.
    var arch: (top: CGFloat, bottom: CGFloat) { self == .blason ? (116, 6) : (114, 18) }

    /// Décor derrière les couvertures : image, cadrage selon le rang, couleur sans image.
    var cardArt: (file: String, width: CGFloat, x: (Int) -> CGFloat, y: CGFloat, fill: Color) {
        self == .blason
            ? ("blason-blason.png", 1560, { 0.12 + 0.23 * CGFloat($0 % 4) }, 0.18, Color(hex: 0x0C1140))
            : ("azur-ciel_haut.jpg", 1560, { CGFloat($0 % 5) * 0.18 }, 0.4, Color(hex: 0x1233B4))
    }

    /// Étoile d'or posée au bord des blocs du dock (« Blason »).
    @ViewBuilder var dockStar: some View {
        if self == .blason {
            HomeSparkle().fill(accent).frame(width: 40, height: 44).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Polices nommées des accueils, chiffres à hauteur de capitale (sinon le « 1 » de Hoefler Text se lit « I », comme
/// dans `AppStyle.titleFont`).
enum LiningFont {
    static func lining(_ name: String, size: CGFloat) -> Font {
        guard let font = UIFont(name: name, size: size) else { return Atelier.font(size, weight: .bold) }
        let lining = [[UIFontDescriptor.FeatureKey.type: kNumberCaseType, .selector: kUpperCaseNumbersSelector]]
        return Font(UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: lining]), size: size))
    }
}

/// Texte lumineux. Le halo est un double flou : l'ombre en dur est réservée aux jetons de style.
struct HomeGlow: ViewModifier {
    let color: Color
    func body(content: Content) -> some View {
        content.background(content.foregroundStyle(color).blur(radius: 7).accessibilityHidden(true))
    }
}

/// Reprendre et réviser, fixés en bas de l'écran comme dans Koï ; chacun se replie en pilule (« Azur », « Blason »).
struct ArchDock: View {
    let look: HomeLook
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private var skin: HomeSkin { look.skin }
    private var wide: Bool { width >= 1180 }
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
                Text(verbatim: look == .blason ? text.uppercased() : text).font(look.display(look == .blason ? 13 : 22))
                    .tracking(look == .blason ? 2 : 0).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(14, weight: .semibold))
            }
            .foregroundStyle(look.accent).frame(minHeight: 44).contentShape(Rectangle())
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
                        .font(look.display(look == .blason ? 17 : 21, black: false)).foregroundStyle(skin.ink).lineLimit(1).fixedSize()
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
            // Tous les livres ouverts, en portrait aussi : au-delà de la largeur, la ligne défile (relecture Codex de 19dfd5a).
            ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                .frame(maxWidth: (wide ? 3 : 2) * 48, alignment: .trailing)
            VStack(spacing: 4) {
                HomeCommand(skin: skin, title: String(localized: "Continuer"), selected: true, padding: 24) { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                HomeIcon(skin: skin, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
        .padding(.horizontal, wide ? 36 : 28).padding(.vertical, 18)
        .frame(height: Self.height).homePanel(skin, radius: look.dockRadius)
        .overlay(alignment: .leading) { look.dockStar.offset(x: -22) }
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            if reviewCollapsed {
                HStack(spacing: 10) {
                    heading(String(localized: "Réviser"), String(localized: "Déplier la révision"), collapsed: true) { fold($reviewCollapsed, false) }
                    Text(verbatim: "\(count)").font(look.display(28)).foregroundStyle(skin.ink)
                    start
                }
                .padding(.horizontal, 18).frame(height: 62).homePanel(skin, radius: 31).fixedSize()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    heading(String(localized: "Révision du jour"), String(localized: "Replier la révision"), collapsed: false) { fold($reviewCollapsed, true) }
                        .padding(.vertical, -8)
                    HStack(spacing: 12) {
                        Text(verbatim: "\(count)").font(look.display(52)).foregroundStyle(skin.ink)
                            .modifier(HomeGlow(color: look.glow)).lineLimit(1).fixedSize()
                        Text(verbatim: HomeDock.reviewLabel(count)).font(Atelier.font(14, weight: .medium)).foregroundStyle(skin.secondary)
                            .lineLimit(2).frame(maxWidth: 90, alignment: .leading)
                        Spacer(minLength: 4)
                        start
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 22)
                .frame(width: wide ? 388 : 322, height: Self.height).homePanel(skin, radius: look.dockRadius)
                .overlay(alignment: .leading) { look.dockStar.offset(x: -17) }
                .overlay(alignment: .trailing) { look.dockStar.offset(x: 22) }
            }
        }
    }

    private var start: some View {
        Button(action: content.review) {
            // « Azur » : pastille rose pleine ; « Blason » : cadre d'or.
            Text("Commencer").font(skin.commandFont ?? Atelier.font(14, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 20).frame(height: 46).foregroundStyle(look == .blason ? look.accent : skin.selectedInk)
                .background { if look != .blason { Capsule().fill(skin.badge) } }
                .overlay { if look == .blason { Rectangle().strokeBorder(look.accent, lineWidth: Atelier.border(1)) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

/// Arche : grand arrondi en haut, petits angles en bas (`UnevenRoundedRectangle` n'existe qu'à partir d'iOS 17).
struct ArchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    func path(in rect: CGRect) -> Path {
        let t = max(0, min(top, rect.width / 2, rect.height / 2)), b = max(0, min(bottom, rect.width / 2))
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

/// Carte en arche : la couverture devant le décor du thème ; « Azur » y montre son rang en grand chiffre italique.
struct ArchCard: View {
    let look: HomeLook
    let document: LibraryDocument
    let image: UIImage?
    /// Rang dans sa section, à partir de 0.
    let index: Int
    private var skin: HomeSkin { look.skin }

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
                    if look == .azur { rank }
                }
                .clipShape(ArchShape(top: look.arch.top - 14, bottom: look.arch.bottom - 8))
                .overlay { if look == .blason { ArchShape(top: look.arch.top - 14, bottom: 0).stroke(skin.edge, lineWidth: Atelier.border(1)) } }
                .overlay(alignment: .bottomTrailing) {
                    if document.driveFileId != nil {
                        Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(12, weight: .bold)).padding(7)
                            .foregroundStyle(skin.selectedInk).background(Atelier.Tint.cloud, in: Circle()).padding(8)
                    }
                }
            Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: look == .blason ? 14 : 15)).lineLimit(2).foregroundStyle(skin.ink)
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
        .background(ArchShape(top: look.arch.top, bottom: look.arch.bottom).fill(skin.panel))
        .overlay { ArchShape(top: look.arch.top, bottom: look.arch.bottom).stroke(skin.edge, lineWidth: Atelier.border(look == .azur ? 1.5 : 1)).allowsHitTesting(false) }
        .overlay {
            if let line = skin.innerLine {
                ArchShape(top: look.arch.top - 5, bottom: max(0, look.arch.bottom - 5)).stroke(line, lineWidth: Atelier.border(1)).padding(5).allowsHitTesting(false)
            }
        }
        .background(ArchShape(top: look.arch.top, bottom: look.arch.bottom).stroke(skin.ring ?? .clear, lineWidth: Atelier.border(10)))
    }

    private var rank: some View {
        Text(verbatim: "\(index + 1)").font(look.display(48)).foregroundStyle(skin.ink)
            .modifier(HomeGlow(color: look.glow)).padding(.leading, 14).padding(.bottom, -2).accessibilityHidden(true)
    }

    private var sky: some View {
        GeometryReader { geo in
            let art = look.cardArt
            if let image = ThemeArt.image(art.file, width: art.width) {
                // Comme `background-size` de la maquette : « Azur » à 260 % de la hauteur, « Blason » à 520 % de la largeur.
                let w = look == .azur ? geo.size.height * 2.6 * image.size.width / image.size.height : geo.size.width * 5.2
                let h = w * image.size.height / image.size.width
                Image(uiImage: image).resizable().frame(width: w, height: h)
                    .offset(x: (geo.size.width - w) * art.x(index), y: (geo.size.height - h) * art.y)
            } else {
                art.fill
            }
        }
        // Le dessin déborde du cadre : il ne prend aucun toucher.
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
