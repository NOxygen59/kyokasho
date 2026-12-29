// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Accueil à mise en page propre d'un thème (14/12/2026). Koï garde la sienne (`ThemeScene`).
enum HomeLook: String {
    case chrome, azur, blason, rose, overdrive, corbeau, aquarelle, tokyo, sceau, estampe, herbier, vermillon

    var skin: HomeSkin {
        switch self {
        case .chrome: .chrome
        case .azur: .azur
        case .blason: .blason
        case .rose: .rose
        case .overdrive: .overdrive
        case .corbeau: .corbeau
        case .aquarelle: .aquarelle
        case .tokyo: .tokyo
        case .sceau: .sceau
        case .estampe: .estampe
        case .herbier: .herbier
        case .vermillon: .vermillon
        }
    }
    /// Cartes de la grille : largeur la plus petite et la plus grande.
    /// Liste (« Corbeau », « Aquarelle ») : une seule colonne, chaque document est une ligne.
    var isList: Bool { [.corbeau, .aquarelle, .tokyo, .sceau].contains(self) }
    /// La carte écrit elle-même la catégorie (listes, « Estampe ») : pas de pastille par-dessus.
    var writesCategory: Bool { isList || self == .estampe || self == .herbier || self == .vermillon }
    var cardWidth: CGFloat {
        switch self {
        case .chrome: 240
        case .azur: 238
        case .blason: 232
        case .rose, .overdrive: 244
        case .corbeau, .aquarelle, .tokyo, .sceau: 360
        case .estampe: 200
        case .herbier: 280
        case .vermillon: 246
        }
    }
    var cardMaxWidth: CGFloat { self == .chrome ? 320 : self == .estampe ? 232 : self == .herbier ? 340 : self == .vermillon ? 330 : isList ? .infinity : 300 }
    /// Écart entre deux cartes d'une ligne.
    var cardGap: CGFloat {
        switch self {
        case .chrome: 16
        case .azur: 24
        case .blason: 30
        case .rose: 18
        case .overdrive: 14
        case .corbeau, .aquarelle, .tokyo, .sceau: 0
        case .estampe: 26
        case .herbier: 16
        case .vermillon: 16
        }
    }
    /// Reprendre (et parfois la révision) fixé en bas de l'écran comme Koï ; sinon dans l'en-tête.
    var hasDock: Bool { [.azur, .blason, .corbeau, .tokyo, .sceau, .estampe, .herbier].contains(self) }
    /// Hauteur du dock, pour la place réservée sous le dernier document.
    var dockHeight: CGFloat { self == .corbeau ? 260 : self == .tokyo ? 190 : self == .sceau ? 330 : self == .estampe ? EstampeDock.height : self == .herbier ? HerbierDock.height : ArchDock.height }
    /// Colonne fixe à gauche de la page (« Corbeau » en paysage), ou 0.
    func sideWidth(for width: CGFloat) -> CGFloat {
        // « Estampe » garde sa colonne dans les deux orientations.
        if self == .estampe { return Estampe.side }
        guard width >= 1180 else { return 0 }
        return self == .corbeau ? Corbeau.side : self == .tokyo ? Tokyo.side : self == .sceau ? Sceau.side : 0
    }
    /// En paysage, Reprendre et la révision sont dans la colonne fixe : pas de dock en bas.
    var dockInSide: Bool { self == .tokyo || self == .sceau }
    /// La colonne fixe est à droite (« Sceau ») plutôt qu'à gauche.
    var sideOnRight: Bool { self == .sceau }

    /// Fond fixe, derrière la liste qui défile.
    @ViewBuilder var backdrop: some View {
        switch self {
        case .chrome: EmptyView()
        case .azur: AzurBackdrop()
        case .blason: BlasonBackdrop()
        case .rose: RoseHome.magenta.ignoresSafeArea()
        case .overdrive: OverdriveBackdrop()
        case .corbeau: Corbeau.paper.ignoresSafeArea()
        case .aquarelle: AquarelleBackdrop()
        case .tokyo: TokyoBackdrop()
        case .sceau: SceauBackdrop()
        case .estampe: EstampeBackdrop()
        case .herbier: HerbierBackdrop()
        case .vermillon: Vermillon.red.ignoresSafeArea().allowsHitTesting(false)
        }
    }

    /// Décalage vertical d'une carte : les cartes d'« Azur » ondulent sur la ligne.
    func wave(_ index: Int, columns: Int) -> CGFloat {
        guard self == .azur, columns > 1 else { return 0 }
        // Distance au milieu de la ligne : 0 au centre, 12 à côté, 34 aux bords (maquette : 394, 406, 428).
        let distance = abs(Double(index % columns) - Double(columns - 1) / 2)
        return distance < 0.5 ? 0 : distance <= 1 ? 12 : 34
    }
    /// Marge de la page, de chaque côté.
    static let margin: CGFloat = 36
    /// Décalage des repères posés sur une carte : à gauche la catégorie, à droite la sélection et « Ouvert ».
    func markInset(leading: Bool) -> EdgeInsets {
        switch self {
        case .chrome: EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)
        // Dans l'arche : la catégorie au pied du ciel, les repères de droite sous la courbe.
        case .azur: leading ? EdgeInsets(top: 168, leading: 150, bottom: 0, trailing: 0) : EdgeInsets(top: 40, leading: 0, bottom: 0, trailing: 34)
        case .blason: leading ? EdgeInsets(top: 198, leading: 18, bottom: 0, trailing: 0) : EdgeInsets(top: 40, leading: 0, bottom: 0, trailing: 34)
        case .rose: EdgeInsets(top: 17, leading: 17, bottom: 0, trailing: 17)
        case .overdrive: EdgeInsets(top: 10, leading: 16, bottom: 0, trailing: 16)
        // Sous le titre de la ligne.
        case .corbeau: leading ? EdgeInsets(top: 46, leading: 138, bottom: 0, trailing: 0) : EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0)
        case .aquarelle: leading ? EdgeInsets(top: 44, leading: 0, bottom: 0, trailing: 0) : EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0)
        case .tokyo: leading ? EdgeInsets(top: 44, leading: 0, bottom: 0, trailing: 0) : EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 6)
        case .sceau: leading ? EdgeInsets(top: 44, leading: 0, bottom: 0, trailing: 0) : EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 6)
        // Sur l'estampe, sous le fil.
        case .estampe: EdgeInsets(top: 22, leading: 0, bottom: 0, trailing: 0)
        case .herbier: EdgeInsets(top: 14, leading: 14, bottom: 0, trailing: 14)
        // À gauche sous le numéro (relecture Codex de 9d75ac3) ; à droite sous le trait noir, à gauche de la couverture.
        case .vermillon: leading ? EdgeInsets(top: 62, leading: 6, bottom: 0, trailing: 0) : EdgeInsets(top: 10, leading: 0, bottom: 0, trailing: 92)
        }
    }
}

extension Theme {
    var home: HomeLook? { HomeLook(rawValue: id) }
}

private struct HomeCardIndexKey: EnvironmentKey {
    static let defaultValue = 0
}

private struct HomeLookKey: EnvironmentKey {
    static let defaultValue: HomeLook? = nil
}

extension EnvironmentValues {
    /// Accueil affiché autour d'une carte de document.
    var homeLook: HomeLook? {
        get { self[HomeLookKey.self] }
        set { self[HomeLookKey.self] = newValue }
    }

    /// Rang d'une carte dans sa section (« Azur » le montre en grand).
    var homeCardIndex: Int {
        get { self[HomeCardIndexKey.self] }
        set { self[HomeCardIndexKey.self] = newValue }
    }

    /// La page a sa colonne fixe à gauche (`HomeLook.sideWidth`).
    var homeHasSide: Bool {
        get { self[HomeHasSideKey.self] }
        set { self[HomeHasSideKey.self] = newValue }
    }

    /// Accueil en paysage (largeur d'au moins 1180 pt).
    var homeWide: Bool {
        get { self[HomeWideKey.self] }
        set { self[HomeWideKey.self] = newValue }
    }
}

private struct HomeWideKey: EnvironmentKey {
    static let defaultValue = false
}

private struct HomeHasSideKey: EnvironmentKey {
    static let defaultValue = false
}

/// Marge à droite de la liste, où « Corbeau » pose ses timbres ; rien pour les autres accueils.
struct HomeGridRoom: ViewModifier {
    let home: HomeLook?
    @Environment(\.homeHasSide) private var hasSide
    @Environment(\.homeWide) private var wide

    func body(content: Content) -> some View {
        if home == .aquarelle && wide {
            // L'arbre occupe la droite : la liste reste à gauche, comme l'en-tête.
            content.frame(maxWidth: 722, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
        } else if home == .tokyo {
            content.modifier(TokyoBoard())
        } else if home == .sceau {
            content.modifier(SceauBoard())
        } else if home == .corbeau {
            let room: CGFloat = hasSide ? 316 : 300
            content.padding(.trailing, room)
                .background(alignment: .topTrailing) { CorbeauStamps(width: room - (hasSide ? 26 : 60)) }
        } else {
            content
        }
    }
}

/// Habillage des commandes d'un accueil : les dispositions changent d'un thème à l'autre, pas les commandes.
struct HomeSkin {
    let ink: Color
    let secondary: Color
    let selectedFill: LinearGradient
    let selectedInk: Color
    let badge: Color
    let panel: LinearGradient
    let edge: LinearGradient
    let progress: LinearGradient
    let track: Color
    /// Rayon des commandes : la moitié de leur hauteur pour des capsules.
    let radius: CGFloat
    /// Rayon du cadre d'une couverture.
    let coverRadius: CGFloat
    /// Halo autour des panneaux, ou rien.
    var ring: Color?
    /// Second filet, 5 pt à l'intérieur du bord (« Blason »), ou rien.
    var innerLine: Color?
    /// Police des commandes, sinon celle de l'app.
    var commandFont: Font?
}

/// Données et commandes de l'accueil, prêtes à être posées dans la mise en page d'un thème.
struct HomeContent {
    let space: LibrarySpace
    let count: Int
    let studyCount: Int
    let mangaCount: Int
    let filter: Binding<LibraryView.Filter>
    let search: Binding<String>
    let selecting: Bool
    /// `nil` : pas de révision dans cet espace (manga).
    let reviewCount: Int?
    let trashCount: Int
    let notesCount: Int
    let notesMark: AnyView
    let resume: [LibraryDocument]
    let folders: [LibraryFolderLayout.Tile]
    let monitor: Bool
    /// Accueil complet : pas de recherche, qui montre ses résultats sans défiler.
    let full: Bool
    let dashboardIcon: String
    /// Temps lu aujourd'hui dans cet espace, écrit sous l'icône du tableau de bord.
    let readToday: String

    let review: () -> Void
    let dictionary: () -> Void
    /// `nil` : commande absente de cet espace ou de ce mode.
    let lexicon: (() -> Void)?
    let translator: (() -> Void)?
    let study: (() -> Void)?
    let notes: () -> Void
    let conversations: (() -> Void)?
    let dashboard: () -> Void
    let dashboardGone: () -> Void
    let trash: () -> Void
    let settings: () -> Void
    let show: (LibrarySpace) -> Void
    let newFolder: () -> Void
    let toggleSelecting: (() -> Void)?
    let importFiles: () -> Void
    let importDrive: () -> Void
    let merge: () -> Void
    let imagesToPDF: (() -> Void)?
    let openFolder: (LibraryFolder) -> Void
    let folderMenu: (LibraryFolder) -> AnyView
}

extension View {
    func homePanel(_ skin: HomeSkin, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(skin.panel)).background(shape.stroke(skin.ring ?? .clear, lineWidth: Atelier.border(10)))
            .overlay { shape.strokeBorder(skin.edge, lineWidth: Atelier.border(1)).allowsHitTesting(false) }
            .overlay { if let line = skin.innerLine { shape.strokeBorder(line, lineWidth: Atelier.border(1)).padding(5).allowsHitTesting(false) } }
    }
}

/// Commande à texte : onglet, filtre, espace ou action principale.
struct HomeCommand: View {
    let skin: HomeSkin
    let title: String
    var icon: String?
    var count = 0
    var selected = false
    var padding: CGFloat = 12
    let action: () -> Void

    var body: some View {
        Button(action: action) { HomeCommandLabel(skin: skin, title: title, icon: icon, count: count, selected: selected, padding: padding) }
            .buttonStyle(PressScale())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct HomeCommandLabel: View {
    let skin: HomeSkin
    let title: String
    var icon: String?
    var count = 0
    var selected = false
    var padding: CGFloat = 12

    var body: some View {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon) }
            Text(verbatim: title).lineLimit(1).fixedSize()
            if count > 0 { HomeBadge(text: "\(count)") }
        }
        .font(skin.commandFont ?? Atelier.font(14, weight: .semibold))
        .padding(.horizontal, padding).frame(minWidth: 44, minHeight: 44)
        .foregroundStyle(selected ? skin.selectedInk : skin.ink)
        .background { if selected { RoundedRectangle(cornerRadius: skin.radius, style: .continuous).fill(skin.selectedFill) } }
        .contentShape(Rectangle())
    }
}

/// Commande à icône seule ; `framed` : sur son propre fond.
struct HomeIcon: View {
    let skin: HomeSkin
    let icon: String
    let label: String
    var framed = false
    var selected = false
    /// Petit texte sous l'icône, dans la même place : la barre ne s'élargit pas.
    var caption: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(Atelier.font(caption == nil ? 16 : 14, weight: .semibold))
                if let caption { Text(verbatim: caption).font(Atelier.font(11, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6) }
            }
                .frame(width: 44, height: 44)
                .foregroundStyle(selected ? skin.selectedInk : skin.ink)
                .background { if selected { RoundedRectangle(cornerRadius: skin.radius, style: .continuous).fill(skin.selectedFill) } }
                .modifier(Framed(skin: skin, on: framed && !selected))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private struct Framed: ViewModifier {
        let skin: HomeSkin
        let on: Bool
        func body(content: Content) -> some View {
            if on { content.homePanel(skin, radius: skin.radius) } else { content }
        }
    }
}

/// Habillage des accueils sans mise en page propre (Koï et les thèmes à colonne) : les couleurs du thème affiché.
extension HomeSkin {
    static var current: HomeSkin {
        let plain = { (color: Color) in LinearGradient(colors: [color], startPoint: .top, endPoint: .bottom) }
        return HomeSkin(ink: Atelier.textPrimary, secondary: Atelier.textSecondary, selectedFill: plain(Atelier.Tint.japanese),
                        selectedInk: Atelier.onAccentInk, badge: Atelier.Tint.japanese, panel: plain(Atelier.surfaceHigh),
                        edge: plain(Theme.current.separator), progress: plain(Atelier.Tint.read), track: Atelier.surface,
                        radius: Atelier.corner(22, height: 44), coverRadius: 0)
    }
}

/// Les trois blocs que NOxygen59 veut au même endroit dans tous les thèmes et les deux espaces (17/12/2026) : espaces à
/// gauche, outils d'étude puis commandes de l'app à droite, Réglages dans le coin. Fixe : la liste défile dessous.
struct HomeBar: View {
    /// Haut de la barre sous le bord de l'écran, et place qu'elle prend dans la page.
    static let top: CGFloat = 28, height: CGFloat = 52, room: CGFloat = 62
    static let margin: CGFloat = 24

    let content: HomeContent
    let skin: HomeSkin
    /// Cartes à revoir, même en Manga : la place de la pilule est mesurée pareil dans les deux espaces.
    let reviews: Int

    var body: some View {
        // Les mots d'abord, puis les outils en icônes, puis les espaces aussi (texte agrandi d'iOS).
        ViewThatFits(in: .horizontal) {
            row(tabs: false, spaces: false)
            row(tabs: true, spaces: false)
            row(tabs: true, spaces: true)
        }
        .frame(height: Self.height).padding(.horizontal, Self.margin)
    }

    private func row(tabs icons: Bool, spaces short: Bool) -> some View {
        HStack(spacing: 12) {
            pill { HomeSpaces(content: content, skin: skin, icons: short) }
            Spacer(minLength: 0)
            // Pilule entière mesurée mais cachée : en Manga, Notes garde sa place et la barre le même choix mots ou icônes.
            ZStack(alignment: .trailing) {
                pill { HomeTabs(content: content, skin: skin, icons: icons, study: true, reviews: reviews) }.hidden()
                pill { HomeTabs(content: content, skin: skin, icons: icons, study: content.reviewCount != nil, reviews: reviews) }
            }
            // Place de Conversations gardée quand le mode propriétaire est fermé : les autres blocs ne bougent pas.
            pill { HomeSystem(content: content, skin: skin) }.padding(.leading, content.conversations == nil ? 46 : 0)
        }
    }

    private func pill<Content: View>(@ViewBuilder _ inside: () -> Content) -> some View {
        let radius = skin.radius > 0 ? skin.radius + 4 : 0
        return inside().fixedSize().padding(4).homePanel(skin, radius: radius)
            // Certains panneaux laissent voir leur fond : la liste qui passe dessous resterait lisible à travers.
            .background(Atelier.canvas, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Révisions, Dictionnaire, Mes mots, Traducteur, Étudier, Notes ; en Manga, Notes seulement. Le dictionnaire est le cahier
/// (`LexiconView`), « Mes mots » la liste des mots gardés et cherchés (`DictionarySearchView`) : noms demandés le 29/12/2026.
private struct HomeTabs: View {
    let content: HomeContent
    let skin: HomeSkin
    let icons: Bool
    let study: Bool
    let reviews: Int
    var body: some View {
        HStack(spacing: 2) {
            if study {
                tab("rectangle.stack.badge.play", String(localized: "Révisions"), reviews, content.review)
                tab("character.book.closed.ja", String(localized: "Dictionnaire"), 0, content.lexicon ?? {})
                tab("star", String(localized: "Mes mots"), 0, content.dictionary)
                tab("character.bubble", String(localized: "Traducteur"), 0, content.translator ?? {})
                tab("graduationcap", String(localized: "Étudier"), 0, content.study ?? {})
            }
            tab("note.text", String(localized: "Notes"), content.notesCount, content.notes)
                .overlay(alignment: .topTrailing) { content.notesMark.scaleEffect(0.75).allowsHitTesting(false) }
        }
    }

    @ViewBuilder private func tab(_ icon: String, _ title: String, _ count: Int, _ action: @escaping () -> Void) -> some View {
        if icons {
            HomeIcon(skin: skin, icon: icon, label: count > 0 ? title + ", \(count)" : title, action: action)
                .overlay(alignment: .topTrailing) { if count > 0 { HomeBadge(text: "\(count)").scaleEffect(0.9).offset(x: 3).allowsHitTesting(false) } }
        } else {
            HomeCommand(skin: skin, title: title, count: count, action: action)
        }
    }
}

/// Conversations, tableau de bord, corbeille, réglages.
private struct HomeSystem: View {
    let content: HomeContent
    let skin: HomeSkin
    var body: some View {
        HStack(spacing: 2) {
            if let conversations = content.conversations {
                HomeIcon(skin: skin, icon: "bubble.left.and.bubble.right", label: String(localized: "Conversations"), action: conversations)
            }
            HomeIcon(skin: skin, icon: content.dashboardIcon, label: String(localized: "Tableau de bord") + ", " + content.readToday,
                     caption: content.readToday, action: content.dashboard)
                .onDisappear(perform: content.dashboardGone)
            HomeIcon(skin: skin, icon: "trash", label: content.trashCount == 0
                     ? String(localized: "Corbeille") : String(localized: "Corbeille") + ", \(content.trashCount)", action: content.trash)
                .overlay(alignment: .topTrailing) {
                    if content.trashCount > 0 {
                        HomeBadge(text: TrashReminder.badge(content.trashCount)).scaleEffect(0.9).offset(x: 3).allowsHitTesting(false)
                    }
                }
            HomeIcon(skin: skin, icon: "gearshape", label: String(localized: "Réglages"), action: content.settings)
        }
    }
}

/// Titre de la liste, filtres et outils d'un accueil : une ligne, ou deux sans la place (recherche ouverte).
struct HomeToolbar<Caption: View>: View {
    let content: HomeContent
    let skin: HomeSkin
    @Binding var searching: Bool
    @ViewBuilder let caption: () -> Caption
    var body: some View {
        let tools = HomeTools(content: content, skin: skin, searching: $searching)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { caption(); HomeFilters(content: content, skin: skin); Spacer(minLength: 12); tools }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) { caption(); HomeFilters(content: content, skin: skin) }
                tools
            }
        }
    }
}

/// Tous, En cours, Drive.
struct HomeFilters: View {
    let content: HomeContent
    let skin: HomeSkin
    var body: some View {
        HStack(spacing: 2) {
            item(.all, String(localized: "Tous"))
            item(.inProgress, String(localized: "En cours"))
            item(.drive, String(localized: "Drive"))
        }
    }

    private func item(_ value: LibraryView.Filter, _ title: String) -> some View {
        HomeCommand(skin: skin, title: title, selected: content.filter.wrappedValue == value) { content.filter.wrappedValue = value }
    }
}

/// Livres & Manuels, Manga.
private struct HomeSpaces: View {
    let content: HomeContent
    let skin: HomeSkin
    let icons: Bool
    var body: some View {
        HStack(spacing: 4) {
            item(.study, String(localized: "Livres & Manuels"), "books.vertical", content.studyCount)
            item(.manga, String(localized: "Manga"), "book", content.mangaCount)
        }
    }

    @ViewBuilder private func item(_ value: LibrarySpace, _ title: String, _ icon: String, _ count: Int) -> some View {
        let on = content.space == value
        if icons {
            HomeIcon(skin: skin, icon: icon, label: title, selected: on) { content.show(value) }
        } else {
            HomeCommand(skin: skin, title: "\(title) · \(count)", selected: on) { content.show(value) }
        }
    }
}

/// Recherche (une loupe, puis son champ), nouveau dossier, sélection, import.
struct HomeTools: View {
    let content: HomeContent
    let skin: HomeSkin
    /// Gardé par l'en-tête : dans un `ViewThatFits`, chaque disposition aurait le sien, et le champ se refermerait aussitôt.
    @Binding var searching: Bool
    @FocusState private var focused: Bool

    private var open: Bool { searching || !content.search.wrappedValue.isEmpty }

    var body: some View {
        HStack(spacing: 6) {
            if open {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    TextField("Rechercher", text: content.search).focused($focused).submitLabel(.search)
                    Button {
                        content.search.wrappedValue = ""
                        searching = false
                    } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(PressScale()).accessibilityLabel("Fermer la recherche")
                }
                .font(Atelier.font(14, weight: .medium)).foregroundStyle(skin.ink)
                .padding(.leading, 14).frame(width: 200, height: 44).homePanel(skin, radius: skin.radius)
                .onAppear { focused = searching }
            } else {
                HomeIcon(skin: skin, icon: "magnifyingglass", label: String(localized: "Rechercher"), framed: true) { searching = true }
            }
            HomeIcon(skin: skin, icon: "folder.badge.plus", label: String(localized: "Nouveau dossier"), framed: true, action: content.newFolder)
            if let toggle = content.toggleSelecting {
                HomeIcon(skin: skin, icon: content.selecting ? "checkmark" : "checklist",
                         label: content.selecting ? String(localized: "Terminé") : String(localized: "Sélectionner"),
                         framed: true, selected: content.selecting, action: toggle)
            }
            Menu {
                Button(action: content.importFiles) { Label("Fichiers", systemImage: "folder") }
                Button(action: content.importDrive) { Label("Google Drive", systemImage: "externaldrive.badge.icloud") }
                Divider()
                Button(action: content.merge) { Label("Fusionner des PDF", systemImage: "doc.on.doc") }
                if let images = content.imagesToPDF {
                    Button(action: images) { Label("Images vers PDF", systemImage: "photo.on.rectangle.angled") }
                }
            } label: {
                HomeCommandLabel(skin: skin, title: String(localized: "Importer"), icon: "plus", selected: true, padding: 16).fixedSize()
            }
            // Un menu garde sinon sa largeur d'avant quand la recherche s'ouvre : « Impor ».
            .fixedSize().id(open)
        }
    }
}

/// Dossiers de l'espace, sur une ligne qui défile.
struct HomeFolders: View {
    let content: HomeContent
    let skin: HomeSkin
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text(verbatim: String(localized: "Dossiers") + " · \(content.folders.count)").textCase(.uppercase)
                    .font(Atelier.font(13, weight: .heavy)).tracking(0.8).foregroundStyle(skin.ink).lineLimit(1).fixedSize()
                    .padding(.trailing, 4)
                ForEach(content.folders) { tile in
                    Button { content.openFolder(tile.folder) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "folder")
                            Text(verbatim: tile.folder.name).lineLimit(1).frame(maxWidth: 220).fixedSize()
                            Text(verbatim: "\(tile.documents.count)").foregroundStyle(skin.secondary)
                        }
                        .font(Atelier.font(13, weight: .semibold)).foregroundStyle(skin.ink)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .homePanel(skin, radius: skin.radius).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .appContextMenu(isEnabled: !content.selecting) { content.folderMenu(tile.folder) }
                }
            }
        }
    }
}

/// Progression d'une lecture, aux couleurs du thème.
struct HomeSkinProgress: View {
    let skin: HomeSkin
    let value: Double
    var height: CGFloat = 4
    var body: some View {
        GeometryReader { geo in
            Capsule().fill(skin.track)
            Capsule().fill(skin.progress).frame(width: max(height, geo.size.width * value))
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

extension LibraryDocument {
    var readingProgress: Double { Double(min(lastPageIndex + 1, pageCount)) / Double(max(pageCount, 1)) }
}

/// Nombre composé avec des chiffres en image : police Anybody, absente d'iOS. Sans les images, la police de titre du thème.
struct GlyphNumber: View {
    let value: Int
    let size: CGFloat
    let color: Color
    var body: some View {
        let glyphs = String(value).map { ThemeArt.image("anybody-\($0).png", width: 60) }
        Group {
            if glyphs.contains(where: { $0 == nil }) {
                Text(verbatim: "\(value)").font(Atelier.display(size)).lineLimit(1).fixedSize()
            } else {
                HStack(spacing: 0) {
                    ForEach(glyphs.indices, id: \.self) { index in
                        if let glyph = glyphs[index] {
                            Image(uiImage: glyph).renderingMode(.template).resizable().scaledToFit().frame(height: size * 1.1)
                        }
                    }
                }
            }
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: "\(value)"))
    }
}

/// Texte fixe en image, dans la langue de l'app ; sans image (chinois, copie publique), `fallback`.
struct GlyphText<Fallback: View>: View {
    let file: String
    let text: String
    let height: CGFloat
    var template = false
    @ViewBuilder let fallback: () -> Fallback
    static var language: String { String((Bundle.main.preferredLocalizations.first ?? "fr").prefix(2)) }
    var body: some View {
        if let image = ThemeArt.image(file, width: height * 4) {
            Image(uiImage: image).renderingMode(template ? .template : .original).resizable().scaledToFit().frame(height: height)
                .accessibilityLabel(Text(verbatim: text))
        } else {
            fallback()
        }
    }
}

/// Étoile à quatre branches creusées.
struct HomeSparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY), r = rect.width / 2, k = r * 0.14
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        return path
    }
}

/// Document avec son rang dans sa section, pour les cartes qui le montrent.
struct RankedDocument: Identifiable {
    let index: Int
    let document: LibraryDocument
    var id: String { document.id }
}

extension Array where Element == LibraryDocument {
    /// Les documents dans l'ordre affiché, chacun avec son rang.
    var ranked: [RankedDocument] { enumerated().map { RankedDocument(index: $0.offset, document: $0.element) } }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// Aperçu non persistant. La palette et les panneaux appartiennent au thème actif.
private extension View {
    @ViewBuilder func sessionBox(_ skin: HomeSkin, _ botanical: Bool, _ color: Color) -> some View {
        if botanical {
            background(Herbier.plate)
                .overlay { Rectangle().strokeBorder(Herbier.navy, lineWidth: Atelier.border(2)) }
                .background { color.offset(x: 9, y: 9) }
        } else {
            floatingPanel(skin, radius: min(skin.radius, 26))
        }
    }

    /// Les livres passent derrière ces panneaux : sous un fond presque transparent (Tokyo, Aquarelle), leurs titres se
    /// mêleraient au texte. La couleur de la page est posée dessous, de la même forme.
    func floatingPanel(_ skin: HomeSkin, radius: CGFloat) -> some View {
        homePanel(skin, radius: radius).background(Atelier.canvas, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct SessionPreview: View {
    @EnvironmentObject private var model: AppModel
    let content: HomeContent
    let width: CGFloat
    let skin: HomeSkin
    let botanical: Bool
    private func heading(_ size: CGFloat) -> Font {
        botanical ? Herbier.rockwell(size) : Atelier.font(size, weight: .bold)
    }

    @Binding var compactSession: Bool
    @AppStorage("home.session.cards") private var showCards = true
    @AppStorage("home.session.notes") private var showNotes = true
    @State private var showOthers = false
    @Environment(\.locale) private var locale

    private func caption(_ fr: String, _ en: String) -> String {
        locale.identifier.hasPrefix("fr") ? fr : en
    }

    private func shortcut(_ title: String, detail: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if width >= 1060 { Image(systemName: icon).font(Atelier.font(25, weight: .semibold)).foregroundStyle(tint) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title).font(heading(21)).foregroundStyle(tint)
                    Text(verbatim: detail).font(Atelier.font(15, weight: .medium)).foregroundStyle(skin.ink)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(tint)
            }
            .padding(.horizontal, 20).frame(maxHeight: .infinity)
            .sessionBox(skin, botanical, tint).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }

    private func session(_ document: LibraryDocument, count: Int) -> some View {
        HStack(spacing: width < 1060 ? 12 : 22) {
            // « Fermer » est à côté du bouton du livre, jamais dedans : un bouton dans un bouton ne reçoit pas son toucher.
            HStack(spacing: 14) {
                Button { model.openDocumentId = document.id } label: {
                    HStack(spacing: 18) {
                        if width >= 950 { ResumeCover(document: document, width: 54, height: 74, radius: skin.coverRadius, marksOpen: false) }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(verbatim: caption("Reprendre", "Continue")).font(heading(20)).foregroundStyle(botanical ? Herbier.blue : skin.ink)
                                Spacer(minLength: 6)
                                Text(verbatim: ResumeRow.pages(document)).font(Atelier.font(14, weight: .semibold))
                            }
                            .lineLimit(1).minimumScaleFactor(0.7)
                            Text(verbatim: document.title).font(.custom("HiraginoSans-W7", size: 20)).lineLimit(1).minimumScaleFactor(0.8)
                            HomeSkinProgress(skin: skin, value: document.readingProgress, height: 5)
                        }
                    }
                    .foregroundStyle(skin.ink).frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                ResumeCloseButton(skin: skin, document: document)
                Button { model.openDocumentId = document.id } label: {
                    Image(systemName: "play.fill").foregroundStyle(skin.selectedInk).frame(width: 44, height: 44).background(skin.selectedFill, in: Circle())
                }
                .buttonStyle(PressScale()).accessibilityHidden(true)
            }
            .padding(.horizontal, 20).frame(maxHeight: .infinity)
            .sessionBox(skin, botanical, botanical ? Herbier.blue : skin.ink)
            if showCards {
                shortcut(caption("Révisions", "Reviews"),
                         detail: count == 0 ? caption("À jour", "All caught up") : "\(count) " + HomeDock.reviewLabel(count),
                         icon: "rectangle.stack", tint: botanical ? Herbier.red : skin.ink, action: content.review).frame(width: width < 1060 ? 182 : 260)
            }
            if showNotes {
                shortcut("Notes", detail: content.notesCount == 0 ? caption("Voir mes notes", "View notes") : caption("\(content.notesCount) à revoir", "\(content.notesCount) to review"),
                         icon: "note.text", tint: botanical ? Herbier.green : skin.ink, action: content.notes).frame(width: width < 1060 ? 164 : 250)
            }
        }
        .frame(height: 110).padding(.trailing, 9).padding(.bottom, 9)
    }

    /// Les autres livres ouverts ou en cours : l'accueil compact n'en montre qu'un, et « Fermer » manquait pour eux.
    private func othersButton(_ others: [LibraryDocument]) -> some View {
        Button { showOthers = true } label: {
            Label("Autres livres · \(others.count)", systemImage: "books.vertical")
                .font(Atelier.font(15, weight: .semibold)).foregroundStyle(skin.ink)
                .padding(.horizontal, 14).frame(height: 44).floatingPanel(skin, radius: min(22, skin.radius)).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        // Dernier livre retiré : le bouton part fenêtre ouverte, et elle se rouvrirait seule à son retour.
        .onDisappear { showOthers = false }
        .appPopover(isPresented: $showOthers) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(others) { document in
                        HStack(spacing: 14) {
                            Button { showOthers = false; model.openDocumentId = document.id } label: {
                                HStack(spacing: 14) {
                                    ResumeCover(document: document, width: 34, height: 46, radius: 4)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: document.title).font(Atelier.font(16, weight: .semibold)).lineLimit(1)
                                            .foregroundStyle(Atelier.textPrimary)
                                        HStack(spacing: 5) {
                                            if model.tabs.ids.contains(document.id) { Text("Ouvert") } else { Text("En cours") }
                                            Text(verbatim: "· " + ResumeRow.pages(document))
                                        }
                                        .font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScale())
                            .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                            ResumeCloseButton(skin: .current, document: document)
                        }
                        .frame(height: Self.otherHeight)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 6)
            }
            .frame(width: 480, height: min(CGFloat(others.count), 6) * Self.otherHeight + 12)
            .background(Atelier.canvas).preferredColorScheme(Theme.current.colorScheme)
        }
    }

    private static let otherHeight: CGFloat = 70

    private func bar(_ others: [LibraryDocument]) -> some View {
        HStack(spacing: 10) {
            if compactSession, !others.isEmpty { othersButton(others) }
            customize
        }
    }

    private var customize: some View {
        Menu {
            Toggle(caption("Accueil compact", "Compact home"), isOn: $compactSession)
            if compactSession {
                Toggle(caption("Révisions", "Reviews"), isOn: $showCards)
                Toggle("Notes", isOn: $showNotes)
            }
        } label: {
            Label(caption("Personnaliser", "Customize"), systemImage: "slider.horizontal.3")
                .font(Atelier.font(15, weight: .semibold)).foregroundStyle(skin.ink)
                .padding(.horizontal, 14).frame(height: 44).floatingPanel(skin, radius: min(22, skin.radius))
        }
    }

    var body: some View {
        if width >= 760, let document = content.resume.first, let count = content.reviewCount {
            VStack(alignment: .trailing, spacing: 6) {
                bar(Array(content.resume.dropFirst()))
                if compactSession { session(document, count: count) }
            }
        }
    }
}
#endif
