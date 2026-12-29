// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import ReaderCore
import SwiftUI

/// Conversations groupées par livre : colonne de l'accueil ou panneau superposé au chat. À l'accueil, les chats généraux
/// viennent d'abord, rangés dans des dossiers.
///
/// Regarder la liste n'écrit rien. Livre à la corbeille ou rangé en Manga : conversations gardées, pas affichées.
struct ConversationList: View {
    /// Livre du chat affiché.
    let document: LibraryDocument?
    /// Un chat général est affiché.
    var general = false
    /// Lecteur : « Ce livre » d'abord, « Tous les livres » au choix. Ailleurs, toujours tous les livres.
    var startsWithThisBook = false
    /// Réglages : aucun livre ne peut s'y ouvrir.
    var generalOnly = false
    /// Sans livre : un chat général.
    let onOpen: (LibraryDocument?, UUID) -> Void

    @EnvironmentObject private var model: AppModel
    @ObservedObject private var library = ChatLibrary.shared
    @State private var allBooks = false
    @State private var collapsed: Set<String> = []
    /// Texte tapé, puis texte cherché : la recherche relit tous les messages, elle attend une pause dans la frappe.
    @State private var typed = ""
    @State private var query = ""
    @State private var editMode: EditMode = .inactive
    @State private var picked: Set<Row> = []
    @State private var pending: Set<Row> = []
    @State private var confirm = false
    @State private var renameTarget: Item?
    @State private var newTitle = ""
    @State private var folderEdit: FolderEdit?
    @State private var deletingFolder: ChatFolder?
    @State private var unreadable = false
    @State private var failure: String?

    /// Une ligne : le même chat peut exister dans deux fichiers, après un livre remplacé dont l'ancien n'a pas pu partir.
    private struct Row: Hashable { let key: ChatLibrary.Key; let conversation: UUID }

    private struct Item: Identifiable {
        let key: ChatLibrary.Key
        let conversation: ChatConversation
        /// Passage trouvé par la recherche ; vide sans recherche, ou si le titre suffit.
        var excerpt = ""
        var id: UUID { conversation.id }
        var row: Row { Row(key: key, conversation: conversation.id) }
    }

    private struct Book: Identifiable {
        let id: String
        let title: String
        /// `nil` : livres supprimés pour de bon (DEC-03).
        let document: LibraryDocument?
        let items: [Item]
        var last: Date { items.compactMap(\.conversation.updatedAt).max() ?? .distantPast }
    }

    private enum FolderEdit {
        case create(in: String?), rename(ChatFolder)

        var title: String {
            switch self {
            case .create(nil): return String(localized: "Nouveau dossier")
            case .create: return String(localized: "Nouveau sous-dossier")
            case .rename: return String(localized: "Renommer le dossier")
            }
        }
    }

    /// Les chats généraux ne s'ouvrent pas depuis le lecteur, qui attend un livre.
    private var showsGeneral: Bool { !startsWithThisBook }

    private var generalItems: [Item] {
        guard showsGeneral else { return [] }
        return found((library.conversations[.free] ?? []).filter { !$0.isBlank || (general && $0.id == library.shown[.free]) }, in: .free)
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Conversations gardées par la recherche ; toutes sans recherche.
    private func found(_ list: [ChatConversation], in key: ChatLibrary.Key) -> [Item] {
        guard searching else { return list.map { Item(key: key, conversation: $0) } }
        return list.compactMap { chat in
            ChatSearch.excerpt(of: query, title: chat.shownTitle, messages: chat.messages.map(\.text))
                .map { Item(key: key, conversation: chat, excerpt: $0) }
        }
    }

    /// Une recherche montre ce qu'elle trouve, même dans un livre ou un dossier replié.
    private func isCollapsed(_ id: String) -> Bool { !searching && collapsed.contains(id) }

    /// Clé de `collapsed` pour la section des chats généraux ; un livre ou un dossier y met son identifiant.
    private static let generalSection = "general"

    private var showsAll: Bool { !startsWithThisBook || allBooks }

    private var books: [Book] {
        var shown: [Book] = [], deleted: [Item] = []
        guard !generalOnly else { return [] }
        let trashed = model.trashedDocumentIds
        for (key, list) in library.conversations {
            guard let id = key.documentId, showsAll || id == document?.id, !trashed.contains(id) else { continue }
            // Une conversation vide et sans titre donné n'apparaît que si elle est à l'écran.
            let items = found(list.filter { !$0.isBlank || (id == document?.id && $0.id == library.shown[key]) }, in: key)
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
        let books = books, chats = generalItems
        VStack(spacing: 0) {
            bar(empty: books.isEmpty && chats.isEmpty && !searching)
            PageSearchField(query: $typed, prompt: "Chercher dans les conversations").padding(.horizontal, 16).padding(.bottom, 6)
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
                if showsGeneral {
                    if library.foldersUnreadable {
                        Text("Tes dossiers de chats sont illisibles. Ils n'ont pas été modifiés, et tes chats sont tous affichés.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    Section {
                        if !isCollapsed(Self.generalSection) { generalRows(chats) }
                    } header: { generalHeader(chats) }
                }
                if books.isEmpty, chats.isEmpty { Text(searching ? "Aucun résultat." : "Aucune conversation.").foregroundStyle(.secondary) }
                ForEach(books) { book in
                    Section {
                        if !isCollapsed(book.id) { ForEach(book.items) { item in
                            row(item, shown: book.id == document?.id && item.id == library.shown[item.key], canOpen: book.document != nil) {
                                if let chosen = book.document { open(chosen, item.id) }
                            }
                            .tag(item.row)
                        } }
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
            .appAlert("Renommer la conversation", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
                TextField("Titre", text: $newTitle)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") { [renameTarget] in rename(renameTarget) }
            }
            .centeredConfirmation(isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }),
                                  title: String(localized: "Supprimer « \(deletingFolder?.name ?? "") » ?"),
                                  message: String(localized: "Ses chats sont gardés et passent dans « Sans dossier »."),
                                  confirm: String(localized: "Supprimer")) { [deletingFolder] in
                if let deletingFolder { failure = library.editFolders { try library.deleteFolder(deletingFolder.id) } }
            }
        .onChange(of: allBooks) { _ in picked = [] }
        .onChange(of: query) { _ in picked = [] }
        .task(id: typed) {
            if !typed.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000) }
            if !Task.isCancelled { query = typed }
        }
        .task(id: showsAll) { if showsAll { unreadable = !library.openAll(modelID: ChatLibrary.defaultModelID) } }
    }

    /// Dans le contenu : une barre de navigation d'iOS perd ses boutons dans la fenêtre de l'app.
    private func bar(empty: Bool) -> some View {
        HStack {
            if showsGeneral, editMode == .inactive {
                Button { newChat() } label: { Label("Nouveau chat", systemImage: "square.and.pencil") }
                Spacer(minLength: 0)
                Button { edit(.create(in: nil)) } label: { Label("Dossier", systemImage: "folder.badge.plus") }
                    .disabled(library.foldersUnreadable)
                    .accessibilityLabel("Nouveau dossier")
                Button { toggleSelection() } label: { Image(systemName: "checklist") }
                    .disabled(empty)
                    .accessibilityLabel("Sélectionner")
            } else {
                Button(editMode == .active ? String(localized: "Terminé") : String(localized: "Sélectionner")) { toggleSelection() }
                    .disabled(empty)
                Spacer()
            }
            if editMode == .active {
                Button("Supprimer (\(picked.count))", role: .destructive) { pending = picked; confirm = true }
                    .disabled(picked.isEmpty)
            }
        }
        .buttonStyle(.bordered)
        // Trois boutons dans une colonne de 318 points.
        .font(showsGeneral ? .footnote.weight(.semibold) : nil)
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .appAlert(folderEdit?.title ?? "", isPresented: Binding(get: { folderEdit != nil }, set: { if !$0 { folderEdit = nil } })) {
            TextField("Nom du dossier", text: $newTitle)
            Button("Annuler", role: .cancel) {}
            Button("OK") { [folderEdit] in saveFolder(folderEdit) }
        }
    }

    private func toggleSelection() {
        withAnimation { editMode = editMode == .active ? .inactive : .active }
        picked = []
    }

    // MARK: Chats généraux et leurs dossiers

    private func generalHeader(_ chats: [Item]) -> some View {
        Button { toggle(Self.generalSection, hiding: chats) } label: {
            HStack {
                Image(systemName: "bubble.left.and.bubble.right").frame(width: 27, height: 36).accessibilityHidden(true)
                Text("Chats généraux").lineLimit(1)
                Spacer()
                Image(systemName: isCollapsed(Self.generalSection) ? "chevron.right" : "chevron.down").font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
    }

    @ViewBuilder
    private func generalRows(_ chats: [Item]) -> some View {
        let byFolder = Dictionary(grouping: chats) { library.folder(of: $0.conversation)?.id }
        ForEach(library.folders(in: nil)) { folder in
            // Pendant une recherche, un dossier sans résultat ne s'affiche pas.
            let subfolders = library.folders(in: folder.id).filter { !searching || byFolder[$0.id] != nil }, own = byFolder[folder.id] ?? []
            if !searching || !own.isEmpty || !subfolders.isEmpty {
                folderRow(folder, chats: own + subfolders.flatMap { byFolder[$0.id] ?? [] }, level: 0)
            }
            if !isCollapsed(folder.id) {
                ForEach(subfolders) { sub in
                    let inside = byFolder[sub.id] ?? []
                    folderRow(sub, chats: inside, level: 1)
                    if !isCollapsed(sub.id) { ForEach(inside) { generalRow($0, level: 2) } }
                }
                ForEach(own) { generalRow($0, level: 1) }
            }
        }
        if let loose = byFolder[nil] {
            if !library.folders.isEmpty { Text("Sans dossier").font(.caption).foregroundStyle(.secondary) }
            ForEach(loose) { generalRow($0, level: 0) }
        }
    }

    private func generalRow(_ item: Item, level: CGFloat) -> some View {
        row(item, shown: general && item.id == library.shown[.free], canOpen: true, level: level, menu: true) { open(nil, item.id) }
            .tag(item.row)
    }

    /// Chat général dont la section, le dossier et le dossier parent sont dépliés.
    private func isVisible(_ item: Item) -> Bool {
        let folder = library.folder(of: item.conversation)
        return ![Self.generalSection, folder?.id, folder?.parentId].compactMap { $0 }.contains(where: isCollapsed)
    }

    private func menu(_ item: Item) -> some View {
        Menu {
            Menu { ChatMoveButtons(conversation: item.conversation) { failure = $0 } } label: { Label("Déplacer vers…", systemImage: "folder") }
                .disabled(library.folders.isEmpty)
            Button { startRenaming(item) } label: { Label("Renommer", systemImage: "pencil") }
            Button(role: .destructive) { pending = [item.row]; confirm = true } label: { Label("Supprimer", systemImage: "trash") }
        } label: { more }
    }

    /// `chats` : ceux du dossier et de ses sous-dossiers.
    private func folderRow(_ folder: ChatFolder, chats: [Item], level: CGFloat) -> some View {
        HStack {
            Button { toggle(folder.id, hiding: chats) } label: {
                HStack {
                    Image(systemName: isCollapsed(folder.id) ? "chevron.right" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "folder").foregroundStyle(Atelier.Tint.ai)
                    Text(folder.name).lineLimit(1)
                    Spacer()
                    Text("\(chats.count)").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if editMode == .inactive {
                Menu {
                    Button { newChat(in: folder) } label: { Label("Nouveau chat ici", systemImage: "square.and.pencil") }
                    if folder.parentId == nil {
                        Button { edit(.create(in: folder.id)) } label: { Label("Nouveau sous-dossier", systemImage: "folder.badge.plus") }
                    }
                    Button { edit(.rename(folder)) } label: { Label("Renommer", systemImage: "pencil") }
                    Button(role: .destructive) { deletingFolder = folder } label: { Label("Supprimer le dossier", systemImage: "trash") }
                } label: { more }
            }
        }
        .padding(.leading, level * 18)
    }

    private var more: some View {
        Image(systemName: "ellipsis").frame(width: 32, height: 32).contentShape(Rectangle()).accessibilityLabel("Plus")
    }

    /// Replié : ce qu'on ne voit plus n'est plus sélectionné.
    private func toggle(_ id: String, hiding items: [Item]) {
        guard !searching else { return }
        withAnimation { if collapsed.remove(id) == nil { collapsed.insert(id) } }
        picked.subtract(items.map(\.row))
    }

    /// Une conversation encore vide sert à nouveau, avec le modèle du dernier chat général.
    private func newChat(in folder: ChatFolder? = nil) {
        failure = nil
        guard !answersNow() else { failure = ChatLibrary.waitForAnswer; return }
        guard library.open(.free, modelID: ChatLibrary.defaultModelID),
              let id = library.add(modelID: library.conversations[.free]?.first?.modelID ?? ChatLibrary.defaultModelID, in: .free, folder: folder?.id) else {
            failure = String(localized: "Impossible de lire les conversations enregistrées. Elles n'ont pas été modifiées.")
            return
        }
        collapsed.subtract([Self.generalSection, folder?.id, folder?.parentId].compactMap { $0 })
        typed = ""
        onOpen(nil, id)
    }

    private func edit(_ edit: FolderEdit) {
        if case .rename(let folder) = edit { newTitle = folder.name } else { newTitle = "" }
        folderEdit = edit
    }

    private func saveFolder(_ edit: FolderEdit?) {
        // Un dossier neuf est vide : la recherche le cacherait.
        if case .create = edit { typed = "" }
        let name = String(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !name.isEmpty, let edit else { return }
        failure = library.editFolders {
            switch edit {
            case .create(let parent):
                try library.addFolder(named: name, in: parent)
                collapsed.subtract([Self.generalSection, parent].compactMap { $0 })
            case .rename(let folder): try library.renameFolder(folder.id, to: name)
            }
        }
    }

    private func header(_ book: Book) -> some View {
        Button {
            toggle(book.id, hiding: book.items)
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
                Image(systemName: isCollapsed(book.id) ? "chevron.right" : "chevron.down").font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .textCase(nil)
    }

    private func row(_ item: Item, shown: Bool, canOpen: Bool, level: CGFloat = 0, menu: Bool = false,
                     onTap: @escaping () -> Void) -> some View {
        let count = item.conversation.messages.count / 2
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.conversation.shownTitle).lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(count) échange\(count > 1 ? "s" : "")")
                    if let date = item.conversation.updatedAt { Text(date, format: .dateTime.day().month().year()) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if !item.excerpt.isEmpty { Text(verbatim: item.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            if shown { Image(systemName: "checkmark").foregroundStyle(Atelier.Tint.ai) }
            if menu, editMode == .inactive { self.menu(item) }
        }
        .padding(.leading, level * 18)
        .contentShape(Rectangle())
        .onTapGesture { if editMode == .inactive { onTap() } }
        .swipeActions {
            Button(role: .destructive) { pending = [item.row]; confirm = true } label: { Label("Supprimer", systemImage: "trash") }.tint(.red)
            if canOpen { Button { startRenaming(item) } label: { Label("Renommer", systemImage: "pencil") } }
        }
        .appContextMenu {
            if canOpen { Button { startRenaming(item) } label: { Label("Renommer", systemImage: "pencil") } }
            Button(role: .destructive) { pending = [item.row]; confirm = true } label: { Label("Supprimer", systemImage: "trash") }
        }
    }

    /// Changer de livre fermerait le chat affiché : pas pendant qu'il répond.
    private func open(_ book: LibraryDocument?, _ id: UUID) {
        failure = nil
        guard !answersNow(except: id) else { failure = ChatLibrary.waitForAnswer; return }
        onOpen(book, id)
    }

    /// Le chat affiché écrit une réponse, et ce n'est pas `id`.
    private func answersNow(except id: UUID? = nil) -> Bool {
        guard let key = document.map({ ChatLibrary.Key.book($0.id) }) ?? (general ? .free : nil),
              let current = library.shown[key] else { return false }
        return current != id && library.isAnswering(current)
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
        // L'accueil et le chat restent utilisables derrière la confirmation : un livre mis à la corbeille ou un chat rangé
        // dans un dossier replié entre-temps garde tout.
        let visible = books.filter { !isCollapsed($0.id) }.flatMap(\.items) + generalItems.filter(isVisible)
        let listed = Set(visible.map(\.row))
        guard pending.isSubset(of: listed) else {
            pending = []
            picked.formIntersection(listed)
            return
        }
        guard !pending.contains(where: { library.isAnswering($0.conversation) }) else { failure = ChatLibrary.waitForAnswer; return }
        // Fichier par fichier, seulement les lignes choisies : une copie du même chat ailleurs n'est pas touchée.
        for (key, items) in Dictionary(grouping: pending, by: \.key) {
            let ids = Set(items.map(\.conversation))
            if let reason = library.erase(ids, in: key, modelID: ChatLibrary.defaultModelID) { failure = reason } else { picked.subtract(items) }
        }
        pending = []
        if failure == nil { editMode = .inactive }
    }
}

/// Destinations d'un chat général : « Sans dossier », puis chaque dossier et ses sous-dossiers.
struct ChatMoveButtons: View {
    let conversation: ChatConversation?
    var onFailure: (String?) -> Void = { _ in }
    @ObservedObject private var library = ChatLibrary.shared

    var body: some View {
        if let conversation {
            let current = library.folder(of: conversation)?.id
            destination(String(localized: "Sans dossier"), nil, current, conversation)
            ForEach(library.folders(in: nil)) { folder in
                destination(folder.name, folder.id, current, conversation)
                ForEach(library.folders(in: folder.id)) { destination("\(folder.name) › \($0.name)", $0.id, current, conversation) }
            }
        }
    }

    private func destination(_ name: String, _ folder: String?, _ current: String?, _ conversation: ChatConversation) -> some View {
        Button {
            library.move(conversation.id, toFolder: folder)
            onFailure(library.unsaved.contains(.free) ? String(localized: "Rangement pas encore enregistré sur l'iPad. Recommence pour réessayer.") : nil)
        } label: {
            if folder == current { Label(name, systemImage: "checkmark") } else { Text(verbatim: name) }
        }
    }
}
