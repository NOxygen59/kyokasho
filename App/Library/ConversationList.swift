// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import ReaderCore
import SwiftUI

/// Conversations groupées par livre : colonne de l'accueil ou panneau superposé au chat.
///
/// Regarder la liste n'écrit rien. Livre à la corbeille ou rangé en Manga : conversations gardées, pas affichées.
struct ConversationList: View {
    /// Livre du chat affiché.
    let document: LibraryDocument?
    /// Lecteur : « Ce livre » d'abord, « Tous les livres » au choix. Ailleurs, toujours tous les livres.
    var startsWithThisBook = false
    let onOpen: (LibraryDocument, UUID) -> Void

    @EnvironmentObject private var model: AppModel
    @ObservedObject private var library = ChatLibrary.shared
    @State private var allBooks = false
    @State private var collapsed: Set<String> = []
    @State private var editMode: EditMode = .inactive
    @State private var picked: Set<UUID> = []
    @State private var pending: Set<UUID> = []
    @State private var confirm = false
    @State private var renameTarget: Item?
    @State private var newTitle = ""
    @State private var unreadable = false
    @State private var failure: String?

    private struct Item: Identifiable {
        let key: ChatLibrary.Key
        let conversation: ChatConversation
        var id: UUID { conversation.id }
    }

    private struct Book: Identifiable {
        let id: String
        let title: String
        /// `nil` : livres supprimés pour de bon (DEC-03).
        let document: LibraryDocument?
        let items: [Item]
        var last: Date { items.compactMap(\.conversation.updatedAt).max() ?? .distantPast }
    }

    private var showsAll: Bool { !startsWithThisBook || allBooks }

    private var books: [Book] {
        var shown: [Book] = [], deleted: [Item] = []
        let trashed = model.trashedDocumentIds
        for (key, list) in library.conversations {
            guard let id = key.documentId, showsAll || id == document?.id, !trashed.contains(id) else { continue }
            // Une conversation vide et sans titre donné n'apparaît que si elle est à l'écran.
            let items = list.filter { !$0.isBlank || (id == document?.id && $0.id == library.shown[key]) }
                .map { Item(key: key, conversation: $0) }
            if let book = model.documents.first(where: { $0.id == id }) {
                if book.capabilities.chat, !items.isEmpty { shown.append(Book(id: id, title: book.title, document: book, items: items)) }
            } else { deleted += items }
        }
        shown.sort { ($1.last, $0.title) < ($0.last, $1.title) }
        // Bibliothèque pas encore lue : aucun livre ne passe pour supprimé.
        if !deleted.isEmpty, model.libraryLoaded {
            shown.append(Book(id: "", title: String(localized: "Livres supprimés"), document: nil,
                              items: deleted.sorted { ($0.conversation.updatedAt ?? .distantPast) > ($1.conversation.updatedAt ?? .distantPast) }))
        }
        return shown
    }

    var body: some View {
        let books = books
        VStack(spacing: 0) {
            bar(empty: books.isEmpty)
            List(selection: $picked) {
                if startsWithThisBook {
                    Picker("Conversations", selection: $allBooks) {
                        Text("Ce livre").tag(false)
                        Text("Tous les livres").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                if unreadable, showsAll {
                    Text("Certaines conversations sont illisibles. Elles n'ont pas été modifiées.").font(.footnote).foregroundStyle(.red)
                }
                if books.isEmpty { Text("Aucune conversation.").foregroundStyle(.secondary) }
                ForEach(books) { book in
                    Section {
                        if !collapsed.contains(book.id) { ForEach(book.items) { row($0, in: book) } }
                    } header: { header(book) } footer: {
                        if book.document == nil { Text("Ces livres n'existent plus : leurs conversations peuvent seulement être effacées.") }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .environment(\.editMode, $editMode)
        }
        .background(Atelier.surface)
            .centeredConfirmation(isPresented: $confirm,
                                  title: pending.count > 1 ? String(localized: "Supprimer \(pending.count) conversations ?") : String(localized: "Supprimer cette conversation ?"),
                                  message: pending.count > 1 ? String(localized: "Leurs messages seront effacés de l'iPad.")
                                      : String(localized: "Ses messages seront effacés de l'iPad. Les autres conversations sont gardées."), confirm: String(localized: "Supprimer")) {
                delete()
            }
            .alert("Renommer la conversation", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
                TextField("Titre", text: $newTitle)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") { [renameTarget] in rename(renameTarget) }
            }
        .onChange(of: allBooks) { _ in picked = [] }
        .task(id: showsAll) { if showsAll { unreadable = !library.openAll(modelID: ChatLibrary.defaultModelID) } }
    }

    /// Dans le contenu : une barre de navigation d'iOS perd ses boutons dans la fenêtre de l'app.
    private func bar(empty: Bool) -> some View {
        HStack {
            Button(editMode == .active ? String(localized: "Terminé") : String(localized: "Sélectionner")) {
                withAnimation { editMode = editMode == .active ? .inactive : .active }
                picked = []
            }
            .disabled(empty)
            Spacer()
            if editMode == .active {
                Button("Supprimer (\(picked.count))", role: .destructive) { pending = picked; confirm = true }
                    .disabled(picked.isEmpty)
            }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func header(_ book: Book) -> some View {
        Button {
            withAnimation { if collapsed.remove(book.id) == nil { collapsed.insert(book.id) } }
            // Replié : ce qu'on ne voit plus n'est plus sélectionné.
            picked.subtract(book.items.map(\.id))
        } label: {
            HStack {
                if let document = book.document {
                    ResumeCover(document: document, width: 27, height: 36, radius: 4)
                        .id(document.id).accessibilityHidden(true)
                } else {
                    Image(systemName: "books.vertical").frame(width: 27, height: 36).accessibilityHidden(true)
                }
                Text(book.title).lineLimit(1)
                Spacer()
                Image(systemName: collapsed.contains(book.id) ? "chevron.right" : "chevron.down").font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
    }

    private func row(_ item: Item, in book: Book) -> some View {
        let count = item.conversation.messages.count / 2
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.conversation.shownTitle).lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(count) échange\(count > 1 ? "s" : "")")
                    if let date = item.conversation.updatedAt { Text(date, format: .dateTime.day().month().year()) }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if book.id == document?.id, item.id == library.shown[item.key] { Image(systemName: "checkmark").foregroundStyle(Atelier.Tint.ai) }
        }
        .contentShape(Rectangle())
        .onTapGesture { if editMode == .inactive, let chosen = book.document { open(chosen, item) } }
        .swipeActions {
            Button(role: .destructive) { pending = [item.id]; confirm = true } label: { Label("Supprimer", systemImage: "trash") }.tint(.red)
            if book.document != nil { Button { startRenaming(item) } label: { Label("Renommer", systemImage: "pencil") } }
        }
        .contextMenu {
            if book.document != nil { Button { startRenaming(item) } label: { Label("Renommer", systemImage: "pencil") } }
            Button(role: .destructive) { pending = [item.id]; confirm = true } label: { Label("Supprimer", systemImage: "trash") }
        }
    }

    /// Changer de livre fermerait le chat affiché : pas pendant qu'il répond.
    private func open(_ book: LibraryDocument, _ item: Item) {
        failure = nil
        if let document, let current = library.shown[.book(document.id)], current != item.id, library.isAnswering(current) {
            failure = ChatLibrary.waitForAnswer
            return
        }
        onOpen(book, item.id)
    }

    private func startRenaming(_ item: Item) {
        newTitle = item.conversation.title
        renameTarget = item
    }

    private func rename(_ target: Item?) {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let target else { return }
        library.rename(target.id, in: target.key, to: String(title.prefix(60)))
        failure = library.unsaved.contains(target.key) ? String(localized: "Titre pas encore enregistré sur l'iPad. Renomme à nouveau pour réessayer.") : nil
    }

    /// Un fichier par livre : un échec laisse les conversations de ce livre, toujours sélectionnées pour réessayer.
    private func delete() {
        failure = nil
        // L'accueil reste utilisable derrière la confirmation : un livre mis à la corbeille entre-temps garde tout.
        let listed = Set(books.flatMap(\.items).map(\.id))
        guard pending.isSubset(of: listed) else {
            pending = []
            picked.formIntersection(listed)
            return
        }
        guard !pending.contains(where: library.isAnswering) else { failure = ChatLibrary.waitForAnswer; return }
        for (key, list) in library.conversations {
            let ids = pending.intersection(list.map(\.id))
            guard !ids.isEmpty else { continue }
            if let reason = library.erase(ids, in: key, modelID: ChatLibrary.defaultModelID) { failure = reason } else { picked.subtract(ids) }
        }
        pending = []
        if failure == nil { editMode = .inactive }
    }
}
