// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import OCRKit
import SwiftUI
import UniformTypeIdentifiers

/// Réglage propriétaire (PLAN-MODLOC-001, E2 ; DEC-02 = A) : importer un modèle MLX choisi dans Fichiers, le voir et le
/// supprimer. Affiché seulement en mode propriétaire déverrouillé. Vérification, déplacement (copie si iOS l'impose) et
/// tout-ou-rien : `LocalModels` (testé sur Mac). Travail sur le disque hors du fil principal.
struct LocalModelsSection: View {
    @State private var models: [LocalModels.Info] = []
    @State private var choosing = false
    @State private var working = false
    /// PLAN-DIAG-001 E3 tranche 8 (AV-DIAG-009) : retour d'action, résultat du nettoyage et état de lecture, composés par
    /// `LocalModels.SectionNotice` (testé sur Mac).
    @State private var notice = LocalModels.SectionNotice()
    @State private var deleting: LocalModels.Info?

    private var root: URL { ModelStore.shared.root }
    /// Revue R2 E2 (C1) : le nettoyage des imports interrompus se fait une seule fois par lancement, avant tout import
    /// de cette session : jamais pendant une copie en cours.
    @MainActor private static var cleanedThisLaunch = false
    /// Dossier visible dans Fichiers (« Sur mon iPad › Kyōkasho ») pour un dossier rendu après une app tuée (C4).
    private static var recoveryFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Modèles récupérés", isDirectory: true)
    }

    var body: some View {
        Section {
            ForEach(models) { info in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: info.name)
                    Text(verbatim: "\(info.modelType) · \(ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button(role: .destructive) { deleting = info } label: { Label("Supprimer", systemImage: "trash") }.tint(.red)
                }
                .contextMenu {
                    Button(role: .destructive) { deleting = info } label: { Label("Supprimer", systemImage: "trash") }
                }
            }
            Button { choosing = true } label: {
                Label(working ? String(localized: "Import en cours…") : String(localized: "Importer un modèle MLX…"),
                      systemImage: "square.and.arrow.down")
            }
            .disabled(working)
            if working { ProgressView() }
            if let shown = notice.text { Text(shown).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Modèles importés")
        } footer: {
            Text("Choisis le dossier d'un modèle MLX de la famille Qwen3.5. Il est vérifié, puis déplacé dans l'app (pas de double place) ; copié seulement si iOS refuse le déplacement. Il apparaît ensuite dans le choix du modèle du chat.")
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { Task { await importFolder(url) } }
        }
        .confirmationDialog(String(localized: "Supprimer ce modèle ?"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { if let deleting { Task { await delete(deleting) } } }
        } message: {
            Text("Ses fichiers sont effacés de l'iPad. Les conversations sont gardées.")
        }
        .task {
            let first = !Self.cleanedThisLaunch
            Self.cleanedThisLaunch = true
            await reload(cleaning: first)
        }
    }

    private func importFolder(_ url: URL) async {
        working = true
        notice.startAction()
        defer { working = false }
        let root = root
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(LocalModels.Info, LocalModels.Method), Error> in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return Result { try LocalModels.install(url, into: root) }
        }.value
        switch result {
        case .success(let (info, method)):
            notice.action = method == .moved
                ? String(localized: "« \(info.name) » importé (déplacé dans l'app).")
                : String(localized: "« \(info.name) » importé (copié : iOS n'a pas permis de le déplacer ; tu peux effacer l'original).")
        case .failure(let error):
            notice.action = String(localized: "Import refusé : \(error.localizedDescription)")
        }
        await reload(cleaning: false)
    }

    private func delete(_ info: LocalModels.Info) async {
        let root = root
        let directory = root.appendingPathComponent(info.id, isDirectory: true)
        // Revue R2 E2 (C12) : jamais effacé pendant qu'il répond ou se charge.
        let status = await GLMOCREngine.status()
        if (status.loaded == directory && status.inUse) || status.loading == directory {
            notice.action = String(localized: "Ce modèle est en cours d'utilisation : ferme le chat, puis supprime-le.")
            return
        }
        // Comme pour un modèle officiel : déchargé avant d'effacer ses fichiers.
        await GLMOCREngine.unload(directory: directory)
        do { try LocalModels.delete(info.id, in: root) } catch { notice.action = error.localizedDescription }
        await reload(cleaning: false)
    }

    private func reload(cleaning: Bool) async {
        let root = root
        let (cleanup, listed) = await Task.detached(priority: .utility) {
            // Nettoyage d'abord (une préparation récupérée n'est pas un modèle), puis la liste.
            (cleaning ? LocalModels.removeLeftoversReport(in: root, recoverTo: Self.recoveryFolder) : (recovered: [], incomplete: false),
             LocalModels.installedReport(in: root))
        }.value
        models = listed.infos
        // Le chat et les réglages lisent la liste des modèles installés : elle suit l'import et la suppression (E3).
        ModelDownloads.shared.refresh()
        // Résultat du nettoyage : seulement quand il a eu lieu (une fois par lancement), jamais recalculé ensuite.
        notice.reloaded(cleaned: cleaning ? cleanup : nil, unreadable: listed.unreadable)
    }
}

