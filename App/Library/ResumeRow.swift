// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Rangée « Reprendre » de la nouvelle présentation de l'accueil (PLAN-REFONTE-001, E3) : livres ouverts dans un onglet,
/// puis livres en cours de l'espace affiché, trois au plus. Remplace la petite puce « Ouverts ». Livre ouvert :
/// « Fermer » ferme son onglet (`closeTab`) ; livre seulement en cours : ✕ le retire de Reprendre. Reprendre rouvre le livre à sa
/// dernière page (`openDocumentId`).
struct ResumeRow: View {
    @EnvironmentObject private var model: AppModel
    let space: LibrarySpace

    /// Livres en cours retirés de Reprendre par leur ✕ (recette 1.6.4) : `id:page` séparés par des virgules. Un livre
    /// revient dès que sa page change (on l'a relu) ; rien d'autre n'est modifié (ni le livre, ni sa progression).
    static let dismissedKey = "library.resumeDismissed"

    static func dismissed(_ raw: String = UserDefaults.standard.string(forKey: dismissedKey) ?? "") -> [String: Int] {
        Dictionary(raw.split(separator: ",").compactMap { item -> (String, Int)? in
            let parts = item.split(separator: ":")
            guard parts.count == 2, let page = Int(parts[1]) else { return nil }
            return (String(parts[0]), page)
        }, uniquingKeysWith: { _, last in last })
    }

    /// Documents à reprendre : **tous** les onglets ouverts (les deux espaces, pour pouvoir les fermer d'ici comme
    /// avec l'ancien bandeau) et les livres en cours de l'espace affiché jusqu'à `limit` cartes, sauf ceux retirés
    /// par ✕ à leur page actuelle. L'ordre est celui de la dernière lecture, ouvert ou non : un livre qu'on ferme garde sa
    /// place, sinon le suivant arrivait sous le doigt et « Fermer » les fermait tous (recette 1.8.0). Le dernier
    /// livre fermé d'ici (`lastClosed`) reste donc toujours, même à sa première ou dernière page, ou dans l'autre espace.
    static func documents(tabs: [String], all: [LibraryDocument], manga: Bool, limit: Int = 3,
                          dismissed: [String: Int] = dismissed()) -> [LibraryDocument] {
        let reserved = all.filter { tabs.contains($0.id) || ($0.id == lastClosed && dismissed[$0.id] != $0.lastPageIndex) }
        let inProgress = all.filter { doc in
            doc.isInMangaSpace == manga && !reserved.contains { $0.id == doc.id }
                && doc.lastPageIndex > 0 && doc.lastPageIndex < doc.pageCount - 1
                && dismissed[doc.id] != doc.lastPageIndex
        }
        let kept = Set((reserved + inProgress.prefix(max(0, limit - reserved.count))).map(\.id))
        return all.filter { kept.contains($0.id) }
    }

    private static var lastClosed: String?

    static func pages(_ document: LibraryDocument) -> String {
        "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))"
    }

    /// Rouvrir un livre le remet dans Reprendre (mesure SSH du 24/11 : retiré à sa page, rouvert puis refermé à la même
    /// page, il restait caché). Appelé à chaque ouverture (`AppModel.openDocumentId`).
    static func forgetDismissal(_ id: String, defaults: UserDefaults = .standard) {
        var all = dismissed(defaults.string(forKey: dismissedKey) ?? "")
        guard all.removeValue(forKey: id) != nil else { return }
        defaults.set(all.map { "\($0.key):\($0.value)" }.sorted().joined(separator: ","), forKey: dismissedKey)
    }

    @AppStorage(ResumeRow.dismissedKey) private var dismissedRaw = ""
    /// Rangée repliée en pastilles (retour d'usage du 24/11), gardée d'une ouverture à l'autre.
    static let collapsedKey = "library.resumeCollapsed"
    @AppStorage("library.resumeCollapsed") private var collapsed = false

    private var items: [LibraryDocument] {
        Self.documents(tabs: model.tabs.ids, all: model.documents, manga: space == .manga, dismissed: Self.dismissed(dismissedRaw))
    }

    /// Titre de la pastille repliée : coupé ici, une largeur maximale ne tronque pas dans une rangée qui défile.
    static func shortTitle(_ title: String, limit: Int = 14) -> String {
        title.count > limit ? title.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    /// « Fermer » ou ✕ d'une carte : ferme l'onglet d'un livre ouvert ; retire de Reprendre un livre seulement en cours.
    @MainActor
    static func remove(_ document: LibraryDocument, model: AppModel) {
        if model.tabs.ids.contains(document.id) { lastClosed = document.id; model.closeTab(document.id); return }
        var all = dismissed().filter { id, _ in model.documents.contains { $0.id == id } }
        all[document.id] = document.lastPageIndex
        UserDefaults.standard.set(all.map { "\($0.key):\($0.value)" }.sorted().joined(separator: ","), forKey: dismissedKey)
    }

    private func remove(_ document: LibraryDocument) { Self.remove(document, model: model) }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Text("Reprendre").font(Atelier.font(17, weight: .bold)).foregroundStyle(Atelier.textPrimary)
                    if !collapsed {
                        Text("ouverts et en cours").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                    }
                    // Retour d'usage du 24/11 : rangée repliable ; repliée, une pastille par livre.
                    Button { withAnimation(.easeOut(duration: 0.2)) { collapsed.toggle() } } label: {
                        Image(systemName: collapsed ? "chevron.down" : "chevron.up").font(Atelier.font(13, weight: .bold))
                            .frame(width: 32, height: 32).foregroundStyle(Atelier.textSecondary)
                            .background(Atelier.surfaceHigh, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel(collapsed ? Text("Déplier Reprendre") : Text("Replier Reprendre"))
                }
                if collapsed {
                    ResumePills(items: items)
                } else {
                    // Défile au-delà de trois cartes (beaucoup d'onglets ouverts).
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(items) { document in
                                ResumeCard(document: document, isOpen: model.tabs.ids.contains(document.id),
                                           resume: { model.openDocumentId = document.id },
                                           close: { remove(document) })
                                    .frame(width: 290)  // Retour d'usage du 24/11 : un peu plus petite.
                            }
                        }
                        // Place pour l'ombre des cartes, que le défilement coupe à son bord ; reprise dehors.
                        .padding(.vertical, 20).padding(.horizontal, LibraryView.shadowRoom)
                    }
                    .padding(.vertical, -14).padding(.horizontal, 2 - LibraryView.shadowRoom)
                }
            }
        }
    }
}

/// Reprendre replié : une pastille par livre, couverture et titre court (NOxygen59, 13/12/2026 : l'initiale seule
/// confondait deux livres en « R »). Appui long : fermer ou retirer.
struct ResumePills: View {
    @EnvironmentObject private var model: AppModel
    let items: [LibraryDocument]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { document in
                    Button { model.openDocumentId = document.id } label: {
                        HStack(spacing: 8) {
                            ResumeCover(document: document, width: 27, height: 36, radius: 4)
                            Text(verbatim: ResumeRow.shortTitle(document.title)).font(Atelier.font(13, weight: .semibold))
                                .lineLimit(1).fixedSize().foregroundStyle(Atelier.textPrimary)
                        }
                        .padding(.leading, 8).padding(.trailing, 14).frame(minHeight: 48)
                        .background(Atelier.surfaceHigh, in: Capsule())
                        .overlay(alignment: .topTrailing) {
                            if model.tabs.ids.contains(document.id) { ResumeOpenDot().offset(x: -3, y: 1) }
                        }
                    }
                    .buttonStyle(PressScale())
                    .appContextMenu {
                        Button(role: .destructive) { ResumeRow.remove(document, model: model) } label: {
                            ResumeRemoveLabel(document: document)
                        }
                    }
                    .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                }
            }
        }
    }
}

/// Demande du 24/11 : petite pastille bleue = livre encore ouvert dans un onglet.
private struct ResumeOpenDot: View {
    var body: some View {
        Circle().fill(Color(.systemBlue)).frame(width: 12, height: 12)
            .overlay(Circle().stroke(Atelier.canvas, lineWidth: Atelier.border(2)))
    }
}

/// Appui long sur un livre de Reprendre : le fermer s'il est ouvert, sinon le retirer de la rangée.
struct ResumeRemoveLabel: View {
    @EnvironmentObject private var model: AppModel
    let document: LibraryDocument
    var body: some View {
        if model.tabs.ids.contains(document.id) { Label("Fermer le livre", systemImage: "book.fill") }
        else { Label("Retirer de Reprendre", systemImage: "xmark") }
    }
}

/// Demande de NOxygen59 (17/12/2026) : « Fermer », plein, avec le livre du repère « Ouvert », tant que le livre est ouvert ;
/// la croix n'apparaît qu'une fois le livre fermé et ne fait que le retirer de Reprendre.
struct ResumeCloseButton: View {
    @EnvironmentObject private var model: AppModel
    let skin: HomeSkin
    let document: LibraryDocument

    var body: some View {
        if model.tabs.ids.contains(document.id) {
            HomeCommand(skin: skin, title: String(localized: "Fermer"), icon: "book.fill", selected: true) { ResumeRow.remove(document, model: model) }
                .accessibilityLabel("Fermer le livre")
        } else {
            HomeIcon(skin: skin, icon: "xmark", label: String(localized: "Retirer de Reprendre")) { ResumeRow.remove(document, model: model) }
        }
    }
}

/// Charge la couverture d'un livre, puis celle du suivant quand la vue change de livre.
struct CoverLoading: ViewModifier {
    @EnvironmentObject private var model: AppModel
    let id: String
    @Binding var image: UIImage?
    @State private var wanted = ""

    func body(content: Content) -> some View {
        content
            .onAppear { load(id) }
            // Dans `onChange`, la vue est encore l'ancienne : seul le paramètre donne le nouveau livre.
            .onChange(of: id) { new in
                image = nil
                load(new)
            }
    }

    private func load(_ id: String) {
        wanted = id
        model.thumbnails.thumbnail(documentId: id, fileURL: model.storage.url(for: id), page: 0, width: 400) { if wanted == id { image = $0 } }
    }
}

/// Même vignette pour Reprendre et les en-têtes de conversations.
struct ResumeCover: View {
    @EnvironmentObject private var model: AppModel
    let document: LibraryDocument
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    /// Pastille bleue sur un livre encore ouvert.
    var marksOpen = false
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.corner(radius), style: .continuous)
        shape.fill(Atelier.surfaceHigh)
            .frame(width: width, height: height)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
            }
            .clipShape(shape)
            .overlay(alignment: .topTrailing) {
                if marksOpen, model.tabs.ids.contains(document.id) { ResumeOpenDot().offset(x: 3, y: -3) }
            }
            .modifier(CoverLoading(id: document.id, image: $image))
    }
}

private struct ResumeCard: View {
    let document: LibraryDocument
    let isOpen: Bool
    let resume: () -> Void
    let close: () -> Void

    private var progress: Double {
        Double(min(document.lastPageIndex + 1, document.pageCount)) / Double(max(document.pageCount, 1))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ResumeCover(document: document, width: 66, height: 88, radius: 10)
            VStack(alignment: .leading, spacing: 5) {
                if isOpen {
                    Text("Ouvert").font(Atelier.font(11, weight: .bold)).textCase(.uppercase)
                        .foregroundStyle(NewLayoutInk.accent)
                }
                Text(document.title).font(Atelier.font(14, weight: .semibold)).lineLimit(2)
                    .foregroundStyle(Atelier.textPrimary)
                Text(verbatim: ResumeRow.pages(document))
                    .font(Atelier.font(12).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                ProgressView(value: progress).tint(NewLayoutInk.accent)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    NewLayoutPillButton(icon: nil, title: String(localized: "Reprendre"), active: true, selectable: false, action: resume)
                        .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                    Spacer(minLength: 0)
                    // ✕ sur chaque carte, à côté de Reprendre (recette 1.6.4, point 3).
                    // Livre ouvert (même déchargé de la mémoire) : « Fermer », pas une croix (17/12/2026).
                    Button(action: close) {
                        if isOpen {
                            Label("Fermer", systemImage: "book.fill").font(Atelier.font(12, weight: .bold)).lineLimit(1).fixedSize()
                                .padding(.horizontal, 10).frame(height: 32).foregroundStyle(NewLayoutInk.onAccent)
                                .background(NewLayoutInk.accent, in: Capsule())
                                .frame(height: 44).contentShape(Rectangle())
                        } else {
                            Image(systemName: "xmark").font(Atelier.font(12, weight: .bold))
                                .frame(width: 32, height: 32).foregroundStyle(Atelier.textSecondary)
                                .background(Atelier.surfaceHigh, in: Circle())
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel(isOpen ? Text("Fermer le livre") : Text("Retirer de Reprendre"))
                }
            }
        }
        .padding(12)
        // Hauteur naturelle : dans la rangée qui défile, la carte prenait toute la hauteur offerte (grand vide).
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .newLayoutBar(radius: Atelier.corner(20))
    }
}
