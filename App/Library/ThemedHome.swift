// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Bandeau de l'accueil illustré : image du thème, grand titre, devise, double filet et titre de la liste.
struct HomeBanner<Filters: View>: View {
    let scene: ThemeScene
    let title: String
    let listTitle: String
    let width: CGFloat
    /// Hauteur de l'heure et des bannières, que l'image recouvre mais pas le texte.
    let top: CGFloat
    @ViewBuilder let filters: () -> Filters

    var body: some View {
        let art = scene.bannerWidth * min(1, width / 1366)
        HStack(alignment: .top, spacing: 40) {
            ThemeSticker(file: scene.banner, width: art).frame(width: art, alignment: .top).mockupEgg("koi")
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(Atelier.display(64)).foregroundStyle(Atelier.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.5)
                motto
                VStack(spacing: 3) {
                    Rectangle().fill(Atelier.Tint.read).frame(height: 1)
                    Rectangle().fill(Atelier.Tint.read.opacity(0.4)).frame(height: 1)
                }
                .padding(.top, 4)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { caption.fixedSize(); Spacer(minLength: 0); filters() }
                    VStack(alignment: .leading, spacing: 0) { caption.lineLimit(1); filters() }
                }
                .padding(.top, 4)
            }
            .padding(.top, top + 10)
        }
    }

    private var caption: some View {
        Text(verbatim: listTitle).font(HomeFont.caption(20)).foregroundStyle(Atelier.textSecondary)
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

/// Nombre dans une pastille.
struct HomeBadge: View {
    let text: String
    var body: some View {
        Text(verbatim: text).font(Atelier.font(12, weight: .bold).monospacedDigit()).foregroundStyle(Atelier.onAccentInk)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1).background(Atelier.Tint.japanese, in: Capsule())
    }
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
                if count > 0 { HomeBadge(text: "\(count)") }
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

/// La page a quitté le haut : les cartes fixées en bas s'effacent.
@MainActor final class HomeScroll: ObservableObject { @Published var hidden = false }

/// Les cartes du bas restent construites et glissent : les recréer à chaque retour en haut saccadait.
struct HidesOnScroll: ViewModifier {
    @ObservedObject var scroll: HomeScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.offset(y: scroll.hidden && !reduceMotion ? 340 : 0).opacity(scroll.hidden ? 0 : 1)
            .allowsHitTesting(!scroll.hidden).accessibilityHidden(scroll.hidden)
            .animation(.easeOut(duration: 0.22), value: scroll.hidden)
    }
}

/// Bas de l'accueil : reprendre la lecture et réviser, deux blocs séparés. Chacun se replie en pilule (flèche vers le bas)
/// et se redéploie (flèche vers le haut) ; le choix est gardé.
struct HomeDock: View {
    static func reviewLabel(_ count: Int) -> String {
        count == 1 ? String(localized: "carte à revoir") : String(localized: "cartes à revoir")
    }
    static let reviewCollapsedKey = "library.reviewCollapsed"
    private static let cardHeight: CGFloat = 232, pillHeight: CGFloat = 64

    let scene: ThemeScene
    let documents: [LibraryDocument]
    /// `nil` : pas de révision dans cet espace (manga).
    let reviewCount: Int?
    let width: CGFloat
    let review: () -> Void
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false

    /// Hauteur à laisser libre sous le dernier livre.
    static func height(resume: Bool, review: Bool) -> CGFloat { resume || review ? cardHeight : pillHeight }

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            if let first = documents.first {
                if resumeCollapsed {
                    HomeResumePill(documents: documents, expand: { fold($resumeCollapsed, false) }).frame(height: Self.pillHeight)
                } else {
                    HomeResumeCard(scene: scene, document: first, others: Array(documents.dropFirst()), compact: width < 900,
                                   collapse: { fold($resumeCollapsed, true) }).frame(height: Self.cardHeight)
                }
            }
            if let reviewCount {
                if reviewCollapsed {
                    if documents.isEmpty { Spacer(minLength: 0) }
                    HomeReviewPill(scene: scene, count: reviewCount, review: review, expand: { fold($reviewCollapsed, false) })
                        .frame(height: Self.pillHeight).fixedSize(horizontal: true, vertical: false)
                } else {
                    HomeReviewCard(scene: scene, count: reviewCount, compact: width < 900, review: review,
                                   collapse: { fold($reviewCollapsed, true) })
                        .frame(maxWidth: documents.isEmpty ? .infinity : 400).frame(height: Self.cardHeight)
                }
            }
        }
    }

    private func fold(_ value: Binding<Bool>, _ collapsed: Bool) {
        withAnimation(.easeOut(duration: 0.22)) { value.wrappedValue = collapsed }
    }
}

/// Flèche qui replie une carte ou la redéploie.
private struct FoldButton: View {
    let collapsed: Bool
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(Atelier.font(13, weight: .bold))
                .frame(width: 32, height: 32).foregroundStyle(Atelier.textSecondary)
                .background(Atelier.surfaceHigh, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }
}

private struct HomeResumeCard: View {
    @EnvironmentObject private var model: AppModel
    let scene: ThemeScene
    let document: LibraryDocument
    let others: [LibraryDocument]
    let compact: Bool
    let collapse: () -> Void

    var body: some View {
        let progress = Double(min(document.lastPageIndex + 1, document.pageCount)) / Double(max(document.pageCount, 1))
        let art: CGFloat = compact ? 110 : 200
        let open = model.tabs.ids.contains(document.id)
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 2) {
                    Text("Reprendre la lecture").font(HomeFont.caption(19)).foregroundStyle(Atelier.Tint.read)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    FoldButton(collapsed: false, label: String(localized: "Replier Reprendre"), action: collapse).padding(.vertical, -10)
                }
                Text(verbatim: document.title).font(.custom("HiraMinProN-W6", size: compact ? 22 : 28)).foregroundStyle(Atelier.textPrimary)
                    .lineLimit(compact ? 1 : 2).minimumScaleFactor(0.6)
                Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(14, weight: .medium).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                HomeProgress(value: progress, height: 6)
                Spacer(minLength: 0)
                // Sans place pour le titre entier, la croix seule plutôt que « Retirer d… ».
                ViewThatFits(in: .horizontal) {
                    buttons(open: open, icon: false)
                    buttons(open: open, icon: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 10) {
                ThemeSticker(file: scene.resumeArt, width: art)
                // Les autres livres à reprendre : leur couverture.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(others) { other in
                            Button { model.openDocumentId = other.id } label: {
                                ResumeCover(document: other, width: 48, height: 64, radius: 4, marksOpen: true)
                                    .frame(minHeight: 64).contentShape(Rectangle())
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
                }
            }
            .frame(width: art)
        }
        .homeCard()
    }

    /// Livre ouvert : « Fermer », plein. Fermé : « Retirer de Reprendre », en contour. `icon` : pas la place du titre.
    private func buttons(open: Bool, icon: Bool) -> some View {
        HStack(spacing: 12) {
            HomeButton(title: String(localized: "Continuer"), tint: Atelier.Tint.read) { model.openDocumentId = document.id }
                .accessibilityLabel(Text("Reprendre « \(document.title) »"))
            HomeButton(title: open ? String(localized: "Fermer") : String(localized: "Retirer de Reprendre"), icon: open ? "book.fill" : "xmark",
                       titled: !icon, tint: open ? NewLayoutInk.accent : Atelier.Tint.read, filled: open) { ResumeRow.remove(document, model: model) }
        }
        .fixedSize()
    }
}

private struct HomeResumePill: View {
    let documents: [LibraryDocument]
    let expand: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            FoldButton(collapsed: true, label: String(localized: "Déplier Reprendre"), action: expand)
            ResumePills(items: documents).clipShape(Capsule())
        }
        .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .homePill()
    }
}

private struct HomeReviewCard: View {
    let scene: ThemeScene
    let count: Int
    let compact: Bool
    let review: () -> Void
    let collapse: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    Text("Révision du jour").font(HomeFont.caption(19)).foregroundStyle(Atelier.Tint.japanese)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    FoldButton(collapsed: false, label: String(localized: "Replier la révision"), action: collapse).padding(.vertical, -10)
                }
                HStack(alignment: .center, spacing: 14) {
                    Text(verbatim: "\(count)").font(Atelier.display(compact ? 56 : 76)).foregroundStyle(Atelier.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(HomeDock.reviewLabel(count)).font(Atelier.font(15, weight: .medium)).foregroundStyle(Atelier.textSecondary)
                        .frame(maxWidth: 70, alignment: .leading)
                }
                Spacer(minLength: 0)
                HomeButton(title: String(localized: "Commencer"), tint: Atelier.Tint.japanese, action: review)
            }
            Spacer(minLength: 0)
            ThemeSticker(file: scene.reviewArt, width: compact ? 92 : 136)
        }
        .homeCard()
    }
}

/// Révision repliée : le nombre de cartes et « Commencer » posés sur l'image de la carte.
private struct HomeReviewPill: View {
    let scene: ThemeScene
    let count: Int
    let review: () -> Void
    let expand: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            FoldButton(collapsed: true, label: String(localized: "Déplier la révision"), action: expand)
            HStack(spacing: 8) {
                HaloText(text: "\(count)", font: Atelier.display(34))
                HaloText(text: HomeDock.reviewLabel(count), font: Atelier.font(15, weight: .heavy))
            }
            .accessibilityElement(children: .combine)
            HomeButton(title: String(localized: "Commencer"), tint: Atelier.Tint.japanese, action: review)
                .clipShape(Capsule())
        }
        .padding(.leading, 8).padding(.trailing, 9).frame(maxHeight: .infinity)
        .background {
            GeometryReader { geo in
                if let image = ThemeArt.image(scene.reviewArt, width: 340) {
                    // Un peu sous le milieu de l'image : son dessin plutôt que son titre.
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .center).clipped()
                }
            }
            .accessibilityHidden(true)
        }
        .homePill()
    }
}

/// Texte cerné d'un large contour blanc, lisible sur une image.
private struct HaloText: View {
    let text: String
    let font: Font
    private static let offsets: [CGSize] = (0..<16).map { i in
        let angle = Double(i) / 16 * 2 * .pi
        return CGSize(width: cos(angle) * 3.5, height: sin(angle) * 3.5)
    }
    var body: some View {
        let label = Text(verbatim: text).font(font).lineLimit(1).fixedSize()
        label.foregroundStyle(ThemeScene.artInk)
            .background {
                ZStack {
                    ForEach(Self.offsets.indices, id: \.self) { label.foregroundStyle(ThemeScene.artHalo).offset(Self.offsets[$0]) }
                }
                .accessibilityHidden(true)
            }
    }
}

/// Colonne de droite de l'accueil illustré : le moniteur y a sa place, fixe ; les images du thème remplissent le reste. Le
/// moniteur arrive ou s'en va sans que la liste change de largeur.
struct HomeSide: View {
    let scene: ThemeScene
    let width: CGFloat
    let monitor: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            if monitor {
                ResourceMonitorPanel(expandsDown: true, fillsWidth: true, showsActivities: true, stacked: true)
                    .transition(.opacity)
            }
            // Autant d'images entières qu'il en tient.
            ViewThatFits(in: .vertical) {
                ForEach((1...scene.side.count).reversed(), id: \.self) { images($0) }
                Color.clear
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: width)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: monitor)
    }

    private func images(_ count: Int) -> some View {
        VStack(spacing: 18) {
            ForEach(scene.side.prefix(count), id: \.file) { item in
                ThemeSticker(file: item.file, width: item.width * width).rotationEffect(.degrees(item.degrees))
                    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: item.alignment, vertical: .center))
            }
        }
        .mockupEgg("koi")
    }
}

/// Trois touchers sur les images ou le titre d'un thème : sa planche, plein écran, dans le sens de l'écran. Un toucher la
/// referme.
private struct MockupEgg: ViewModifier {
    let theme: String
    @State private var shown = false

    @State private var taps = 0
    @State private var previousTap: TimeInterval = 0

    private func countTap() {
        let now = ProcessInfo.processInfo.systemUptime
        taps = now - previousTap <= 0.8 ? taps + 1 : 1
        previousTap = now
        if taps == 3 {
            taps = 0
            shown = true
        }
    }

    private var special: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        theme == "sceau"
        #else
        false
        #endif
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if special {
                    Color.clear.contentShape(Rectangle()).onTapGesture { countTap() }
                        .accessibilityHidden(true)
                } else {
                    Color.clear.contentShape(Rectangle()).onTapGesture(count: 3) { shown = ThemeArt.board(theme, landscape: true) != nil }
                        .accessibilityHidden(true)
                }
            }
            .fullScreenCover(isPresented: $shown) {
                GeometryReader { geo in
                    // Relu à chaque rotation : l'autre planche prend la place.
                    let landscape = geo.size.width > geo.size.height
                    ZStack {
                        Atelier.canvas
                        #if os(iOS) && !targetEnvironment(macCatalyst)
                        if special { SceauPoster(landscape: landscape) }
                        #endif
                        if !special, let file = ThemeArt.board(theme, landscape: landscape),
                           let image = ThemeArt.image(file, width: landscape ? 1366 : 1024) {
                            Image(uiImage: image).resizable().scaledToFit()
                        }
                    }
                }
                .ignoresSafeArea()
                .statusBarHidden()
                .contentShape(Rectangle()).onTapGesture { shown = false }
                .accessibilityElement(children: .ignore).accessibilityLabel("Maquette du thème").accessibilityAddTraits(.isButton)
                .accessibilityAction { shown = false }
            }
    }
}

extension View {
    func mockupEgg(_ theme: String) -> some View { modifier(MockupEgg(theme: theme)) }
}

/// Corbeille : nombre affiché, et rappel de la vider.
enum TrashReminder {
    static let limit = 10
    static func badge(_ count: Int) -> String { count > limit ? "\(limit)+" : "\(count)" }
}

/// Une fois par lancement : pas de film sur une ouverture directe, et un mot si la corbeille est pleine.
struct HomeLaunch: ViewModifier {
    @EnvironmentObject private var model: AppModel
    private static var reminded = false

    private var openedDirectly: Bool { model.openDocumentId != nil || model.incomingPackage != nil || model.importProgress != nil }

    func body(content: Content) -> some View {
        content
            .onAppear { if openedDirectly { LaunchFilm.cancel() } }
            .onChange(of: openedDirectly) { if $0 { LaunchFilm.cancel() } }
            .task {
                guard !Self.reminded else { return }
                // Après le film, et la bibliothèque chargée. Vue partie entre-temps : le rappel reste à faire.
                guard (try? await Task.sleep(nanoseconds: 2_500_000_000)) != nil else { return }
                Self.reminded = true
                let count = model.trashedDocuments.count
                if count > TrashReminder.limit {
                    model.showNotice(String(localized: "La corbeille est bien remplie (\(count) documents) : pense à la vider."))
                }
            }
    }
}

private struct HomeButton: View {
    let title: String
    var icon: String?
    /// Faux : l'icône seule, quand le titre ne tient pas.
    var titled = true
    let tint: Color
    var filled = true
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.corner(12))
        Button(action: action) {
            Group {
                if let icon, titled { Label(title, systemImage: icon).lineLimit(1) } else if let icon { Image(systemName: icon) } else { Text(verbatim: title).lineLimit(1) }
            }
                .font(Atelier.font(15, weight: .semibold))
                .padding(.horizontal, titled ? 20 : 15).frame(minHeight: 46)
                .foregroundStyle(filled ? Atelier.onAccentInk : tint)
                .background(filled ? tint : Color.clear, in: shape)
                .overlay(shape.strokeBorder(tint, lineWidth: Atelier.border(filled ? 0 : 1.5)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(title)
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
    /// Pilule du bas.
    func homePill() -> some View {
        background(Atelier.surface).clipShape(Capsule())
            .overlay { Capsule().strokeBorder(Atelier.Tint.read, lineWidth: Atelier.border(1.5)).allowsHitTesting(false) }
            .background { Color.clear.atelierShapeShadow(Capsule(), opacity: 0.14, radius: 14, y: 8) }
    }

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
