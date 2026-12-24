// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import GLMOCRKit

/// PLAN-FENETRES-APP-001, E1 : aucune conversation perdue, quel que soit l'écran qui écrit.
@MainActor
final class ChatLibraryTests: XCTestCase {
    private let book = ChatLibrary.Key.book("livre")
    private var folder: URL!
    private var failures: [ChatLibrary.Operation] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ChatLibraryTests-\(UUID().uuidString)")
        failures = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func library() -> ChatLibrary {
        ChatLibrary(folder: folder) { [unowned self] operation, _, _ in failures.append(operation) }
    }

    private func put(_ text: String, _ name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    /// Écriture d'un écran à jour.
    private func put(_ messages: [QwenChat.Message], of id: UUID, in key: ChatLibrary.Key, _ library: ChatLibrary) {
        let known = library.conversations[key]?.first { $0.id == id }?.messages ?? []
        _ = library.setMessages(messages, replacing: known, of: id, in: key)
    }

    private func bytes(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
    private func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// E3 : toutes les conversations se lisent sans rien écrire ; un fichier abîmé n'en cache aucun autre.
    func testOpenAllReadsEveryBookAndWritesNothing() throws {
        XCTAssertTrue(library().openAll(modelID: "m"), "aucun dossier : rien à lire, pas une panne")
        XCTAssertEqual(failures, [])
        try put(Self.old, "book-a-1.json")
        try put(#"[{"role":"user","text":"q"},{"role":"assistant","text":"r"}]"#, "qwen-b.json")
        try put("abîmé", "book-c.json")
        try put("[]", "qwen.json")
        try put("[]", "book-d.json")
        let before = files(), library = library()
        XCTAssertFalse(library.openAll(modelID: "m"))
        XCTAssertEqual(Set(library.conversations.keys), [.book("a-1"), .book("b")])
        XCTAssertEqual(library.conversations[.book("a-1")]?.count, 2)
        XCTAssertEqual(failures, [.read])
        XCTAssertEqual(files(), before)
        XCTAssertEqual(try bytes("book-c.json"), Data("abîmé".utf8))
    }

    func testReplayLegacyChatAfterDestinationWasWritten() throws {
        let legacy = #"[{"role":"user","text":"question"}]"#
        try put(legacy, "qwen-a.json")
        library().move(from: "a", to: "b", modelID: "m")
        try put(legacy, "qwen-a.json")
        let reopened = library()
        reopened.move(from: "a", to: "b", modelID: "m")
        XCTAssertEqual(reopened.conversations[.book("b")]?.map(\.messages.count), [1])
        XCTAssertEqual(files(), ["book-b.json"])
    }

    /// Revue des dangers du 17/12/2026, B4 : un cours mis à jour change d'identifiant, ses conversations le suivent.
    func testConversationsFollowABookThatChangesId() throws {
        try put(Self.old, "book-a.json")
        let library = library()
        library.move(from: "a", to: "b", modelID: "m")
        library.move(from: "a", to: "b", modelID: "m") // Reprise après un arrêt : rien de plus.
        XCTAssertEqual(files(), ["book-b.json"])
        XCTAssertEqual(library.conversations[.book("b")]?.count, 2)
        XCTAssertNil(library.conversations[.book("a")])
        // Le nouveau livre en avait déjà : rien n'est écrasé.
        try put(#"[{"role":"user","text":"q"}]"#, "qwen-c.json")
        library.move(from: "c", to: "b", modelID: "m")
        XCTAssertEqual(library.conversations[.book("b")]?.map(\.messages.count), [1, 2], "la conversation vide s'efface")
        // Illisible : signalé, laissé en place.
        try put("abîmé", "book-d.json")
        library.move(from: "d", to: "b", modelID: "m")
        XCTAssertEqual(failures, [.write])
        XCTAssertEqual(files(), ["book-b.json", "book-d.json"])
    }

    /// Fichier écrit par la 1.6.9 : pas de date, messages avec et sans pages citées.
    private static let old = """
        [{"id":"6F0A2C9E-4B1D-4E55-9C53-0E6C6B0B8F11","title":"Titre choisi","modelID":"m1","messages":[\
        {"role":"user","text":"q"},{"role":"assistant","text":"r","pages":[4,7],"layoutVersion":2}]},\
        {"id":"11111111-4B1D-4E55-9C53-0E6C6B0B8F22","title":"Nouveau chat","modelID":"m2","messages":[]}]
        """

    func testOldFileIsReadAndRewrittenWithoutLoss() throws {
        try put(Self.old, "book-livre.json")
        let first = library()
        XCTAssertTrue(first.open(book, modelID: "x"))
        let before = try XCTUnwrap(first.conversations[book])
        XCTAssertEqual(before.map(\.title), ["Titre choisi", "Nouveau chat"])
        XCTAssertEqual(before[0].messages[1].pages, [4, 7])
        XCTAssertEqual(before[0].messages[1].layoutVersion, 2)
        XCTAssertNil(before[0].updatedAt)

        put([.init(role: .user, text: "autre")], of: before[1].id, in: book, first)
        let second = library()
        XCTAssertTrue(second.open(book, modelID: "x"))
        let after = try XCTUnwrap(second.conversations[book])
        XCTAssertEqual(after[0], before[0], "la conversation voisine ne change pas")
        XCTAssertEqual(after[1].title, "autre")
        XCTAssertNotNil(after[1].updatedAt)
        XCTAssertEqual(failures, [])
    }

    func testReadingNeverWrites() throws {
        XCTAssertTrue(library().open(book, modelID: "m"))
        XCTAssertEqual(files(), [])
        try put(Self.old, "book-livre.json")
        try put(#"[{"role":"user","text":"ancien"}]"#, "qwen-vieux.json")
        let before = try [bytes("book-livre.json"), bytes("qwen-vieux.json")]
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        XCTAssertTrue(library.open(.book("vieux"), modelID: "m"))
        XCTAssertEqual(library.conversations[.book("vieux")]?.first?.title, "ancien")
        let id = try XCTUnwrap(library.conversations[book]?.first?.id)
        put(try XCTUnwrap(library.conversations[book]?.first?.messages), of: id, in: book, library)  // rien de neuf
        XCTAssertEqual(files(), ["book-livre.json", "qwen-vieux.json"])
        XCTAssertEqual(try [bytes("book-livre.json"), bytes("qwen-vieux.json")], before)
    }

    func testUnreadableFileIsNeverRewritten() throws {
        for (name, key) in [("book-livre.json", book), ("qwen.json", .free), ("qwen-vieux.json", .book("vieux"))] {
            try put("{ pas une conversation", name)
            let before = try bytes(name)
            let library = library()
            XCTAssertFalse(library.open(key, modelID: "m"))
            XCTAssertNil(library.add(modelID: "m", in: key))
            put([.init(role: .user, text: "q")], of: UUID(), in: key, library)
            XCTAssertEqual(try library.delete([UUID()], in: key, modelID: "m"), 0)
            XCTAssertEqual(try bytes(name), before, name)
        }
        XCTAssertEqual(failures, [.read, .read, .read])
        XCTAssertEqual(files(), ["book-livre.json", "qwen-vieux.json", "qwen.json"])
    }

    /// Autre panne que l'absence (ici un dossier à la place du fichier) : jamais prise pour « pas encore de conversation ».
    func testReadFailureIsNotAnEmptyBook() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("book-livre.json"), withIntermediateDirectories: true)
        XCTAssertFalse(library().open(book, modelID: "m"))
        XCTAssertEqual(failures, [.read])
    }

    func testTwoScreensOnTheSameBookKeepBothMessages() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let first = try XCTUnwrap(library.conversations[book]?.first?.id)
        XCTAssertTrue(library.open(book, modelID: "m"), "second écran : même copie")
        put([.init(role: .user, text: "écran A")], of: first, in: book, library)
        let second = try XCTUnwrap(library.add(modelID: "m", in: book))
        put([.init(role: .user, text: "écran B")], of: second, in: book, library)
        let reread = self.library()
        XCTAssertTrue(reread.open(book, modelID: "m"))
        XCTAssertEqual(reread.conversations[book]?.map { $0.messages.first?.text }, ["écran B", "écran A"])
    }

    func testNewChatReusesABlankConversation() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let blank = try XCTUnwrap(library.conversations[book]?.first?.id)
        XCTAssertEqual(library.add(modelID: "autre", in: book), blank)
        XCTAssertEqual(library.conversations[book]?.map(\.modelID), ["autre"])
        library.rename(blank, in: book, to: "Grammaire")
        XCTAssertNotEqual(library.add(modelID: "m", in: book), blank, "vide mais nommée : gardée")
        XCTAssertEqual(library.conversations[book]?.count, 2)
    }

    func testDeletedConversationDoesNotComeBackWithALateAnswer() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let id = try XCTUnwrap(library.conversations[book]?.first?.id)
        put([.init(role: .user, text: "q")], of: id, in: book, library)
        XCTAssertTrue(library.beginAnswer(id, in: book))
        XCTAssertEqual(try library.delete([id], in: book, modelID: "m"), 1)
        put([.init(role: .user, text: "q"), .init(role: .assistant, text: "tard")], of: id, in: book, library)
        library.endAnswer(id)
        XCTAssertFalse(library.beginAnswer(id, in: book), "supprimée : aucune nouvelle question ne peut y partir")
        XCTAssertEqual(library.conversations[book]?.count, 1)
        XCTAssertEqual(library.conversations[book]?.first?.messages, [])
        let reread = self.library()
        XCTAssertTrue(reread.open(book, modelID: "m"))
        XCTAssertEqual(reread.conversations[book]?.first?.messages, [])
    }

    func testFailedWriteIsReportedThenCaughtUp() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let id = try XCTUnwrap(library.conversations[book]?.first?.id)
        try Data().write(to: folder)  // un fichier à la place du dossier : toute écriture échoue
        let messages = [QwenChat.Message(role: .user, text: "q")]
        put(messages, of: id, in: book, library)
        XCTAssertEqual(failures, [.write])
        XCTAssertEqual(library.unsaved, [book])
        XCTAssertEqual(library.conversations[book]?.first?.messages, messages, "la réponse reste à l'écran")
        XCTAssertThrowsError(try library.delete([id], in: book, modelID: "m"))
        XCTAssertEqual(library.conversations[book]?.first?.id, id, "rien n'est supprimé si l'écriture échoue")

        try FileManager.default.removeItem(at: folder)
        library.retry(book)
        XCTAssertEqual(library.unsaved, [])
        let reread = self.library()
        XCTAssertTrue(reread.open(book, modelID: "m"))
        XCTAssertEqual(reread.conversations[book]?.first?.messages, messages)
    }

    /// Revue Codex E1, A : un écran en retard qui se ferme réessaie l'écriture avec la copie commune, pas la sienne.
    func testRetryWritesTheLatestAnswerAndNothingWithoutAFailure() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        library.retry(book)
        XCTAssertEqual(files(), [], "rien n'avait échoué : rien n'est écrit")
        let id = try XCTUnwrap(library.conversations[book]?.first?.id)
        let question = [QwenChat.Message(role: .user, text: "q")], full = question + [.init(role: .assistant, text: "réponse")]
        put(question, of: id, in: book, library)
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        put(full, of: id, in: book, library)
        XCTAssertEqual(library.unsaved, [book])
        try FileManager.default.removeItem(at: folder)
        library.retry(book)
        let reread = self.library()
        XCTAssertTrue(reread.open(book, modelID: "m"))
        XCTAssertEqual(reread.conversations[book]?.first?.messages, full)
    }

    /// Analyse de dérive E1 : un écran en retard n'efface pas la version d'un autre et ne fait rien revenir.
    func testStaleScreenNeverOverwrites() throws {
        for key in [book, ChatLibrary.Key.free] {
            let library = library()
            XCTAssertTrue(library.open(key, modelID: "m"))
            let id = try XCTUnwrap(library.conversations[key]?.first?.id)
            let question = [QwenChat.Message(role: .user, text: "q")], full = question + [.init(role: .assistant, text: "réponse")]
            XCTAssertTrue(library.setMessages(question, replacing: [], of: id, in: key))
            XCTAssertTrue(library.setMessages(full, replacing: question, of: id, in: key))
            XCTAssertFalse(library.setMessages([], replacing: question, of: id, in: key), "vider sans avoir vu la réponse")
            XCTAssertTrue(library.setMessages([], replacing: full, of: id, in: key))
            XCTAssertFalse(library.setMessages(full, replacing: question, of: id, in: key), "réponse tardive après effacement")
            let reread = self.library()
            XCTAssertTrue(reread.open(key, modelID: "m"))
            XCTAssertEqual(reread.conversations[key]?.first?.messages, [])
        }
    }

    /// Supprimée ailleurs : ni l'écran en retard ni une seconde demande ne touchent la voisine.
    func testActionsOnADeletedConversationLeaveTheNeighbourIntact() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let neighbour = try XCTUnwrap(library.conversations[book]?.first?.id)
        put([.init(role: .user, text: "voisine")], of: neighbour, in: book, library)
        let target = try XCTUnwrap(library.add(modelID: "m", in: book))
        XCTAssertEqual(try library.delete([target], in: book, modelID: "m"), 1)
        let before = try bytes("book-livre.json")
        XCTAssertEqual(try library.delete([target], in: book, modelID: "m"), 0)
        library.rename(target, in: book, to: "autre titre")
        XCTAssertFalse(library.setMessages([.init(role: .user, text: "tard")], replacing: [], of: target, in: book))
        XCTAssertEqual(try bytes("book-livre.json"), before)
        XCTAssertEqual(library.conversations[book]?.map(\.title), ["voisine"])
    }

    func testOnlyOneScreenAnswersInAConversation() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let id = try XCTUnwrap(library.conversations[book]?.first?.id)
        XCTAssertTrue(library.beginAnswer(id, in: book))
        XCTAssertFalse(library.beginAnswer(id, in: book))
        library.endAnswer(id)
        XCTAssertTrue(library.beginAnswer(id, in: book))
    }

    func testFreeChatKeepsItsFormat() throws {
        try put(#"[{"role":"user","text":"bonjour"}]"#, "qwen.json")
        let library = library()
        XCTAssertTrue(library.open(.free, modelID: "m"))
        let id = try XCTUnwrap(library.conversations[.free]?.first?.id)
        put([.init(role: .user, text: "bonsoir")], of: id, in: .free, library)
        XCTAssertEqual(try JSONDecoder().decode([QwenChat.Message].self, from: bytes("qwen.json")).map(\.text), ["bonsoir"])
        put([], of: id, in: .free, library)  // « Nouvelle conversation »
        XCTAssertEqual(try JSONDecoder().decode([QwenChat.Message].self, from: bytes("qwen.json")), [])
        XCTAssertEqual(files(), ["qwen.json"])
    }

    /// Recette simulateur du 13/12 : une conversation vide renommée quittait la liste dès qu'une autre était ouverte.
    func testARenamedEmptyConversationIsNotBlank() {
        var conversation = ChatConversation(modelID: "m")
        XCTAssertTrue(conversation.isBlank)
        conversation.title = "Kanji du bois"
        XCTAssertFalse(conversation.isBlank)
        XCTAssertFalse(ChatConversation(modelID: "m", messages: [.init(role: .user, text: "?")]).isBlank)
    }
}
