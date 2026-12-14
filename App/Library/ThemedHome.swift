// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Bandeau de l'accueil illustré : image du thème, grand titre, devise, onglets, double filet et titre de la liste.
struct HomeBanner<Icons: View, Tabs: View, Filters: View>: View {
    let scene: ThemeScene
    let title: String
    let listTitle: String
    let width: CGFloat
    /// Hauteur de l'heure et des bannières, que l'image recouvre mais pas le texte.
    let top: CGFloat
    @ViewBuilder let icons: () -> Icons
    @ViewBuilder let tabs: () -> Tabs
    @ViewBuilder let filters: () -> Filters

    var body: some View {
        let art = scene.bannerWidth * min(1, width / 1366)
        HStack(alignment: .top, spacing: 40) {
            ThemeSticker(file: scene.banner, width: art).frame(width: art, alignment: .top)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    Text(verbatim: title).font(Atelier.display(64)).foregroundStyle(Atelier.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Spacer(minLength: 12)
                    icons()
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { motto; Spacer(minLength: 0); tabs() }
                    VStack(alignment: .leading, spacing: 4) { motto; tabs() }
                }
                VStack(spacing: 3) {
                    Rectangle().fill(Atelier.Tint.read).frame(height: 1)
                    Rectangle().fill(Atelier.Tint.read.opacity(0.4)).frame(height: 1)
                }
                .padding(.top, 4)
                HStack(spacing: 12) {
                    Text(verbatim: listTitle).font(HomeFont.caption(20)).foregroundStyle(Atelier.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    filters()
                }
                .padding(.top, 4)
            }
            .padding(.top, top + 10)
        }
    }

    private var motto: some View {
        Text(verbatim: scene.motto).font(.custom("HiraMinProN-W6", size: 16)).tracking(1.6)
            .foregroundStyle(Atelier.Tint.read).lineLimit(1).fixedSize().accessibilityHidden(true)
    }
}

/// Petits titres en italique des thèmes illustrés.
enum HomeFont {
    static func caption(_ size: CGFloat) -> Font { .custom("HoeflerText-Italic", size: size) }
}

/// Onglet du bandeau : carré, plein quand il est choisi.
struct HomeTab: View {
    let title: String
    var count = 0
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: title).lineLimit(1).fixedSize()
                if count > 0 {
                    Text("\(count)").font(Atelier.font(12, weight: .bold).monospacedDigit()).foregroundStyle(Atelier.onAccentInk)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(Atelier.Tint.japanese, in: Capsule())
                }
            }
            .font(Atelier.font(14, weight: selected ? .bold : .medium))
            .padding(.horizontal, 14).frame(minHeight: 44)
            .foregroundStyle(selected ? Atelier.onAccentInk : Atelier.textSecondary)
            .background(selected ? Atelier.Tint.read : Color.clear, in: RoundedRectangle(cornerRadius: Atelier.corner(12)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Les deux cartes du bas : reprendre la lecture, réviser.
struct HomeCards: View {
    @EnvironmentObject private var model: AppModel
    let scene: ThemeScene
    let documents: [LibraryDocument]
    /// `nil` : pas de révision dans cet espace (manga).
    let reviewCount: Int?
    let close: (LibraryDocument) -> Void
    let review: () -> Void

    static let height: CGFloat = 232

    var body: some View {
        HStack(spacing: 30) {
            if let first = documents.first { resume(first) }
            if let reviewCount { reviewCard(reviewCount).frame(maxWidth: documents.isEmpty ? .infinity : 440) }
        }
        .frame(height: Self.height)
    }

    private func resume(_ document: LibraryDocument) -> some View {
        let progress = Double(min(document.lastPageIndex + 1, document.pageCount)) / Double(max(document.pageCount, 1))
        return HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reprendre la lecture").font(HomeFont.caption(19)).foregroundStyle(Atelier.Tint.read)
                Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: 28)).foregroundStyle(Atelier.textPrimary)
                    .lineLimit(2).minimumScaleFactor(0.6)
                Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(14, weight: .medium).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                HomeProgress(value: progress, height: 6)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    HomeButton(title: String(localized: "Continuer"), tint: Atelier.Tint.read) { model.openDocumentId = document.id }
                        .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                    HomeButton(title: model.tabs.ids.contains(document.id) ? String(localized: "Fermer l'onglet")
                               : String(localized: "Retirer de Reprendre"), tint: Atelier.Tint.read, filled: false) { close(document) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 10) {
                ThemeSticker(file: scene.resumeArt, width: 200)
                // Les autres livres à reprendre : leur couverture.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(documents.dropFirst()) { other in
                            Button { model.openDocumentId = other.id } label: {
                                ResumeCover(document: other, width: 48, height: 64, radius: 4)
                                    .frame(minHeight: 64).contentShape(Rectangle())
                            }
                            .buttonStyle(PressScale())
                            .contextMenu {
                                Button(role: .destructive) { close(other) } label: {
                                    model.tabs.ids.contains(other.id) ? Label("Fermer l'onglet", systemImage: "xmark")
                                        : Label("Retirer de Reprendre", systemImage: "xmark")
                                }
                            }
                            .accessibilityLabel(Text("Reprendre « \(other.title) »"))
                        }
                    }
                }
            }
            .frame(width: 200)
        }
        .homeCard()
    }

    private func reviewCard(_ count: Int) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Révision du jour").font(HomeFont.caption(19)).foregroundStyle(Atelier.Tint.japanese)
                HStack(alignment: .center, spacing: 14) {
                    Text(verbatim: "\(count)").font(Atelier.display(76)).foregroundStyle(Atelier.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text("cartes à revoir").font(Atelier.font(15, weight: .medium)).foregroundStyle(Atelier.textSecondary)
                        .frame(maxWidth: 70, alignment: .leading)
                }
                Spacer(minLength: 0)
                HomeButton(title: String(localized: "Commencer"), tint: Atelier.Tint.japanese, action: review)
            }
            Spacer(minLength: 0)
            ThemeSticker(file: scene.reviewArt, width: 136)
        }
        .homeCard()
    }
}

private struct HomeButton: View {
    let title: String
    let tint: Color
    var filled = true
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.corner(12))
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 20).frame(minHeight: 46)
                .foregroundStyle(filled ? Atelier.onAccentInk : tint)
                .background(filled ? tint : Color.clear, in: shape)
                .overlay(shape.strokeBorder(tint, lineWidth: Atelier.border(filled ? 0 : 1.5)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }
}

/// Barre de progression plate.
struct HomeProgress: View {
    let value: Double
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { geo in
            Rectangle().fill(Atelier.surfaceHigh)
            Rectangle().fill(Atelier.Tint.read).frame(width: max(4, geo.size.width * value))
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

private extension View {
    /// Carte à double filet.
    func homeCard() -> some View {
        padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { Rectangle().fill(Atelier.surface) }
            .overlay { Rectangle().inset(by: 6).strokeBorder(Atelier.Tint.read, lineWidth: Atelier.border(1.5)).allowsHitTesting(false) }
            .overlay { Rectangle().strokeBorder(Atelier.Tint.read.opacity(0.5), lineWidth: Atelier.border(1)).allowsHitTesting(false) }
            .background { Color.clear.atelierShapeShadow(Rectangle(), opacity: 0.14, radius: 14, y: 10) }
    }
}

/// Couverture en timbre : la page entière, posée en bas de sa case sur un papier dentelé.
struct StampCover: View {
    let image: UIImage?
    var body: some View {
        Color.clear.aspectRatio(0.72, contentMode: .fit).frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().padding(9)
                        .background { Color.clear.atelierShapeShadow(StampShape(), opacity: 0.22, radius: 10, y: 8) }
                } else {
                    ProgressView().tint(Atelier.textTertiary).frame(maxHeight: .infinity)
                }
            }
    }
}
