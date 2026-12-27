// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import ZIPFoundation

/// Le kit sur disque : un dossier par manuel, en texte lisible sans l'app, et le suivi (examens, leçons vues) à côté.
///
///     LISEZ-MOI.md
///     suivi.json                 leçons vues, phrases déjà posées, réponses acceptées en plus
///     examens/<date>.json        un examen passé par fichier
///     livres/<identifiant>/      livre.json, pages.json, lecons.jsonl, phrases.jsonl, mots.jsonl, choix.json, francais.json
///
/// `lecons.jsonl`, `phrases.jsonl` et `mots.jsonl` se refont en relisant le manuel ; `choix.json`, `francais.json`, `suivi.json` et
/// `examens/` non : une relecture ne les réécrit jamais.
public struct StudyFolder: Sendable {
    public let root: URL
    public init(_ root: URL) { self.root = root }

    private var books: URL { root.appendingPathComponent("livres", isDirectory: true) }
    private var exams: URL { root.appendingPathComponent("examens", isDirectory: true) }
    private func folder(_ id: String) -> URL { books.appendingPathComponent(id, isDirectory: true) }

    private struct Cover: Codable { let id, title, level: String; let layout: String?; let version: Int; let hasWords: Bool; let control: Int? }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    // MARK: - Livres

    /// Identifiants des livres rangés. `pages.json` est écrit en dernier : sans lui, l'écriture d'un livre n'est pas finie, il n'est pas là.
    public func bookIds() throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: books.path).filter { Self.isSafe($0) && FileManager.default.fileExists(atPath: folder($0).appendingPathComponent("pages.json").path) }.sorted()
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    public func book(_ id: String) throws -> StudyBook {
        let folder = folder(id)
        let cover: Cover = try read(folder.appendingPathComponent("livre.json"))
        let book = StudyBook(id: id, title: cover.title, level: cover.level, layout: cover.layout, version: cover.version, hasWords: cover.hasWords,
                         pages: try read(folder.appendingPathComponent("pages.json")), lessons: try readLines(folder.appendingPathComponent("lecons.jsonl")),
                         sentences: try readLines(folder.appendingPathComponent("phrases.jsonl")), entries: cover.layout == VocabularyPages.name ? try optional { try readLines(folder.appendingPathComponent("mots.jsonl")) } ?? [] : [],
                         french: try french(id), control: cover.control ?? 0)
        guard book.sentences.allSatisfy(\.isWellFormed), Set(book.entries.map(\.id)).count == book.entries.count, Set(book.sentences.map(\.id)).count == book.sentences.count, Set(book.lessons.map(\.id)).count == book.lessons.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return book
    }

    /// Absent : aucun choix encore. Illisible : erreur, pour ne jamais écrire des choix vides par-dessus.
    public func choices(_ id: String) throws -> StudyChoices {
        try optional { try read(folder(id).appendingPathComponent("choix.json")) } ?? StudyChoices()
    }

    /// Textes du manuel en français, d'après leur texte d'origine.
    public func french(_ id: String) throws -> [String: String] { try optional { try read(folder(id).appendingPathComponent("francais.json")) } ?? [:] }

    public func save(french: [String: String], for id: String) throws {
        guard Self.isSafe(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        try write(Self.encoder.encode(french), folder(id).appendingPathComponent("francais.json"))
    }

    /// `nil` : pas de fichier. Illisible : erreur.
    private func optional<Value>(_ body: () throws -> Value) throws -> Value? { do { return try body() } catch CocoaError.fileReadNoSuchFile { return nil } }

    /// `pages.json` en dernier : interrompue avant, l'écriture est refaite à la prochaine ouverture, puisque les empreintes diffèrent.
    public func save(_ book: StudyBook) throws {
        guard Self.isSafe(book.id) else { throw CocoaError(.fileWriteInvalidFileName) }
        let folder = folder(book.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeReadme()
        try write(lines(book.lessons), folder.appendingPathComponent("lecons.jsonl"))
        try write(lines(book.sentences), folder.appendingPathComponent("phrases.jsonl"))
        if book.isWordList { try write(lines(book.entries), folder.appendingPathComponent("mots.jsonl")) }
        try write(Self.encoder.encode(Cover(id: book.id, title: book.title, level: book.level, layout: book.layout, version: book.version, hasWords: book.hasWords, control: book.control > 0 ? book.control : nil)),
                  folder.appendingPathComponent("livre.json"))
        try write(Self.encoder.encode(book.pages), folder.appendingPathComponent("pages.json"))
    }

    public func save(_ choices: StudyChoices, for id: String) throws {
        guard Self.isSafe(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        // Triés : le fichier ne change que si les choix changent.
        try write(Self.encoder.encode(Sorted(choices)), folder(id).appendingPathComponent("choix.json"))
    }

    private struct Sorted: Encodable {
        let reserved, approved, rejected: [String], corrected: [String: StudyChoices.Correction]
        init(_ choices: StudyChoices) {
            (reserved, approved, rejected, corrected) = (choices.reserved.sorted(), choices.approved.sorted(), choices.rejected.sorted(), choices.corrected)
        }
    }

    public func remove(_ id: String) throws {
        guard Self.isSafe(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.removeItem(at: folder(id))
    }

    /// Le livre a changé d'identifiant (pages ajoutées ou retirées) : ses choix et son suivi le suivent.
    public func move(from old: String, to new: String) throws {
        // Sur un disque qui confond majuscules et minuscules, ce serait le même dossier : le retirer perdrait tout.
        guard Self.isSafe(old), Self.isSafe(new), old.lowercased() != new.lowercased(), FileManager.default.fileExists(atPath: folder(old).path) else { return }
        let progress = try self.progress(), renamed = progress.renaming(old, to: new)
        if renamed != progress { try save(renamed) }
        guard FileManager.default.fileExists(atPath: folder(new).path) else { return try FileManager.default.moveItem(at: folder(old), to: folder(new)) }
        var choices = try choices(new)
        choices.merge(try following(self.choices(old), of: { try self.book(old) }, to: new))
        try save(choices, for: new)
        try add(try french(old), to: new)
        try remove(old)
    }

    /// Les choix faits sur une autre lecture du même livre : c'est le texte de la phrase qui compte, son numéro a pu changer.
    private func following(_ choices: StudyChoices, of book: () throws -> StudyBook, to id: String) throws -> StudyChoices {
        guard choices != StudyChoices(), try bookIds().contains(id) else { return choices }
        return choices.following(try book(), to: try self.book(id))
    }

    /// Un identifiant devient un nom de dossier : ni « .. », ni « / », même dans une base importée.
    static func isSafe(_ id: String) -> Bool { id.range(of: "^[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil }

    // MARK: - Suivi et examens

    public func progress() throws -> StudyProgress {
        do { return try read(root.appendingPathComponent("suivi.json")) } catch CocoaError.fileReadNoSuchFile { return StudyProgress() }
    }

    public func save(_ progress: StudyProgress) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try write(Self.encoder.encode(progress), root.appendingPathComponent("suivi.json"))
    }

    /// Examens passés, le plus récent d'abord. Un fichier illisible est passé, et signalé à `failure`.
    public func attempts(failure: (Error) -> Void = { _ in }) throws -> [ExamAttempt] {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: exams.path) } catch CocoaError.fileReadNoSuchFile { return [] }
        return names.filter { $0.hasSuffix(".json") && $0 != Self.draftName }.compactMap { name in
            do { return try attempt(name) } catch { failure(error); return nil }
        }.sorted { $0.started > $1.started }
    }

    private func attempt(_ name: String) throws -> ExamAttempt {
        let attempt: ExamAttempt = try read(exams.appendingPathComponent(name))
        guard attempt.isWellFormed else { throw CocoaError(.fileReadCorruptFile) }
        return attempt
    }

    private static let draftName = "en-cours.json"
    public func save(_ attempt: ExamAttempt) throws {
        try FileManager.default.createDirectory(at: exams, withIntermediateDirectories: true)
        try write(Self.encoder.encode(attempt), exams.appendingPathComponent("\(attempt.id.uuidString).json"))
    }

    /// L'examen commencé, retrouvé si l'app est fermée au milieu. `nil` l'efface.
    public func saveDraft(_ attempt: ExamAttempt?) throws {
        let url = exams.appendingPathComponent(Self.draftName)
        guard let attempt else {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: exams, withIntermediateDirectories: true)
        try write(Self.encoder.encode(attempt), url)
    }

    /// Un examen commencé qui ne se lit plus : gardé sous un autre nom, pour ne jamais écrire par-dessus.
    public func setDraftAside() throws {
        let url = exams.appendingPathComponent(Self.draftName)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.moveItem(at: url, to: exams.appendingPathComponent("illisible-\(UUID().uuidString).txt"))
    }

    public func draft() throws -> ExamAttempt? {
        do { return try attempt(Self.draftName) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    // MARK: - Emporter, reprendre

    /// Toute la base dans un fichier `.zip`.
    public func export(to url: URL) throws {
        try writeReadme()
        try FileManager.default.zipItem(at: root, to: url, shouldKeepParent: false, compressionMethod: .deflate)
    }

    public struct Imported: Equatable, Sendable { public var added = 0, merged = 0, exams = 0 }

    /// Ajoute une base exportée à celle-ci, sans doublon : un livre déjà là garde sa lecture et reçoit les choix qu'il n'avait pas. Un livre
    /// contrôlé à la main remplace la lecture de l'app ; `correcting` y remet les corrections faites ici.
    /// Tout est lu et vérifié avant la première écriture. `work` : dossier vide, effacé par l'appelant.
    /// Un examen illisible est passé, et signalé à `failure`.
    public func add(contentsOf archive: URL, work: URL, correcting: (StudyBook, StudyChoices) -> StudyBook = { book, _ in book }, failure: (Error) -> Void = { _ in }) throws -> Imported {
        try Self.unzip(archive, to: work)
        let other = StudyFolder(work)
        let ids = try other.bookIds()
        let progress = try other.progress(), attempts = try other.attempts(failure: failure)
        guard !ids.isEmpty || !attempts.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let incoming = try ids.map { (book: try other.book($0), choices: try other.choices($0)) }
        let here = Set(try bookIds()), mine = try self.progress(), known = Set(try self.attempts().map(\.id))
        let merged = try incoming.filter { here.contains($0.book.id) }.map { item in
            var choices = try self.choices(item.book.id)
            choices.merge(try following(item.choices, of: { item.book }, to: item.book.id))
            return (id: item.book.id, choices: choices)
        }
        var out = Imported()
        for item in incoming where !here.contains(item.book.id) {
            // Des choix sans leur livre : un import interrompu, repris ici sans les perdre.
            var choices = try self.choices(item.book.id)
            choices.merge(item.choices)
            try save(choices, for: item.book.id)
            try add(item.book.french, to: item.book.id)
            try save(item.book)
            out.added += 1
        }
        for item in merged {
            if let book = incoming.first(where: { $0.book.id == item.id })?.book, case let old = try self.book(item.id), book.control > old.control {
                // Interrompu ici, le livre n'est plus là : il est relu, ou réimporté.
                try FileManager.default.removeItem(at: folder(item.id).appendingPathComponent("pages.json"))
                var choices = try self.choices(item.id).following(old, to: book)
                choices.merge(try other.choices(item.id))
                choices = book.reserving(choices)
                try save(choices, for: item.id)
                try add(book.french, to: item.id)
                try save(correcting(book.pages == old.pages ? book : book.following(pages: old.pages), choices))
                out.merged += 1
                continue
            }
            try save(item.choices, for: item.id)
            try add(incoming.first { $0.book.id == item.id }?.book.french ?? [:], to: item.id)
            out.merged += 1
        }
        for attempt in attempts where !known.contains(attempt.id) { try save(attempt); out.exams += 1 }
        try save(mine.merging(progress))
        return out
    }

    /// Le français reçu complète celui qui est là et le remplace : une base refaite sur le Mac apporte ses corrections.
    private func add(_ french: [String: String], to id: String) throws {
        guard !french.isEmpty else { return }
        try save(french: try self.french(id).merging(french) { _, new in new }, for: id)
    }

    /// Décompression bornée : ni chemin qui sort du dossier, ni archive qui remplirait l'iPad.
    private static func unzip(_ url: URL, to folder: URL) throws {
        let archive = try Archive(url: url, accessMode: .read)
        var total: UInt64 = 0, count = 0
        for entry in archive where entry.type == .file {
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !parts.contains(".."), !entry.path.hasPrefix("/") else { throw CocoaError(.fileReadInvalidFileName) }
            // Le Mac ajoute ses propres fichiers en recompressant un dossier.
            if parts.first == "__MACOSX" || parts.last == ".DS_Store" { continue }
            total += entry.uncompressedSize
            count += 1
            guard total <= 300_000_000, count <= 20_000 else { throw CocoaError(.fileReadTooLarge) }
            let target = folder.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try archive.extract(entry, to: target)
            // La taille annoncée peut mentir.
            let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard UInt64(size) <= entry.uncompressedSize else { throw CocoaError(.fileReadCorruptFile) }
        }
    }

    // MARK: - Lecture, écriture

    private func read<Value: Decodable>(_ url: URL) throws -> Value { try Self.decoder.decode(Value.self, from: Data(contentsOf: url)) }
    private func readLines<Value: Decodable>(_ url: URL) throws -> [Value] {
        try Data(contentsOf: url).split(separator: 0x0A).map { try Self.decoder.decode(Value.self, from: $0) }
    }
    private func lines<Value: Encodable>(_ values: [Value]) throws -> Data {
        try values.reduce(into: Data()) { $0.append(try Self.encoder.encode($1)); $0.append(0x0A) }
    }
    private func write(_ data: Data, _ url: URL) throws { try data.write(to: url, options: .atomic) }

    private func writeReadme() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("LISEZ-MOI.md"), text = Data(Self.readme.utf8)
        if (try? Data(contentsOf: url)) != text { try write(text, url) } // absent ou ancien : réécrit
    }

    static let readme = """
    # Ma base de japonais (Kyōkasho)

    Leçons et phrases tirées des manuels de NOxygen59, lus par l'app. Rien n'est inventé : chaque phrase vient d'une page.
    Usage personnel : ces textes appartiennent à leurs éditeurs, ils ne se publient pas.

    ## Fichiers

    - `livres/<identifiant>/livre.json` : titre, niveau, mise en page reconnue (`layout`), version du lecteur. `control` : contrôlé à la main,
      l'app ne le relit plus.
    - `livres/<identifiant>/lecons.jsonl` : une leçon par ligne. `id` (titre, stable), `number`, `title`, `reading`, `page`
      (à partir de 0), `meaning`, `forms` (constructions), `notes`.
    - `livres/<identifiant>/phrases.jsonl` : une phrase par ligne. `id` = `<leçon>#<numéro>`, `ja`, `reading` (ligne de lecture du
      livre), `translation`, `page`, `rubies` (furigana), `mark` (place de la tournure), `words`, `cuts` (où la phrase se coupe).
      `state` : `sure` (la lecture du livre confirme la phrase), `plausible` (bonne pour le cours, une lecture inhabituelle),
      `doubtful` (les deux lignes se contredisent), `incomplete` (il manque une ligne).
    - `livres/<identifiant>/mots.jsonl` : livre de mots seulement, un mot par ligne. `id` (numéro imprimé), `word`, `base` (forme à
      chercher), `reading`, `kind`, `meaning`, `lesson`, `page`, `isSure`. Sa phrase est `mot#<id>` dans `phrases.jsonl`.
    - `livres/<identifiant>/francais.json` : `texte du manuel` → `texte en français`, pour les sens, remarques et traductions.
    - `livres/<identifiant>/choix.json` : les choix faits à la main. `reserved` = phrases gardées pour l'examen, jamais montrées dans
      le cours ; `approved`, `rejected`, `corrected`.
    - `livres/<identifiant>/pages.json` : empreinte du texte de chaque page, pour ne relire que ce qui change.
    - `suivi.json` et `examens/` : leçons vues, phrases déjà posées, examens passés.

    Les positions (`start`, `end`, `mark`, `cuts`) comptent des caractères, à partir de 0, fin exclue.

    ## Entretien

    - `lecons.jsonl`, `phrases.jsonl` et `mots.jsonl` se refont depuis les pages : corriger le texte de la page, ou passer par « Ma base ».
      Ceux d'un livre contrôlé (`control`) sont la bonne version : les corriger ici, puis augmenter `control` d'un.
    - `choix.json`, `francais.json`, `suivi.json` et `examens/` sont uniques : les sauvegarder.
    - Un nouveau type de manuel demande un lecteur de plus dans `StudyKit/ManualReader.swift`.
    """
}
