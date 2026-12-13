// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import OCRKit
import ReaderCore
import SwiftUI

/// Rangée « Reprendre » de la nouvelle présentation de l'accueil (PLAN-REFONTE-001, E3) : livres ouverts dans un onglet,
/// puis livres en cours de l'espace affiché, trois au plus. Remplace la petite puce « Ouverts » ; ✕ ferme l'onglet
/// comme avant (`closeTab`) ou, pour un livre seulement en cours, le retire de Reprendre ; Reprendre rouvre le livre à sa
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
    /// avec l'ancien bandeau), puis les livres en cours de l'espace affiché jusqu'à `limit` cartes, sauf ceux retirés
    /// par ✕ à leur page actuelle.
    static func documents(tabs: [String], all: [LibraryDocument], manga: Bool, limit: Int = 3,
                          dismissed: [String: Int] = dismissed()) -> [LibraryDocument] {
        let open = tabs.compactMap { id in all.first { $0.id == id } }
        let inProgress = all.filter { doc in
            doc.isInMangaSpace == manga && !tabs.contains(doc.id)
                && doc.lastPageIndex > 0 && doc.lastPageIndex < doc.pageCount - 1
                && dismissed[doc.id] != doc.lastPageIndex
        }
        return open + inProgress.prefix(max(0, limit - open.count))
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
    @AppStorage("library.resumeCollapsed") private var collapsed = false

    private var items: [LibraryDocument] {
        Self.documents(tabs: model.tabs.ids, all: model.documents, manga: space == .manga, dismissed: Self.dismissed(dismissedRaw))
    }

    /// Titre de la pastille repliée : coupé ici, une largeur maximale ne tronque pas dans une rangée qui défile.
    static func shortTitle(_ title: String, limit: Int = 14) -> String {
        title.count > limit ? title.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    /// ✕ d'une carte : ferme l'onglet d'un livre ouvert ; retire de Reprendre un livre seulement en cours.
    private func remove(_ document: LibraryDocument) {
        if model.tabs.ids.contains(document.id) { model.closeTab(document.id); return }
        var all = Self.dismissed(dismissedRaw).filter { id, _ in model.documents.contains { $0.id == id } }
        all[document.id] = document.lastPageIndex
        dismissedRaw = all.map { "\($0.key):\($0.value)" }.sorted().joined(separator: ",")
    }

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
                    // Couverture et titre court (NOxygen59, 13/12/2026) : l'initiale seule confondait deux livres en « R ».
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(items) { document in
                                Button { model.openDocumentId = document.id } label: {
                                    HStack(spacing: 8) {
                                        ResumeCover(document: document, width: 27, height: 36, radius: 4)
                                        Text(verbatim: Self.shortTitle(document.title)).font(Atelier.font(13, weight: .semibold))
                                            .lineLimit(1).fixedSize().foregroundStyle(Atelier.textPrimary)
                                    }
                                    .padding(.leading, 8).padding(.trailing, 14).frame(minHeight: 48)
                                    .background(Atelier.surfaceHigh, in: Capsule())
                                    // Demande du 24/11 : petite pastille bleue = livre encore ouvert dans un onglet.
                                    .overlay(alignment: .topTrailing) {
                                        if model.tabs.ids.contains(document.id) {
                                            Circle().fill(Color(.systemBlue)).frame(width: 12, height: 12)
                                                .overlay(Circle().stroke(Atelier.canvas, lineWidth: Atelier.border(2)))
                                                .offset(x: -3, y: 1)
                                        }
                                    }
                                }
                                .buttonStyle(PressScale())
                                .contextMenu {
                                    Button(role: .destructive) { remove(document) } label: {
                                        model.tabs.ids.contains(document.id)
                                            ? Label("Fermer l'onglet", systemImage: "xmark")
                                            : Label("Retirer de Reprendre", systemImage: "xmark")
                                    }
                                }
                                .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                            }
                        }
                    }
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

/// Même vignette pour Reprendre et les en-têtes de conversations.
struct ResumeCover: View {
    @EnvironmentObject private var model: AppModel
    let document: LibraryDocument
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    var readOnly = false
    @State private var image: UIImage?
    private static let rendering = DispatchQueue(label: "kyokasho.conversations.cover", qos: .utility)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.corner(radius), style: .continuous)
        shape.fill(Atelier.surfaceHigh)
            .frame(width: width, height: height)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
            }
            .clipShape(shape)
            .onAppear(perform: load)
            .onChange(of: document.id) { _ in load() }
    }

    private func load() {
        if let cached = model.thumbnails.cached(documentId: document.id, page: 0, width: 400) {
            image = cached
            return
        }
        let id = document.id, url = model.storage.url(for: id)
        if readOnly {
            // À froid, thumbnail() écrirait un JPEG. Même rendu, sans alimenter le cache disque.
            Self.rendering.async {
                guard let pdf = CGPDFDocument(url as CFURL) else { return }
                do {
                    let cover = try PageRenderer.thumbnail(document: pdf, pageIndex: 0, width: 400)
                    DispatchQueue.main.async { image = UIImage(cgImage: cover) }
                } catch {
                    Diagnostics.failure("conversation_couverture", zone: .bibliotheque, error: error, documentId: id)
                }
            }
            return
        }
        model.thumbnails.thumbnail(documentId: id, fileURL: url, page: 0, width: 400) { image = $0 }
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
                Text(verbatim: "p. \(document.pageLabel(document.lastPageIndex)) / \(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(12).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                ProgressView(value: progress).tint(NewLayoutInk.accent)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    NewLayoutPillButton(icon: nil, title: String(localized: "Reprendre"), active: true, selectable: false, action: resume)
                        .accessibilityLabel(Text("Reprendre « \(document.title) »"))
                    Spacer(minLength: 0)
                    // ✕ sur chaque carte, à côté de Reprendre (recette 1.6.4, point 3).
                    Button(action: close) {
                        // Demande du 24/11 : rouge tant que l'onglet est ouvert (même lecteur déchargé de la mémoire,
                        // `isOpen` ne lit que les onglets) ; gris une fois l'onglet fermé, le livre restant en cours.
                        Image(systemName: "xmark").font(Atelier.font(12, weight: .bold))
                            .frame(width: 32, height: 32).foregroundStyle(isOpen ? Color(.systemRed) : Atelier.textSecondary)
                            .background(Atelier.surfaceHigh, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScale())
                    .accessibilityLabel(isOpen ? Text("Fermer l'onglet") : Text("Retirer de Reprendre"))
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
