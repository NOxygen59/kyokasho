// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import Foundation

/// Une conversation enregistrée. Mêmes clés que les fichiers d'avant PLAN-FENETRES-APP-001 ; `updatedAt` est facultatif
/// et absent des conversations plus anciennes (la date n'était pas enregistrée : on ne l'invente pas).
public struct ChatConversation: Codable, Identifiable, Equatable, Sendable {
    /// Titre par défaut, gardé en français dans le fichier : c'est lui qu'on reconnaît pour le remplacer.
    public static let untitled = "Nouveau chat"

    public var id = UUID()
    public var title: String
    public var modelID: String
    public var messages: [QwenChat.Message]
    /// Dernier changement des messages (ni renommage, ni changement de modèle).
    public var updatedAt: Date?
    /// Dossier d'un chat général ; absent ou inconnu de `folders.json` : « Sans dossier ».
    public var folderId: String?

    public init(title: String = untitled, modelID: String, messages: [QwenChat.Message] = []) {
        self.title = title
        self.modelID = modelID
        self.messages = messages
    }

    /// Rien à retrouver : ni message, ni titre donné. Une conversation vide mais renommée reste dans la liste.
    public var isBlank: Bool { messages.isEmpty && title == Self.untitled }
}

/// Dossier de chats généraux. Deux niveaux au plus : `parentId` désigne un dossier qui n'en a pas.
public struct ChatFolder: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    public var parentId: String?
    public var createdAt = Date()

    public init(name: String, parentId: String? = nil) {
        self.name = name
        self.parentId = parentId
    }
}

/// Conversations du chat : **une seule copie en mémoire par livre**, partagée par tous les écrans, et seule porte vers
/// les fichiers (PLAN-FENETRES-APP-001, E1). Avant, chaque écran gardait sa copie et réécrivait tout le fichier : deux
/// écrans ouverts sur le même livre s'effaçaient des messages.
///
/// Fichiers : `book-<id>.json` et `general.json` (listes de conversations, d'un livre ou sans livre), `folders.json`
/// (dossiers des chats généraux) ; `qwen-<id>.json` et `qwen.json`, les anciens fils uniques, lus s'il n'existe rien
/// d'autre et jamais réécrits ; ils partent à la première suppression, qui sans cela garderait les messages effacés.
///
/// Invariants : lire ne crée ni ne modifie aucun fichier ; un fichier présent mais illisible n'est jamais réécrit.
/// Tout passe par le fil principal, donc les écritures d'un livre se suivent toujours dans l'ordre.
@MainActor
public final class ChatLibrary: ObservableObject {
    public enum Key: Hashable, Sendable {
        /// `free` : chats généraux, sans livre.
        case book(String), free

        public var documentId: String? { if case .book(let id) = self { return id } else { return nil } }
    }

    public enum Operation: Sendable { case read, write, readFolders }

    @Published public private(set) var conversations: [Key: [ChatConversation]] = [:]
    /// Dossiers des chats généraux, dans l'ordre du fichier.
    @Published public private(set) var folders: [ChatFolder] = []
    /// `folders.json` présent mais illisible : dossiers cachés, conversations toutes visibles, fichier jamais réécrit.
    @Published public private(set) var foldersUnreadable = false
    private var foldersRead = false
    /// Livres dont la dernière écriture a échoué : la mémoire est en avance sur le fichier jusqu'à la prochaine réussie.
    @Published public private(set) var unsaved: Set<Key> = []
    /// Conversation consultée de chaque livre : la vue peut être reconstruite (thème) ou refermée entre-temps.
    /// La changer fait passer l'écran de ce livre à cette conversation.
    @Published public var shown: [Key: UUID] = [:]
    /// Question pas encore envoyée de chaque chat, pour la même raison. En mémoire seulement, jamais dans les fichiers.
    public var drafts: [UUID: String] = [:]
    private var answering: Set<UUID> = []
    private let folder: URL
    private let onFailure: (Operation, Error, Key) -> Void

    public init(folder: URL, onFailure: @escaping (Operation, Error, Key) -> Void) {
        self.folder = folder
        self.onFailure = onFailure
    }

    // MARK: Lire

    /// Charge les conversations d'un livre, une fois. Sans rien d'enregistré : une conversation vide, en mémoire seulement.
    /// `false` : fichier présent mais illisible ; rien n'est chargé, donc rien ne pourra être écrit par-dessus.
    public func open(_ key: Key, modelID: String) -> Bool {
        if key == .free { openFolders() }
        guard conversations[key] == nil else { return true }
        do {
            let stored = try Self.read(key, in: folder, modelID: modelID)
            conversations[key] = stored.isEmpty ? [ChatConversation(modelID: modelID)] : stored
            return true
        } catch {
            onFailure(.read, error, key)
            return false
        }
    }

    /// Charge les conversations de tous les livres qui en ont, et les chats généraux. `false` : au moins un fichier est illisible ; les autres sont là.
    public func openAll(modelID: String) -> Bool {
        openFolders()
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return true }
        catch { onFailure(.read, error, .free); return false }
        let keys = Set(names.compactMap { name -> Key? in
            if name == "general.json" || name == "qwen.json" { return .free }
            guard name.hasSuffix(".json"), let prefix = ["book-", "qwen-"].first(where: name.hasPrefix) else { return nil }
            return .book(String(name.dropFirst(prefix.count).dropLast(5)))
        })
        return keys.reduce(true) { complete, key in
            guard conversations[key] == nil else { return complete }
            do {
                // Fichier sans conversation : rien à montrer, et rien créé ; `open` s'en chargera si on ouvre ce chat.
                let stored = try Self.read(key, in: folder, modelID: modelID)
                if !stored.isEmpty { conversations[key] = stored }
                return complete
            } catch {
                onFailure(.read, error, key)
                return false
            }
        }
    }

    nonisolated static func read(_ key: Key, in folder: URL, modelID: String) throws -> [ChatConversation] {
        switch key {
        case .free:
            if let data = try data(at: folder.appendingPathComponent("general.json")) {
                return try JSONDecoder().decode([ChatConversation].self, from: data)
            }
            return try thread(at: folder.appendingPathComponent("qwen.json"), modelID: modelID)
        case .book(let id):
            if let data = try data(at: folder.appendingPathComponent("book-\(id).json")) {
                return try JSONDecoder().decode([ChatConversation].self, from: data)
            }
            return try thread(at: folder.appendingPathComponent("qwen-\(id).json"), modelID: modelID)
        }
    }

    private nonisolated static func thread(at url: URL, modelID: String) throws -> [ChatConversation] {
        guard let data = try data(at: url) else { return [] }
        let messages = try JSONDecoder().decode([QwenChat.Message].self, from: data)
        return messages.isEmpty ? [] : [ChatConversation(title: title(of: messages), modelID: modelID, messages: messages)]
    }

    /// `nil` seulement si le fichier n'existe pas : toute autre panne doit empêcher d'écrire par-dessus.
    private nonisolated static func data(at url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private nonisolated static func title(of messages: [QwenChat.Message]) -> String {
        messages.first { $0.role == .user }.map { String($0.text.prefix(42)) } ?? ChatConversation.untitled
    }

    // MARK: Écrire

    /// Messages d'une conversation, à partir de ceux que l'écran connaissait (`known`). `false`, et rien n'est écrit, si
    /// elle a changé ou disparu depuis : un écran en retard n'efface rien et ne fait rien revenir (analyse de dérive E1).
    public func setMessages(_ messages: [QwenChat.Message], replacing known: [QwenChat.Message], of id: UUID, in key: Key,
                            at date: Date = Date()) -> Bool {
        guard conversations[key]?.first(where: { $0.id == id })?.messages == known else { return false }
        change(id, in: key) { conversation in
            guard conversation.messages != messages else { return }
            conversation.messages = messages
            conversation.updatedAt = date
            if conversation.title == ChatConversation.untitled { conversation.title = Self.title(of: messages) }
        }
        return true
    }

    public func rename(_ id: UUID, in key: Key, to title: String) {
        change(id, in: key) { $0.title = title }
    }

    public func setModel(_ modelID: String, of id: UUID, in key: Key) {
        change(id, in: key) { $0.modelID = modelID }
    }

    /// Nouvelle conversation en tête de liste ; `nil` si le livre n'est pas chargé. `folder` : chats généraux seulement.
    public func add(modelID: String, in key: Key, folder: String? = nil) -> UUID? {
        guard var list = conversations[key] else { return nil }
        // Une conversation encore vide sert à nouveau : « Nouveau » touché dix fois n'en empile pas dix.
        var conversation = list.firstIndex(where: \.isBlank).map { list.remove(at: $0) } ?? ChatConversation(modelID: modelID)
        conversation.modelID = modelID
        conversation.folderId = folder
        store([conversation] + list, in: key)
        return conversation.id
    }

    /// Supprime des conversations ; la liste n'est jamais vide. Écriture impossible : rien n'est supprimé, l'erreur est levée.
    /// Rend le nombre de conversations supprimées ; 0 : elles n'existaient déjà plus.
    public func delete(_ ids: Set<UUID>, in key: Key, modelID: String) throws -> Int {
        guard let list = conversations[key] else { return 0 }
        var rest = list.filter { !ids.contains($0.id) }
        let removed = list.count - rest.count
        guard removed > 0 else { return 0 }
        if rest.isEmpty { rest = [ChatConversation(modelID: modelID)] }
        try write(rest, in: key)
        conversations[key] = rest
        unsaved.remove(key)
        removeOldThread(key)
        return removed
    }

    /// Ancien fichier à fil unique : le nouveau vient d'être écrit, il ne sera plus jamais lu.
    private func removeOldThread(_ key: Key) {
        let file = folder.appendingPathComponent(key.documentId.map { "qwen-\($0).json" } ?? "qwen.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { try FileManager.default.removeItem(at: file) } catch { onFailure(.write, error, key) }
    }

    /// Réessaie une écriture ratée, avec la copie d'ici : un écran peut en montrer une plus ancienne (revue Codex E1, A).
    public func retry(_ key: Key) {
        guard unsaved.contains(key), let list = conversations[key] else { return }
        store(list, in: key)
    }

    private func change(_ id: UUID, in key: Key, _ edit: (inout ChatConversation) -> Void) {
        guard var list = conversations[key], let index = list.firstIndex(where: { $0.id == id }) else { return }
        edit(&list[index])
        // Inchangée : aucune écriture, sauf s'il reste un enregistrement raté à rattraper.
        guard list != conversations[key] || unsaved.contains(key) else { return }
        store(list, in: key)
    }

    /// La mémoire change même si l'écriture échoue : l'écran garde la réponse, et la prochaine écriture réessaie tout.
    private func store(_ list: [ChatConversation], in key: Key) {
        conversations[key] = list
        do {
            try write(list, in: key)
            unsaved.remove(key)
        } catch {
            unsaved.insert(key)
            onFailure(.write, error, key)
        }
    }

    private func write(_ list: [ChatConversation], in key: Key) throws {
        let data: Data, name: String
        switch key {
        case .free: (data, name) = (try JSONEncoder().encode(list), "general.json")
        case .book(let id): (data, name) = (try JSONEncoder().encode(list), "book-\(id).json")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// Le livre a changé d'identifiant (cours mis à jour) : ses conversations le suivent, ajoutées à celles qu'il aurait déjà.
    /// Rejouable. Panne : signalée, et les conversations restent où elles étaient.
    public func move(from oldId: String, to newId: String, modelID: String) {
        let old = Key.book(oldId), new = Key.book(newId)
        guard oldId != newId else { return }
        do {
            let moved = try conversations[old] ?? Self.read(old, in: folder, modelID: modelID)
            if moved.contains(where: { !$0.isBlank }) {
                let there = try conversations[new] ?? Self.read(new, in: folder, modelID: modelID)
                // Le format qwen recrée un UUID à chaque lecture. Après une coupure entre
                // copie et retrait, comparer aussi les messages (pas les fils vides renommés).
                let ids = Set(there.map(\.id))
                let list = moved.filter { thread in
                    !ids.contains(thread.id) && (thread.messages.isEmpty || !there.contains { $0.messages == thread.messages })
                } + there.filter { !$0.isBlank }
                try write(list, in: new)
                conversations[new] = list
                shown[new] = shown[old] ?? shown[new]
            }
            for name in ["book-\(oldId).json", "qwen-\(oldId).json"] {
                let file = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            }
            conversations[old] = nil
            shown[old] = nil
            unsaved.remove(old)
        } catch {
            onFailure(.write, error, old)
        }
    }

    // MARK: Dossiers des chats généraux

    private func openFolders() {
        guard !foldersRead else { return }
        do {
            folders = try Self.data(at: folder.appendingPathComponent("folders.json"))
                .map { try JSONDecoder().decode([ChatFolder].self, from: $0) } ?? []
            foldersRead = true
            foldersUnreadable = false
        } catch {
            foldersUnreadable = true
            onFailure(.readFolders, error, .free)
        }
    }

    /// Dossiers rangés dans `parent`, ou de premier niveau (`nil`), par ordre alphabétique. Un parent inconnu ou lui-même
    /// rangé (fichier retouché) ne cache rien : le dossier remonte au premier niveau.
    public func folders(in parent: String?) -> [ChatFolder] {
        let tops = Set(folders.filter { $0.parentId == nil }.map(\.id))
        return folders.filter { folder in folder.parentId.flatMap { tops.contains($0) ? $0 : nil } == parent }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Dossier où ce chat s'affiche ; `nil` : aucun, ou un dossier qui n'existe plus.
    public func folder(of conversation: ChatConversation) -> ChatFolder? { folders.first { $0.id == conversation.folderId } }

    /// Range un chat général (`nil` : sans dossier). Sa date ne change pas : rien n'y a été écrit.
    public func move(_ id: UUID, toFolder folder: String?) {
        change(id, in: .free) { $0.folderId = folder }
    }

    /// Les trois gestes sur les dossiers font une seule écriture atomique ; impossible, rien ne change et l'erreur est levée.
    /// Un sous-dossier n'en contient pas d'autre : troisième niveau refusé.
    public func addFolder(named name: String, in parent: String? = nil) throws {
        guard parent == nil || folders.contains(where: { $0.id == parent && $0.parentId == nil }) else { throw CocoaError(.featureUnsupported) }
        try writeFolders(folders + [ChatFolder(name: name, parentId: parent)])
    }

    public func renameFolder(_ id: String, to name: String) throws {
        try writeFolders(folders.map { var folder = $0; if folder.id == id { folder.name = name }; return folder })
    }

    /// Ses sous-dossiers remontent au premier niveau. Ses chats ne sont pas réécrits : leur dossier n'existe plus, ils
    /// passent dans « Sans dossier ». Aucun état à moitié fait n'est possible.
    public func deleteFolder(_ id: String) throws {
        try writeFolders(folders.filter { $0.id != id }.map { var folder = $0; if folder.parentId == id { folder.parentId = nil }; return folder })
    }

    private func writeFolders(_ list: [ChatFolder]) throws {
        // Jamais par-dessus un fichier qu'on n'a pas su lire.
        guard foldersRead else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: folder.appendingPathComponent("folders.json"), options: .atomic)
        folders = list
    }

    // MARK: Une seule réponse à la fois par conversation

    /// `false` si un autre écran y écrit encore une réponse (arrêt en cours) : sa fin écraserait la nouvelle question.
    /// `false` aussi si elle n'existe plus : la réponse ne serait jamais enregistrée (revue Codex E1, B).
    public func beginAnswer(_ id: UUID, in key: Key) -> Bool {
        guard conversations[key]?.contains(where: { $0.id == id }) == true else { return false }
        return answering.insert(id).inserted
    }
    public func isAnswering(_ id: UUID) -> Bool { answering.contains(id) }
    public func endAnswer(_ id: UUID) { answering.remove(id) }
}
