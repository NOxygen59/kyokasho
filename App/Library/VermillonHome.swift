// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Couleurs et polices de « Vermillon » : fond rouge vif, encre presque noire, cartes crème ; Bodoni 72.
enum Vermillon {
    static let red = Color(hex: 0xFB3F2C)
    static let ink = Color(hex: 0x120201)
    static let cream = Color(hex: 0xFFF1E8)
    static let blush = Color(hex: 0xFFD8CB)

    static func bodoni(_ size: CGFloat) -> Font { LiningFont.lining("BodoniSvtyTwoITCTT-Bold", size: size) }
    static func label(_ size: CGFloat) -> Font { LiningFont.lining("HelveticaNeue-Bold", size: size) }
}

extension HomeSkin {
    static let vermillon = HomeSkin(
        ink: Vermillon.ink, secondary: Vermillon.ink.opacity(0.8),
        selectedFill: LinearGradient(colors: [Vermillon.ink], startPoint: .top, endPoint: .bottom),
        selectedInk: Vermillon.cream, badge: Vermillon.ink,
        panel: LinearGradient(colors: [Vermillon.cream], startPoint: .top, endPoint: .bottom),
        edge: LinearGradient(colors: [Vermillon.ink], startPoint: .top, endPoint: .bottom),
        progress: LinearGradient(colors: [Vermillon.ink], startPoint: .leading, endPoint: .trailing),
        track: Vermillon.blush, radius: 22, coverRadius: 0)
}

/// Objet 3D posé sur le fond, avec son ombre rouge sombre ; rien si l'image manque.
private struct VermillonObject: View {
    let file: String
    let width: CGFloat
    let angle: Double
    var body: some View {
        StampImage(file: file, width: width, shadow: .clear).rotationEffect(.degrees(angle))
            .atelierShadow(opacity: 0.38, radius: 14, y: 26, tint: Color(hex: 0x3C0600))
    }
}

/// Gélule crème qui porte Reprendre et la révision.
private extension View {
    func vermillonCapsule() -> some View {
        padding(.horizontal, 18).padding(.vertical, 10).frame(minHeight: 72)
            .background(Vermillon.cream, in: Capsule())
            .atelierShadow(opacity: 0.25, radius: 12, y: 10, tint: Color(hex: 0x3C0600))
    }
}

/// En-tête de « Vermillon » : commandes en haut, devise géante en Bodoni, puis Reprendre et la révision en gélules.
struct VermillonHeader: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let top: CGFloat
    @State private var searching = false
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private let skin = HomeSkin.vermillon
    private var wide: Bool { width >= 1180 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                Text(verbatim: "KYŌKASHO").font(Vermillon.label(14)).tracking(1.7).foregroundStyle(Vermillon.ink)
                    .fixedSize().padding(.top, 12).mockupEgg("vermillon").accessibilityAddTraits(.isHeader)
                if wide {
                    HomeTabs(content: content, skin: skin).fixedSize()
                    HomeSystem(content: content, skin: skin).fixedSize()
                }
                Spacer(minLength: 8)
                if content.monitor {
                    ResourceMonitorPanel(fillsWidth: true, embedded: true, showsActivities: model.openDocumentId == nil, onArt: true, activitiesHeight: 64)
                        .homePanel(skin, radius: 22).frame(width: 352).transition(.opacity)
                }
            }
            .padding(.top, max(24, top) + 6)
            if !wide {
                HomeTabs(content: content, skin: skin).fixedSize()
                HomeSystem(content: content, skin: skin).fixedSize()
            }
            LocalAIEnergyCard(plain: true).frame(maxWidth: 760).frame(maxWidth: .infinity)
            hero
            if let document = content.resume.first {
                if wide {
                    HStack(spacing: 16) { resume(document); review.frame(width: 390) }.padding(.horizontal, 150)
                } else {
                    resume(document)
                    review.padding(.top, 10)
                }
            } else if wide {
                review.frame(width: 390).frame(maxWidth: .infinity)
            } else {
                review
            }
            if wide {
                HStack(spacing: 6) {
                    caption; HomeFilters(content: content, skin: skin)
                    Spacer(minLength: 12)
                    HomeSpaces(content: content, skin: skin).fixedSize()
                    Spacer(minLength: 12)
                    HomeTools(content: content, skin: skin, searching: $searching)
                }
                .padding(.top, 14)
            } else {
                HStack(spacing: 6) { caption; HomeFilters(content: content, skin: skin) }.padding(.top, 14)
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
        .padding(.bottom, 10)
    }

    /// La devise géante, et les objets 3D qui l'entourent (décor, jamais touchables).
    private var hero: some View {
        let size: CGFloat = wide ? 176 : 150
        return Text("Apprendre avec précision").textCase(.uppercase).font(Vermillon.bodoni(size)).tracking(-size * 0.035)
            .lineSpacing(-size * 0.2).multilineTextAlignment(.center).foregroundStyle(Vermillon.ink)
            .lineLimit(3).minimumScaleFactor(0.3)
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(alignment: .leading) { VermillonObject(file: "vermillon-anneau.png", width: wide ? 220 : 180, angle: -18).offset(x: wide ? 40 : 0, y: wide ? 30 : -20) }
            .overlay(alignment: .trailing) { VermillonObject(file: "vermillon-fleche.png", width: wide ? 148 : 110, angle: -6).offset(x: wide ? -40 : -10, y: wide ? 20 : -30) }
            .overlay(alignment: .topTrailing) {
                // Seulement sans moniteur : sinon l'anneau le couvrirait.
                if wide, !content.monitor { VermillonObject(file: "vermillon-anneau.png", width: 100, angle: 32).offset(x: 0, y: -40) }
            }
            .accessibilityAddTraits(.isHeader)
    }

    private var caption: some View {
        HStack(spacing: 6) {
            Text("Mes documents").font(Vermillon.bodoni(22)).foregroundStyle(Vermillon.ink)
            Text(verbatim: "— \(content.count)").font(Vermillon.bodoni(22)).foregroundStyle(Vermillon.ink.opacity(0.5))
        }
        .lineLimit(1).fixedSize().padding(.trailing, 8)
    }

    private func fold(collapsed: Binding<Bool>, label: String) -> some View {
        Button { withAnimation(.easeOut(duration: 0.22)) { collapsed.wrappedValue.toggle() } } label: {
            Image(systemName: collapsed.wrappedValue ? "chevron.up" : "chevron.down").font(Atelier.font(14, weight: .bold))
                .foregroundStyle(Vermillon.ink).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }

    private func button(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).textCase(.uppercase).font(Vermillon.label(14)).tracking(1).foregroundStyle(Vermillon.cream).lineLimit(1).fixedSize()
                .padding(.horizontal, 24).frame(height: 52).background(Vermillon.ink, in: Capsule()).contentShape(Capsule())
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
        return HStack(spacing: 10) {
            fold(collapsed: $resumeCollapsed, label: resumeCollapsed ? String(localized: "Déplier Reprendre") : String(localized: "Replier Reprendre"))
            if resumeCollapsed {
                Text(verbatim: String(localized: "Reprendre la lecture").uppercased()).font(Vermillon.label(11)).tracking(1.3)
                    .foregroundStyle(Vermillon.ink).lineLimit(1).fixedSize()
                ResumePills(items: content.resume)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: String(localized: "Reprendre la lecture").uppercased()).font(Vermillon.label(11)).tracking(1.3)
                        .foregroundStyle(Vermillon.ink).lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 28)).foregroundStyle(Vermillon.ink)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(verbatim: "P. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                            .font(Vermillon.label(13)).foregroundStyle(Vermillon.ink).fixedSize()
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                // Tous les livres ouverts : au-delà de trois, la ligne défile.
                ViewThatFits(in: .horizontal) { covers; ScrollView(.horizontal, showsIndicators: false) { covers } }
                    .frame(maxWidth: 3 * 48, alignment: .trailing)
                button("Continuer") { model.openDocumentId = document.id }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                HomeIcon(skin: .vermillon, icon: "xmark", label: close) { ResumeRow.remove(document, model: model) }
            }
        }
        .vermillonCapsule()
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var review: some View {
        if let count = content.reviewCount {
            HStack(spacing: 12) {
                fold(collapsed: $reviewCollapsed, label: reviewCollapsed ? String(localized: "Déplier la révision") : String(localized: "Replier la révision"))
                if reviewCollapsed {
                    Text(verbatim: String(localized: "Révision du jour").uppercased()).font(Vermillon.label(11)).tracking(1.3)
                        .foregroundStyle(Vermillon.ink).lineLimit(1).fixedSize()
                } else {
                    Text(verbatim: "\(count)").font(Vermillon.bodoni(44)).foregroundStyle(Vermillon.ink).lineLimit(1).fixedSize()
                    Text(verbatim: HomeDock.reviewLabel(count)).font(Vermillon.label(12)).tracking(0.7).foregroundStyle(Vermillon.ink).lineLimit(2)
                }
                Spacer(minLength: 4)
                button("Commencer", action: content.review)
            }
            .vermillonCapsule()
        }
    }
}

/// Carte de « Vermillon » : fiche crème coiffée d'un trait noir, numéro en Bodoni, couverture à droite.
struct VermillonCard: View {
    let document: LibraryDocument
    let image: UIImage?
    let index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: String(format: "%03d", index + 1)).font(Vermillon.bodoni(44)).foregroundStyle(Vermillon.ink).lineLimit(1).fixedSize()
                    if let category = document.category {
                        Text(verbatim: category.title.uppercased()).font(Vermillon.label(11)).tracking(1.3).foregroundStyle(Vermillon.ink).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        ProgressView().tint(Vermillon.ink)
                    }
                }
                .frame(width: 72, height: 96)
            }
            Text(verbatim: document.title).font(.custom("HiraginoSans-W6", size: 13)).foregroundStyle(Vermillon.ink).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            HStack(spacing: 8) {
                HomeSkinProgress(skin: .vermillon, value: document.readingProgress, height: 2)
                Text(verbatim: "\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12, weight: .semibold).monospacedDigit()).foregroundStyle(Vermillon.ink).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14)
        .background(Vermillon.cream)
        .overlay(alignment: .top) { Rectangle().fill(Vermillon.ink).frame(height: 4) }
        .overlay(alignment: .topTrailing) {
            if document.driveFileId != nil {
                Image(systemName: "externaldrive.badge.icloud").font(Atelier.font(11, weight: .bold)).padding(5)
                    .foregroundStyle(Vermillon.cream).background(Atelier.Tint.cloud, in: Circle()).padding(.top, 10).padding(.trailing, 92)
            }
        }
        .contentShape(Rectangle())
    }
}
