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

    private func bytes(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
    private func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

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

        first.setMessages([.init(role: .user, text: "autre")], of: before[1].id, in: book)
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
        library.setMessages(try XCTUnwrap(library.conversations[book]?.first?.messages), of: id, in: book)  // rien de neuf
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
            library.setMessages([.init(role: .user, text: "q")], of: UUID(), in: key)
            try library.delete([UUID()], in: key, modelID: "m")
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
        let second = try XCTUnwrap(library.add(modelID: "m", in: book))
        library.setMessages([.init(role: .user, text: "écran A")], of: first, in: book)
        library.setMessages([.init(role: .user, text: "écran B")], of: second, in: book)
        let reread = self.library()
        XCTAssertTrue(reread.open(book, modelID: "m"))
        XCTAssertEqual(reread.conversations[book]?.map { $0.messages.first?.text }, ["écran B", "écran A"])
    }

    func testDeletedConversationDoesNotComeBackWithALateAnswer() throws {
        let library = library()
        XCTAssertTrue(library.open(book, modelID: "m"))
        let id = try XCTUnwrap(library.conversations[book]?.first?.id)
        library.setMessages([.init(role: .user, text: "q")], of: id, in: book)
        XCTAssertTrue(library.beginAnswer(id, in: book))
        try library.delete([id], in: book, modelID: "m")
        library.setMessages([.init(role: .user, text: "q"), .init(role: .assistant, text: "tard")], of: id, in: book)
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
        library.setMessages(messages, of: id, in: book)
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
        library.setMessages(question, of: id, in: book)
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        library.setMessages(full, of: id, in: book)
        XCTAssertEqual(library.unsaved, [book])
        try FileManager.default.removeItem(at: folder)
        library.retry(book)
        let reread = self.library()
        XCTAssertTrue(reread.open(book, modelID: "m"))
        XCTAssertEqual(reread.conversations[book]?.first?.messages, full)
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
        library.setMessages([.init(role: .user, text: "bonsoir")], of: id, in: .free)
        XCTAssertEqual(try JSONDecoder().decode([QwenChat.Message].self, from: bytes("qwen.json")).map(\.text), ["bonsoir"])
        library.setMessages([], of: id, in: .free)  // « Nouvelle conversation »
        XCTAssertEqual(try JSONDecoder().decode([QwenChat.Message].self, from: bytes("qwen.json")), [])
        XCTAssertEqual(files(), ["qwen.json"])
    }
}
