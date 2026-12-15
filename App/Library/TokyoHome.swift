// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices de « Tokyo 1992 » : bleu de timbre, tableau des départs, Futura.
enum Tokyo {
    static let blue = Color(hex: 0x34609F)
    static let board = Color(hex: 0x234A8A)
    static let snow = Color(hex: 0xFFFFFF)
    static let yellow = Color(hex: 0xFFE9AE)
    static let navy = Color(hex: 0x10264D)
    /// Colonne fixe de gauche, en paysage.
    static let side: CGFloat = 388

    static func futura(_ size: CGFloat, bold: Bool = true) -> Font {
        LiningFont.lining(bold ? "Futura-Bold" : "Futura-Medium", size: size)
    }
    /// Numéro de page sur trois chiffres, comme un horaire (« 061 ») ; un libellé non numérique reste tel quel.
    static func page(_ label: String) -> String { Int(label).map { String(format: "%03d", $0) } ?? label }
}

extension HomeSkin {
    static let tokyo = HomeSkin(
        ink: Tokyo.snow, secondary: Tokyo.snow.opacity(0.86),
        selectedFill: LinearGradient(colors: [Tokyo.snow], startPoint: .top, endPoint: .bottom),
        selectedInk: Tokyo.navy, badge: Color(hex: 0xFFDCD4),
        panel: LinearGradient(colors: [Tokyo.snow.opacity(0.14)], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Tokyo.snow.opacity(0.9)], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Tokyo.snow], startPoint: .leading, endPoint: .trailing),
        track: Tokyo.snow.opacity(0.25), radius: 0, coverRadius: 0,
        commandFont: Tokyo.futura(15, bold: false))
}

/// Fond de « Tokyo » : bleu rayé de fines lignes, comme un papier de timbre.
struct TokyoBackdrop: View {
    var body: some View {
        Tokyo.blue
            .overlay {
                Canvas { context, size in
                    var y: CGFloat = 0
                    while y < size.height {
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(Tokyo.snow.opacity(0.05)))
                        y += 6
                    }
                }
            }
            .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Timbre posé, avec son ombre bleue.
private struct TokyoStamp: View {
    let file: String
    let width: CGFloat
    var body: some View {
        StampImage(file: file, width: width, shadow: .clear).atelierShadow(opacity: 0.22, radius: 7, y: 8, tint: Color(hex: 0x0E2540))
    }
}

/// Encadré bordé de blanc, sur le bleu du tableau.
private extension View {
    func tokyoBox() -> some View {
        padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Tokyo.board)
            .overlay { Rectangle().strokeBorder(Tokyo.snow, lineWidth: Atelier.border(2)) }
    }
}

/// Bouton blanc à texte bleu marine (« Continuer », « Commencer »).
private struct TokyoButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Tokyo.futura(15, bold: false)).foregroundStyle(Tokyo.navy).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(height: 46).background(Tokyo.snow).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

/// Révision du jour : en-tête jaune repliable, le nombre en grand, « Commencer ».
private struct TokyoReview: View {
    let content: HomeContent
    var compact = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var collapsed = false

    var body: some View {
        if let count = content.reviewCount {
            VStack(alignment: .leading, spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.22)) { collapsed.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: String(localized: "Révision").uppercased()).font(Tokyo.futura(13, bold: false)).tracking(1.3)
                        Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(12, weight: .bold))
                    }
                    .foregroundStyle(Tokyo.yellow).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel(collapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"))
                if collapsed {
                    Text(verbatim: "\(count)").font(Tokyo.futura(24)).foregroundStyle(Tokyo.snow)
                } else if compact {
                    HStack(spacing: 14) {
                        Text(verbatim: "\(count)").font(Tokyo.futura(56)).foregroundStyle(Tokyo.snow).lineLimit(1).minimumScaleFactor(0.5)
                        Text(verbatim: HomeDock.reviewLabel(count)).font(Tokyo.futura(13, bold: false)).foregroundStyle(Tokyo.snow.opacity(0.86))
                        Spacer(minLength: 8)
                        TokyoButton(title: "Commencer", action: content.review)
                    }
                } else {
                    Text(verbatim: "\(count)").font(Tokyo.futura(80)).foregroundStyle(Tokyo.snow).lineLimit(1).minimumScaleFactor(0.4)
                    Text(verbatim: HomeDock.reviewLabel(count)).font(Tokyo.futura(14, bold: false)).foregroundStyle(Tokyo.snow.opacity(0.86))
                    TokyoButton(title: "Commencer", action: content.review).padding(.top, 10)
                }
            }
            .padding(.top, -10)
            .tokyoBox()
        }
    }
}

/// Reprendre : titre et page côte à côte, barre blanche, « Continuer » et les autres livres ouverts.
private struct TokyoResume: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    var compact = false
    @AppStorage(ResumeRow.collapsedKey) private var collapsed = false

    var body: some View {
        if let document = content.resume.first {
            VStack(alignment: .leading, spacing: 10) {
                Button { withAnimation(.easeOut(duration: 0.22)) { collapsed.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: String(localized: "Reprendre la lecture").uppercased()).font(Tokyo.futura(13, bold: false)).tracking(1.8)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(12, weight: .bold))
                    }
                    .foregroundStyle(Tokyo.yellow).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScale()).padding(.bottom, -10)
                .accessibilityLabel(collapsed ? String(localized: "Déplier Reprendre") : String(localized: "Replier Reprendre"))
                if collapsed {
                    ResumePills(items: content.resume)
                } else {
                    card(document)
                }
            }
            .padding(.top, -10)
            .tokyoBox()
        }
    }

    private func card(_ document: LibraryDocument) -> some View {
        let close = model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet") : String(localized: "Retirer de Reprendre")
        let covers = HStack(spacing: 4) {
            ForEach(content.resume.dropFirst()) { other in
                Button { model.openDocumentId = other.id } label: {
                    ResumeCover(document: other, width: 36, height: 48, radius: 0).frame(width: 44, height: 48).contentShape(Rectangle())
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
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(verbatim: document.title).font(.custom("HiraginoSans-W7", size: 34)).foregroundStyle(Tokyo.snow)
                    .lineLimit(1).minimumScaleFactor(0.5)
                if !compact { Spacer(minLength: 8) }
                Text(verbatim: Tokyo.page(document.pageLabel(document.lastPageIndex))).font(Tokyo.futura(40)).foregroundStyle(Tokyo.snow)
                    .fixedSize()
            }
            HomeSkinProgress(skin: .tokyo, value: document.readingProgress, height: 6)
            HStack(spacing: 10) {
                TokyoButton(title: "Continuer") { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                Spacer(minLength: 4)
                // Tous les livres ouverts : au-delà de trois, la ligne défile.
                ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                    .frame(maxWidth: 3 * 48, alignment: .trailing)
                HomeIcon(skin: .tokyo, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
    }
}

/// Colonne fixe de gauche, en paysage : les timbres, la révision et Reprendre.
struct TokyoSide: View {
    let content: HomeContent
    let top: CGFloat

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                TokyoStamp(file: "tokyo-tokyo.png", width: 348).mockupEgg("tokyo")
                HStack(alignment: .top, spacing: 12) {
                    TokyoStamp(file: "tokyo-cheval.png", width: 150)
                    TokyoReview(content: content)
                }
                TokyoResume(content: content)
                TokyoStamp(file: "tokyo-oiseau.png", width: 150)
            }
            .padding(.leading, HomeLook.margin + 4).padding(.top, max(24, top) + 12).padding(.bottom, 24)
        }
        .frame(width: Tokyo.side)
    }
}

/// En-tête de « Tokyo 1992 » : le grand titre et les commandes ; en portrait, les timbres au-dessus.
struct TokyoHeader: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.homeHasSide) private var hasSide
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    private let skin = HomeSkin.tokyo

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasSide {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        title(56)
                        kanji
                    }
                    Spacer(minLength: 8)
                    monitor
                }
                .padding(.top, max(24, top) + 4)
            } else {
                HStack(alignment: .top, spacing: 20) {
                    TokyoStamp(file: "tokyo-tokyo.png", width: min(590, width * 0.6)).mockupEgg("tokyo")
                    VStack(alignment: .trailing, spacing: 24) {
                        monitor
                        TokyoStamp(file: "tokyo-cheval.png", width: 248)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.top, max(24, top) + 6)
                HStack(alignment: .center, spacing: 28) {
                    title(72)
                    kanji
                }
                .padding(.top, 20)
            }
            HStack(spacing: 8) {
                HomeTabs(content: content, skin: skin).fixedSize()
                Spacer(minLength: 8)
                HomeSystem(content: content, skin: skin).fixedSize()
            }
            .padding(.top, 10)
            Rectangle().fill(Tokyo.snow.opacity(0.85)).frame(height: 2).padding(.vertical, 8)
            HStack(spacing: 6) {
                Text(verbatim: String(localized: "Mes documents") + " — \(content.count)").font(Tokyo.futura(19))
                    .foregroundStyle(Tokyo.snow).lineLimit(1).fixedSize().padding(.trailing, 6)
                HomeFilters(content: content, skin: skin)
            }
            HStack(spacing: 6) {
                HomeSpaces(content: content, skin: skin)
                Spacer(minLength: 12)
                HomeTools(content: content, skin: skin, searching: $searching)
            }
            .padding(.top, 6)
            LocalAIEnergyCard(skin: skin).padding(.top, 8)
            if !content.folders.isEmpty, content.full || !content.search.wrappedValue.isEmpty {
                HomeFolders(content: content, skin: skin).padding(.top, 10)
            }
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder private var monitor: some View {
        if content.monitor {
            ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                .homePanel(skin, radius: 0).frame(width: 352).transition(.opacity)
        }
    }

    private func title(_ size: CGFloat) -> some View {
        Text(verbatim: "Tokyo 1992").font(Tokyo.futura(size)).foregroundStyle(Tokyo.snow).lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }

    private var kanji: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "首都 · 東京 · 日本 · 美").font(.custom("HiraginoSans-W7", size: 18)).tracking(2.5)
            Text("Vibrant capital — ta bibliothèque en tableau des départs").font(Tokyo.futura(13, bold: false)).opacity(0.86)
                .lineLimit(2)
        }
        .foregroundStyle(Tokyo.snow).accessibilityHidden(true)
    }
}

/// Reprendre et la révision fixés en bas, en portrait (en paysage, ils sont dans la colonne de gauche).
struct TokyoDock: View {
    @Environment(\.homeHasSide) private var hasSide
    let content: HomeContent

    var body: some View {
        if !hasSide {
            HStack(alignment: .bottom, spacing: 14) {
                if content.resume.isEmpty {
                    Spacer(minLength: 0)
                } else {
                    TokyoResume(content: content, compact: true).frame(maxWidth: .infinity)
                }
                TokyoReview(content: content, compact: true).frame(width: 320)
            }
            .background(alignment: .bottom) { Tokyo.blue.padding(-14).padding(.top, 20) }
        }
    }
}

/// Tableau des départs : en-têtes bilingues, puis les lignes de la liste, dans un double cadre blanc.
struct TokyoBoard: ViewModifier {
    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                head("発", "Page").frame(width: TokyoRow.pageWidth, alignment: .leading)
                head("行き先", "Manuel").frame(maxWidth: .infinity, alignment: .leading)
                head("状態", "État").frame(width: TokyoRow.stateWidth, alignment: .leading)
                head("進行", "Avance").frame(width: TokyoRow.progressWidth, alignment: .leading)
            }
            .padding(.horizontal, 16).frame(height: 40)
            content
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .background(Tokyo.board)
        .overlay { Rectangle().strokeBorder(Tokyo.snow, lineWidth: Atelier.border(2)).padding(4) }
        .overlay { Rectangle().strokeBorder(Tokyo.snow.opacity(0.85), lineWidth: Atelier.border(1)) }
    }

    private func head(_ japanese: String, _ french: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: japanese).font(.custom("HiraginoSans-W6", size: 13))
            Text(french).font(Tokyo.futura(13, bold: false)).tracking(1.6).textCase(.uppercase)
        }
        .foregroundStyle(Tokyo.yellow).lineLimit(1).minimumScaleFactor(0.7).accessibilityHidden(true)
    }
}

/// Ligne du tableau : page en grand, couverture, titre, catégorie en jaune, progression.
struct TokyoRow: View {
    static let pageWidth: CGFloat = 140
    static let stateWidth: CGFloat = 130
    static let progressWidth: CGFloat = 190
    let document: LibraryDocument
    let image: UIImage?
    let index: Int

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Text(verbatim: Tokyo.page(document.pageLabel(document.lastPageIndex))).font(Tokyo.futura(40)).foregroundStyle(Tokyo.snow)
                .lineLimit(1).minimumScaleFactor(0.5).frame(width: Self.pageWidth, alignment: .leading)
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(width: 58, height: 80)
                } else {
                    ProgressView().tint(Tokyo.snow).frame(width: 58, height: 80)
                }
            }
            .frame(width: 74, alignment: .leading)
            Text(verbatim: document.title).font(.custom("HiraginoSans-W7", size: 18)).foregroundStyle(Tokyo.snow).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(document.category?.title ?? "").font(Tokyo.futura(17)).foregroundStyle(Tokyo.yellow).lineLimit(1)
                .frame(width: Self.stateWidth, alignment: .leading)
            HStack(spacing: 8) {
                HomeSkinProgress(skin: .tokyo, value: document.readingProgress, height: 5)
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Tokyo.snow).fixedSize()
            }
            .frame(width: Self.progressWidth)
        }
        .padding(.horizontal, 16).frame(height: 100)
        .background(index == 0 ? Tokyo.snow.opacity(0.14) : .clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Tokyo.snow.opacity(0.35)).frame(height: 1) }
        .overlay(alignment: .bottomTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Tokyo.snow).background(Atelier.Tint.cloud, in: Circle()).padding(4)
            }
        }
        .contentShape(Rectangle())
    }
}
