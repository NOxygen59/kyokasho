// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Renommer ou supprimer un classeur ou une étiquette de notes (accord de NOxygen59, 17/12/2026). Volet de l'écran
/// « Notes ». Supprimer ne touche aucune note : elle perd seulement ce classeur ou cette étiquette.
struct NoteGroupsView: View {
    private enum Item: Identifiable {
        case folder(NoteFolder), tag(NoteTag)
        var id: String { switch self { case .folder(let f): return "f-" + f.id; case .tag(let t): return "t-" + t.id } }
        var name: String { switch self { case .folder(let f): return f.name; case .tag(let t): return t.name } }
    }

    let database: AppDatabase
    let folders: [NoteFolder]
    let tags: [NoteTag]
    /// Relit l'écran Notes, qui redonne les listes ; attendu avant de permettre une autre action.
    let onChange: () async -> Void

    @State private var renaming: Item?
    @State private var deleting: Item?
    @State private var name = ""
    @State private var error: String?
    /// Une écriture à la fois, comme `NoteSettingsView`.
    @State private var busy = false

    var body: some View {
        ThemedForm {
            if let error { Text(error).foregroundStyle(.red) }
            Section(String(localized: "Classeurs")) {
                if folders.isEmpty { Text("Aucun classeur").foregroundStyle(Atelier.textSecondary) }
                ForEach(folders) { row(.folder($0), icon: "folder") }
            }
            Section(String(localized: "Étiquettes")) {
                if tags.isEmpty { Text("Aucune étiquette").foregroundStyle(Atelier.textSecondary) }
                ForEach(tags) { row(.tag($0), icon: "tag") }
            }
        }
        .disabled(busy)
        .appAlert("Renommer", isPresented: shown($renaming), presenting: renaming) { item in
            TextField("Nom", text: $name)
            Button("Annuler", role: .cancel) {}
            Button("Renommer") { rename(item, to: name) }
        }
        .appAlert("Supprimer « \(deleting?.name ?? "") » ?", isPresented: shown($deleting), presenting: deleting) { item in
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { delete(item) }
        } message: { item in
            if case .folder = item { Text("Ses notes restent, sans classeur.") } else { Text("Ses notes restent, sans cette étiquette.") }
        }
    }

    private func row(_ item: Item, icon: String) -> some View {
        HStack(spacing: 4) {
            Label { Text(verbatim: item.name) } icon: { Image(systemName: icon) }.foregroundStyle(Atelier.textPrimary).lineLimit(2)
            Spacer(minLength: 8)
            button("pencil", String(localized: "Renommer"), item) { name = item.name; renaming = item }
            button("trash", String(localized: "Supprimer"), item) { deleting = item }.foregroundStyle(.red)
        }
    }

    private func button(_ icon: String, _ title: String, _ item: Item, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.borderless) // deux boutons dans une ligne : chacun garde son toucher
            .accessibilityLabel(Text(verbatim: "\(title), \(item.name)"))
    }

    private func shown(_ item: Binding<Item?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    private func rename(_ item: Item, to name: String) {
        let database = database
        run("note_rangement_renommage") {
            switch item {
            case .folder(let folder): try database.renameNoteFolder(id: folder.id, to: name)
            case .tag(let tag): try database.renameNoteTag(id: tag.id, to: name)
            }
        }
    }

    private func delete(_ item: Item) {
        let database = database
        run("note_rangement_suppression") {
            switch item {
            case .folder(let folder): try database.deleteNoteFolder(id: folder.id)
            case .tag(let tag): try database.deleteNoteTag(id: tag.id)
            }
        }
    }

    private func run(_ step: StaticString, _ work: @escaping @Sendable () throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            let result = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            if case .failure(let failure) = result {
                error = failure.localizedDescription
                // Nom vide ou déjà pris : réponse normale, pas une panne à signaler.
                if !(failure is NoteOrganizationError) { Diagnostics.failure(step, zone: .app, error: failure, documentId: nil) }
            } else {
                error = nil
            }
            await onChange()
        }
    }
}
