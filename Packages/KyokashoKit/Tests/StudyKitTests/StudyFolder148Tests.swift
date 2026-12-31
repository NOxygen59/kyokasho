// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import StudyKit

/// Sorties de StudyFolder en 1.9.0 (6d91f3df), sur deux livres inventés. Ne pas les régénérer
/// avec l'encodeur testé : une clé disparue passerait inaperçue à la lecture comme à l'écriture.
final class StudyFolder148Tests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var folder: StudyFolder { StudyFolder(root) }
    private let progress = #"{"alsoRight":{"form:source/l#4":["だ"]},"asked":{"source/l#4":"2001-01-01T00:00:00Z"},"lessons":{"source/l":{"best":4,"known":false,"opened":"2001-01-01T00:00:00Z","outOf":5}}}"#
    private let move = #"[{"new":"suite","old":"source"}]"#
    private let lesson = #"{"card":"politesse","forms":[["N","です"]],"id":"l","meaning":"is","notes":["poli"],"number":1,"page":0,"reading":"","title":"です"}"# + "\n"
    private let flower = #"{"answer":0,"choices":["です","だ","の","に"],"order":[],"part":"form","sentence":{"book":"source","cuts":[],"ja":"花です。","key":"source/l#4","lesson":"l","level":"N5","mark":[1,3],"meaning":"is","page":2,"rubies":[],"title":"です","translation":"flower","words":[]},"zone":[1,3]}"#
    private let cat = #"{"answer":0,"choices":["です","だ","の","に"],"order":[],"part":"form","sentence":{"book":"source","cuts":[],"ja":"猫です。","key":"source/l#1","lesson":"l","level":"N5","mark":[1,3],"meaning":"is","page":0,"rubies":[],"title":"です","translation":"cat","words":[]},"zone":[1,3]}"#
    private var draft: String {
        #"{"accepted":[],"answers":[1,null],"flagged":[1],"id":"4518AEA1-92AB-42D7-A7F1-BC5030A5CBD1","level":"N5","limit":300,"mode":"exam","questions":[\#(flower),\#(cat)],"spent":17,"started":"2001-01-01T00:00:00Z"}"#
    }
    private let submitted = "examens/EBD37608-BA3E-4F5A-96F0-6F6C8FB9A116.json"
    private var files: [String: String] {
        [
            "livres/source/livre.json": #"{"control":2,"hasWords":false,"id":"source","layout":"essai","level":"N5","title":"Nuage","version":1}"#,
            "livres/source/lecons.jsonl": lesson,
            "livres/source/pages.json": #"{"0":"a","2":"c"}"#,
            "livres/source/phrases.jsonl": """
                {"cuts":[],"id":"l#1","ja":"猫です。","lesson":"l","mark":[1,3],"page":0,"reading":"ねこです","rubies":[],"state":"sure","translation":"cat","words":[]}
                {"cuts":[],"id":"l#2","ja":"犬です。","lesson":"l","mark":[1,3],"page":0,"reading":"いぬです","rubies":[],"state":"sure","translation":"dog","words":[]}
                {"cuts":[],"id":"l#3","ja":"鳥です。","lesson":"l","mark":[1,3],"page":2,"reading":"とりです","rubies":[],"state":"sure","translation":"bird","words":[]}
                {"cuts":[],"id":"l#4","ja":"花です。","lesson":"l","mark":[1,3],"page":2,"reading":"はなです","rubies":[],"state":"sure","translation":"flower","words":[]}

                """,
            "livres/source/choix.json": #"{"approved":["l#1"],"corrected":{"l#3":{"ja":"鳥です。","original":"島です。","reading":"とりです"}},"rejected":["l#2"],"reserved":["l#4"]}"#,
            "livres/source/francais.json": #"{"cat":"chat"}"#,
            "livres/mots/livre.json": #"{"hasWords":false,"id":"mots","layout":"mots","level":"N5","title":"Mots","version":1}"#,
            "livres/mots/lecons.jsonl": lesson,
            "livres/mots/pages.json": #"{"0":"m"}"#,
            "livres/mots/mots.jsonl": #"{"base":"猫","id":"7","isSure":true,"kind":"名","lesson":"l","meaning":"cat","page":0,"reading":"ねこ","word":"猫"}"# + "\n",
            "livres/mots/phrases.jsonl": "",
            "livres/mots/francais.json": #"{"猫\tcat":"chat"}"#,
            "suivi.json": progress,
            "deplacements.json": move,
            "examens/en-cours.json": draft,
            submitted: #"{"accepted":[0],"answers":[1],"finished":"2001-01-01T00:00:10Z","flagged":[],"id":"EBD37608-BA3E-4F5A-96F0-6F6C8FB9A116","level":"N5","mode":"training","questions":[\#(flower)],"spent":10,"started":"2001-01-01T00:00:00Z"}"#
        ]
    }

    override func setUpWithError() throws {
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testOpeningAndSavingTwiceKeepsEveryField() throws {
        for _ in 0..<2 {
            let disk = folder
            XCTAssertEqual(try disk.bookIds(), ["mots", "source"])
            let book = try disk.book("source"), choices = try disk.choices("source"), words = try disk.book("mots")
            XCTAssertNil(book.pageState)
            XCTAssertNil(book.count)
            XCTAssertEqual(book.pages, [0: "a", 2: "c"])
            XCTAssertEqual(book.reserving(choices), choices)
            XCTAssertEqual(choices.corrected["l#3"]?.original, "島です。")
            XCTAssertEqual(words.french(try XCTUnwrap(words.entries.first)), "chat")
            let log = try disk.progress(), attempt = try XCTUnwrap(disk.attempts().first), pending = try XCTUnwrap(disk.draft())
            XCTAssertEqual(log.lessons["source/l"]?.isDone, true)
            XCTAssertEqual(try disk.attempts().map(\.id), [attempt.id])
            XCTAssertTrue(attempt.isRight(0))
            XCTAssertTrue(ExamBalance([attempt], level: "N5", isRejected: { _ in false }).missed.isEmpty)
            XCTAssertEqual(pending.answers, [1, nil])
            XCTAssertEqual(pending.flagged, [1])
            XCTAssertEqual(pending.spent, 17)
            XCTAssertNil(pending.finished)
            try disk.save(book)
            try disk.save(words)
            try disk.save(log)
            try disk.save(attempt)
            try disk.saveDraft(pending)
            // Pour ces données, les ensembles ont au plus un élément et StudyFolder trie les clés.
            for (path, text) in files { XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path)), text, path) }
        }
    }

    func testRemovalAndRestorationKeepTheCorrectionAndTheReservedSentence() throws {
        let old = try folder.book("source"), choices = try folder.choices("source")
        // Deux pages lues sur quatre ; la page 1, non lue, a été retirée avant la première ouverture.
        var moved = old.following(pages: [0: "a", 1: "c"], count: 3)
        moved.pageState = "coupe"
        try folder.save(moved)
        let reopened = try folder.book("source")
        XCTAssertEqual(reopened.sentences.map(\.page), [0, 0, 1, 1])
        XCTAssertEqual(reopened.pageState, "coupe")
        XCTAssertEqual(reopened.count, 3)
        let before = ["a", "c", "d"], after = ["a", "d"]
        let cut = reopened.following(pages: [0: "a"], count: 2, ids: (before, after))
        try folder.save(cut)
        let kept = try folder.book("source")
        XCTAssertEqual(kept.removedIds, [-1: "c"])
        XCTAssertEqual(kept.sentences.map(\.page), [0, 0, -1, -1])
        XCTAssertEqual(ReservedText(kept, choices).hiding(in: "花です。\n猫です。", page: 0), "猫です。")
        let restored = kept.following(pages: reopened.pages, count: 3, ids: (after, before))
        XCTAssertEqual(restored.sentences, reopened.sentences)
        XCTAssertEqual(try folder.choices("source"), choices)
    }

    func testInterruptedMoveResumesBeforeAndAfterSavingProgress() throws {
        let choices = try folder.choices("source")
        try folder.move(from: "source", to: "suite")
        for _ in 0..<2 {
            let disk = folder, next = try XCTUnwrap(disk.nextMove())
            XCTAssertEqual(next, .init(from: "source", to: "suite"))
            try disk.move(from: next.old, to: next.new)
            try disk.save(disk.progress().renaming(next.old, to: next.new))
        }
        try folder.forgetMove()
        XCTAssertNil(try folder.nextMove())
        XCTAssertEqual(try folder.bookIds(), ["mots", "suite"])
        XCTAssertEqual(try folder.choices("suite"), choices)
        let log = try folder.progress()
        XCTAssertEqual(Array(log.lessons.keys), ["suite/l"])
        XCTAssertEqual(log.lessons["suite/l"]?.best, 4)
        XCTAssertEqual(log.asked, ["suite/l#4": Date(timeIntervalSinceReferenceDate: 0)])
        XCTAssertEqual(log.alsoRight, ["form:suite/l#4": ["だ"]])
        try folder.remove("suite")
        XCTAssertEqual(try folder.draft()?.questions.first?.sentence.ja, "花です。")
        XCTAssertEqual(try folder.attempts().first?.right, 1)
    }

    /// Un JSONL interrompu entre deux lignes est syntaxiquement valide. Ici, choix.json
    /// prouve pourtant qu'il manque des phrases. Même l'import du double intact les perdait.
    func testImportOverTruncatedSentencesDoesNotEraseHandwrittenChoices() throws {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        try folder.export(to: archive)
        defer { try? FileManager.default.removeItem(at: archive) }
        let choices = try folder.choices("source")
        let url = root.appendingPathComponent("livres/source/phrases.jsonl")
        let rows = try String(contentsOf: url).split(separator: "\n")
        let prefix = rows.prefix(2).map { $0 + "\n" }.joined()
        try Data(prefix.utf8).write(to: url)
        _ = try folder.add(contentsOf: archive, work: root.appendingPathComponent("import"),
                           correcting: { ManualReader.applying($1, to: $0, tokens: nil) })
        XCTAssertEqual(try folder.choices("source"), choices, "La correction l#3 et la réserve l#4 doivent survivre.")
    }

    private func cutSentences(_ count: Int) throws {
        let url = root.appendingPathComponent("livres/source/phrases.jsonl"), rows = try String(contentsOf: url).split(separator: "\n")
        try Data(rows.prefix(count).map { $0 + "\n" }.joined().utf8).write(to: url)
    }

    /// La base réimportée date d'avant les derniers choix : ils restent, et le dossier coupé est gardé à côté.
    func testChoicesMadeSinceTheExportSurviveACutList() throws {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        var choices = try folder.choices("source")
        choices.corrected["l#4"] = .init(original: "花です。", ja: "花だ。", reading: "はなだ")
        choices.approved = ["l#1", "l#4"]
        (choices.reserved, choices.rejected) = ([], ["l#2", "l#3"])
        let old = try folder.choices("source")
        try folder.export(to: archive)
        defer { try? FileManager.default.removeItem(at: archive) }
        try folder.save(choices, for: "source")
        try cutSentences(0)
        _ = try folder.add(contentsOf: archive, work: root.appendingPathComponent("import"), correcting: { ManualReader.applying($1, to: $0, tokens: nil) })
        let now = try folder.choices("source"), book = try folder.book("source")
        XCTAssertEqual(book.sentences.map(\.ja), ["猫です。", "犬です。", "鳥です。", "花だ。"])
        XCTAssertEqual(now.corrected, choices.corrected)
        XCTAssertEqual(now.approved, ["l#1", "l#4"])
        XCTAssertEqual(now.rejected, ["l#2", "l#3"])
        XCTAssertTrue(now.reserved.isDisjoint(with: ["l#4"]), "Vue et corrigée : elle ne sert plus d'inédit.")
        XCTAssertNotEqual(old, now)
        let aside = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("livres").path).first { $0.hasPrefix("illisible.source.") })
        XCTAssertEqual(try JSONDecoder().decode(StudyChoices.self, from: Data(contentsOf: root.appendingPathComponent("livres/\(aside)/choix.json"))), choices)
    }

    /// Relu depuis des pages qui ont changé : une correction suit son texte, un simple numéro ne désigne plus rien de sûr.
    func testChoicesOfACutListFollowTheTextOfANewReading() throws {
        let whole = try folder.book("source"), choices = try folder.choices("source")
        try cutSentences(2)
        let cut = try folder.book("source")
        XCTAssertTrue(try folder.remains(of: "source").isDamaged)
        var read = whole
        read.sentences = [whole.sentences[0], whole.sentences[1], whole.sentences[3], whole.sentences[2]].enumerated().map { place, sentence in
            StudySentence(id: "l#\(place + 1)", lesson: "l", page: sentence.page, ja: sentence.ja, reading: sentence.reading, translation: sentence.translation, state: sentence.state)
        }
        var refused = choices
        (refused.reserved, refused.rejected) = ([], ["l#4"])
        let same = refused.following(cut, to: read)
        XCTAssertEqual(same.corrected.keys.sorted(), ["l#4"], "Mêmes pages : le texte passe avant le numéro.")
        XCTAssertEqual(same.rejected, [], "l#4 est maintenant l'oiseau : le refus de la fleur ne le masque pas.")
        var other = StudyBook(id: "source", title: "Nuage", level: "N5", layout: "essai", version: 1, hasWords: false, pages: [0: "a", 2: "z"], lessons: whole.lessons, sentences: read.sentences, control: 2)
        let moved = choices.following(cut, to: other)
        XCTAssertEqual(moved.corrected.keys.sorted(), ["l#4"])
        XCTAssertEqual(moved.reserved, [], "l#4 est maintenant l'oiseau, déjà montré.")
        XCTAssertEqual(moved.approved, ["l#1"])
        // Rien d'autre ne porte ce numéro : le choix attend le retour de sa phrase.
        other.sentences.removeLast(2)
        XCTAssertEqual(choices.following(cut, to: other), choices)
        XCTAssertEqual(choices.following(cut, to: other).known(in: other).reserved, [])
    }

    /// Une base mieux contrôlée, mais coupée : la liste entière d'ici reste, avec ses corrections.
    func testACutImportNeverReplacesAWholeList() throws {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: archive) }
        let whole = try folder.book("source"), choices = try folder.choices("source")
        var better = whole
        better.control = whole.control + 1
        try folder.save(better, choices)
        try cutSentences(2)
        try folder.export(to: archive)
        try folder.save(whole, choices)
        for number in 1...2 {
            _ = try folder.add(contentsOf: archive, work: root.appendingPathComponent("import \(number)"), correcting: { ManualReader.applying($1, to: $0, tokens: nil) })
            XCTAssertEqual(try folder.book("source").sentences.map(\.id), whole.sentences.map(\.id))
            XCTAssertEqual(try folder.choices("source"), choices)
        }
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("livres").path).contains { $0.hasPrefix("illisible.") })
    }

    private var aside: [StudyChoices] {
        get throws {
            let books = root.appendingPathComponent("livres")
            return try FileManager.default.contentsOfDirectory(atPath: books.path).filter { $0.hasPrefix("illisible.") }.map {
                try JSONDecoder().decode(StudyChoices.self, from: Data(contentsOf: books.appendingPathComponent("\($0)/choix.json")))
            }
        }
    }

    /// Coupée sans que rien ne le dise, et mieux contrôlée : elle gagne, mais l'ancien dossier, avec sa correction, reste à côté.
    func testACorrectionWithoutItsSentenceKeepsTheOldFolder() throws {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: archive) }
        let whole = try folder.book("source"), choices = try folder.choices("source")
        var better = whole
        (better.control, better.sentences) = (.max, Array(whole.sentences.prefix(2)))
        try folder.save(StudyChoices(), for: "source")
        try folder.save(better, StudyChoices())
        try folder.export(to: archive)
        try folder.save(whole, choices)
        XCTAssertEqual(try aside, [])
        for number in 1...2 {
            _ = try folder.add(contentsOf: archive, work: root.appendingPathComponent("import \(number)"), correcting: { ManualReader.applying($1, to: $0, tokens: nil) })
            XCTAssertEqual(try folder.book("source").sentences.count, 2)
            XCTAssertEqual(try aside, [choices], "Une seule fois, même importée deux fois.")
        }
    }

    /// Déplacé vers un livre déjà lu : la correction que l'un des deux ne peut plus porter reste à côté.
    func testAMovedBookKeepsTheCorrectionsItCannotCarry() throws {
        let whole = try folder.book("source"), choices = try folder.choices("source")
        var short = whole
        (short.id, short.control, short.sentences) = ("cible", 9, Array(whole.sentences.prefix(2)))
        try folder.save(short, StudyChoices())
        try folder.move(from: "source", to: "cible")
        XCTAssertEqual(try folder.bookIds().filter { $0 == "source" }, [])
        XCTAssertEqual(try aside, [choices])
    }

    /// La même phrase corrigée autrement dans les deux livres : celle de la destination reste, l'autre n'est pas perdue.
    func testTwoCorrectionsOfOneSentenceAreBothKept() throws {
        let whole = try folder.book("source"), choices = try folder.choices("source")
        var there = ManualReader.applying(choices, to: whole, tokens: nil), other = choices
        (there.id, there.control) = ("cible", 9)
        for (id, one) in choices.corrected {
            other.corrected[id] = .init(original: one.original, ja: one.ja + "！", reading: one.reading)
            there.sentences = there.sentences.map { sentence in
                var sentence = sentence
                if sentence.id == id { sentence.ja = one.ja + "！" }
                return sentence
            }
        }
        try folder.save(there, other)
        try folder.move(from: "source", to: "cible")
        XCTAssertEqual(try folder.choices("cible").corrected, other.corrected)
        XCTAssertEqual(try aside, [choices])
    }

    /// Deux exemplaires d'une phrase, corrigés chacun à sa façon, dont un seul reste dans la nouvelle lecture ; une retouche voulue ne garde rien.
    func testCorrectionsOfTwinsAreNotMergedSilently() throws {
        var whole = try folder.book("source"), choices = try folder.choices("source")
        let id = try XCTUnwrap(choices.corrected.keys.first), one = try XCTUnwrap(choices.corrected[id])
        whole.sentences[0].ja = one.original
        choices.corrected[whole.sentences[0].id] = .init(original: one.original, ja: "空です。", reading: "そらです")
        choices.corrected[id] = .init(original: one.original, ja: one.ja, reading: one.reading + "ね")
        try folder.save(whole, choices, isEdit: true)
        XCTAssertEqual(try aside, [])
        var short = whole
        short.sentences = [whole.sentences[0]]
        try folder.save(short, choices.following(whole, to: short))
        XCTAssertEqual(try aside, [choices])
    }

    /// Une copie rangée sous le nom d'un autre examen ne dit rien de celui-ci.
    func testADraftIsNotDroppedForTheCopyOfAnother() throws {
        let draft = try XCTUnwrap(folder.draft())
        var other = ExamAttempt(level: draft.level, mode: draft.mode, limit: draft.limit, questions: draft.questions)
        other.finished = Date()
        try folder.save(other)
        let exams = root.appendingPathComponent("examens"), url = exams.appendingPathComponent("\(draft.id.uuidString).json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.moveItem(at: exams.appendingPathComponent("\(other.id.uuidString).json"), to: url)
        XCTAssertNil(try folder.submittedDraft())
        XCTAssertEqual(try folder.draft()?.id, draft.id)
    }

    /// La 148 s'est arrêtée après l'écriture de la copie, avant l'effacement du brouillon.
    /// Le rendre à nouveau écraserait le résultat, puisque le nom de fichier est le même UUID.
    func testSubmittedExamIsNotResumedAfterAnInterruptedSubmission() throws {
        let id = try XCTUnwrap(folder.draft()?.id)
        let finished = #"{"accepted":[],"answers":[1,null],"finished":"2001-01-01T00:00:17Z","flagged":[1],"id":"4518AEA1-92AB-42D7-A7F1-BC5030A5CBD1","level":"N5","limit":300,"mode":"exam","questions":[\#(flower),\#(cat)],"spent":17,"started":"2001-01-01T00:00:00Z"}"#
        try Data(finished.utf8).write(to: root.appendingPathComponent("examens/\(id.uuidString).json"))
        let reopened = folder
        let result = try XCTUnwrap(reopened.attempts().first { $0.id == id })
        XCTAssertNotNil(result.finished)
        XCTAssertEqual(result.answers, [1, nil])
        XCTAssertNil(try reopened.draft()?.id, "Une copie déjà rendue ne doit plus être proposée à la reprise.")
    }

    func testDamagedFilesAreNotMistakenForMissingFiles() throws {
        let empty = StudyFolder(root.appendingPathComponent("absent"))
        XCTAssertNil(try empty.draft())
        XCTAssertNil(try empty.nextMove())
        XCTAssertEqual(try empty.progress(), StudyProgress())
        XCTAssertEqual(try empty.choices("source"), StudyChoices())
        let book = try folder.book("source")
        for path in ["suivi.json", "deplacements.json", "examens/en-cours.json", submitted, "livres/source/choix.json", "livres/source/francais.json", "livres/source/pages.json", "livres/source/livre.json"] {
            let url = root.appendingPathComponent(path), original = try Data(contentsOf: url)
            for damaged in [Data(), original.dropLast()] {
                try damaged.write(to: url)
                switch path {
                case "suivi.json": XCTAssertThrowsError(try folder.progress())
                case "deplacements.json": XCTAssertThrowsError(try folder.note(.init(from: "suite", to: "fin")))
                case "examens/en-cours.json": XCTAssertThrowsError(try folder.draft())
                case submitted:
                    var failures = 0
                    XCTAssertTrue(try folder.attempts { _ in failures += 1 }.isEmpty)
                    XCTAssertEqual(failures, 1)
                    XCTAssertNotNil(try folder.draft())
                case "livres/source/choix.json", "livres/source/francais.json": XCTAssertThrowsError(try folder.save(book))
                default: XCTAssertNil(try folder.intact("source"))
                }
                XCTAssertEqual(try Data(contentsOf: url), damaged, path)
            }
            try original.write(to: url)
        }
    }
}
