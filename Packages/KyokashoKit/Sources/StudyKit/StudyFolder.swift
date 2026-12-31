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

    private struct Cover: Codable { let id, title, level: String; let layout: String?; let version: Int; let hasWords: Bool; let control, count: Int?; let isPartial: Bool?; let pageState: String?; let removedIds: [Int: String]? }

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

    /// Identifiants des livres rangés. Sans `pages.json`, l'écriture d'un livre n'est pas finie : il n'est pas là.
    public func bookIds() throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: books.path).filter { Self.isSafe($0) && FileManager.default.fileExists(atPath: folder($0).appendingPathComponent("pages.json").path) }.sorted()
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    public func book(_ id: String) throws -> StudyBook {
        let folder = folder(id)
        let cover: Cover = try read(folder.appendingPathComponent("livre.json"))
        var book = StudyBook(id: id, title: cover.title, level: cover.level, layout: cover.layout, version: cover.version, hasWords: cover.hasWords,
                         pages: try read(folder.appendingPathComponent("pages.json")), lessons: try readLines(folder.appendingPathComponent("lecons.jsonl")),
                         sentences: try readLines(folder.appendingPathComponent("phrases.jsonl")), entries: cover.layout == VocabularyPages.name ? try optional { try readLines(folder.appendingPathComponent("mots.jsonl")) } ?? [] : [],
                         french: try french(id), control: cover.control ?? 0)
        // Le livre d'un document remplacé garde l'ancien identifiant jusqu'à sa première écriture : ses pages ne sont plus les mêmes.
        (book.count, book.isPartial, book.removedIds, book.pageState) = (cover.count, cover.isPartial, cover.removedIds, cover.id == id ? cover.pageState : nil)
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

    /// Le livre, ses choix et son français d'un seul geste : préparés à côté, puis échangés avec l'ancien dossier. Interrompu, l'ancien
    /// reste entier. Sans `choices`, ceux du disque restent ; le français du disque est complété, jamais perdu.
    /// `isRepair` : l'ancien dossier, abîmé, n'est pas lu ; il est gardé à côté, dans le même geste. Il l'est aussi, d'où que vienne le
    /// nouveau, quand une correction faite à la main n'a pas retrouvé sa phrase. `isEdit` : la correction vient d'être refaite, exprès.
    public func save(_ book: StudyBook, _ choices: StudyChoices? = nil, isRepair: Bool = false, isEdit: Bool = false) throws {
        guard Self.isSafe(book.id) else { throw CocoaError(.fileWriteInvalidFileName) }
        let choices = try choices ?? self.choices(book.id), french = isRepair ? book.french : try self.french(book.id).merging(book.french) { _, new in new }
        let target = self.folder(book.id), folder = books.appendingPathComponent(".en-cours-" + book.id, isDirectory: true)
        try writeReadme()
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(lines(book.lessons), folder.appendingPathComponent("lecons.jsonl"))
        try write(lines(book.sentences), folder.appendingPathComponent("phrases.jsonl"))
        if book.isWordList { try write(lines(book.entries), folder.appendingPathComponent("mots.jsonl")) }
        try write(Self.encoder.encode(Cover(id: book.id, title: book.title, level: book.level, layout: book.layout, version: book.version, hasWords: book.hasWords, control: book.control > 0 ? book.control : nil, count: book.count, isPartial: book.isPartial, pageState: book.pageState, removedIds: book.removedIds)),
                  folder.appendingPathComponent("livre.json"))
        // Triés : le fichier ne change que si les choix changent.
        if choices != StudyChoices() { try write(Self.encoder.encode(Sorted(choices)), folder.appendingPathComponent("choix.json")) }
        if !french.isEmpty { try write(Self.encoder.encode(french), folder.appendingPathComponent("francais.json")) }
        try write(Self.encoder.encode(book.pages), folder.appendingPathComponent("pages.json"))
        guard FileManager.default.fileExists(atPath: target.path) else { return try FileManager.default.moveItem(at: folder, to: target) }
        let keepsOld = isRepair || !isEdit && (try? self.choices(book.id))?.losesCorrection(in: choices) ?? true
        _ = try keepsOld ? FileManager.default.replaceItemAt(target, withItemAt: folder, backupItemName: Self.asideName(book.id), options: .withoutDeletingBackupItem) : FileManager.default.replaceItemAt(target, withItemAt: folder)
    }

    public func save(_ choices: StudyChoices, for id: String) throws {
        guard Self.isSafe(id) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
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

    // MARK: - Fichiers abîmés

    /// Abîmé pour de bon, et pas seulement hors de portée en ce moment.
    static func isBroken(_ error: Error) -> Bool { error is DecodingError || [.fileReadCorruptFile, .fileReadNoSuchFile].contains((error as? CocoaError)?.code) }

    /// Le livre et ses choix ; `nil` s'il ne se lit plus, ou s'il n'est pas là.
    public func intact(_ id: String) throws -> (book: StudyBook, choices: StudyChoices)? { do { return (try book(id), try choices(id)) } catch where Self.isBroken(error) { return nil } }

    /// Un nom qui n'est pas celui d'un livre : l'app ne le lit pas.
    private static func asideName(_ id: String) -> String { "illisible.\(id).\(UUID().uuidString)" }

    /// Gardé à côté : jamais effacé, jamais écrasé.
    private func setAside(_ id: String) throws {
        guard FileManager.default.fileExists(atPath: folder(id).path) else { return }
        try FileManager.default.moveItem(at: folder(id), to: books.appendingPathComponent(Self.asideName(id), isDirectory: true))
    }

    /// Ce qui reste d'un livre à relire depuis ses pages : ses choix et son français. `isDamaged` : à écrire avec `isRepair`, qui garde l'ancien.
    public func remains(of id: String) throws -> (choices: StudyChoices, french: [String: String], isDamaged: Bool) {
        if let book = try intact(id) { return (book.choices, book.book.french, Self.isCut(book)) }
        func readable<Value>(_ none: Value, _ body: () throws -> Value) throws -> Value { do { return try body() } catch where Self.isBroken(error) { return none } }
        return (try readable(StudyChoices()) { try choices(id) }, try readable([:]) { try french(id) }, FileManager.default.fileExists(atPath: folder(id).path))
    }

    /// Le suivi, s'il se lit. Abîmé : mis de côté, signalé à `failure`, et un nouveau commence. Hors de portée : erreur, rien ne bouge.
    public func progress(settingAside failure: (Error) -> Void) throws -> StudyProgress {
        do { return try progress() } catch where Self.isBroken(error) {
            try FileManager.default.moveItem(at: root.appendingPathComponent("suivi.json"), to: root.appendingPathComponent("suivi-illisible-\(UUID().uuidString).txt"))
            failure(error)
            return StudyProgress()
        }
    }

    private typealias Version = (book: StudyBook, choices: StudyChoices)
    private static func isCut(_ version: Version) -> Bool { !version.choices.missing(in: version.book).isEmpty }
    /// Remet sur un livre les corrections faites à la main ; donné par l'appelant, qui a l'analyseur japonais.
    public typealias Correcting = (StudyBook, StudyChoices) -> StudyBook

    /// Deux lectures d'un même livre : la mieux contrôlée reste, avec les choix des deux, qui suivent le texte de leurs phrases. Une liste de
    /// phrases coupée ne remplace jamais une liste entière ; à contrôle égal, l'entière remplace la coupée.
    /// `moving` : `mine` est une simple lecture du nouveau document ; `other` sait aussi ce qu'il y avait sur les pages retirées.
    private func joined(_ mine: Version, _ other: Version, _ correcting: Correcting, moving: Bool = false) -> Version {
        let isMineCut = Self.isCut(mine), isOtherCut = Self.isCut(other), isBetter = other.book.control > mine.book.control
        let takesOther = isMineCut == isOtherCut ? isBetter : isMineCut && other.book.control >= mine.book.control
        var book = takesOther ? other.book.following(pages: mine.book.present, count: mine.book.count)
            : moving && mine.book.control == 0 ? other.book.renewed(by: mine.book) : mine.book
        (book.id, book.pageState) = (mine.book.id, mine.book.pageState)
        book.french = mine.book.french.merging(other.book.french) { _, new in new } // une base refaite sur le Mac apporte ses corrections
        var choices = mine.choices.following(mine.book, to: book)
        choices.merge(other.choices.following(other.book, to: book), isChecked: isBetter)
        // Liste entière : un choix qui n'y retrouve pas sa phrase la ferait passer pour coupée.
        if !(takesOther ? isOtherCut : isMineCut) { choices = choices.known(in: book) }
        book = correcting(book, choices)
        return (book, book.reserving(choices))
    }

    /// Le livre a changé d'identifiant (pages ajoutées ou retirées) : ses choix le suivent. Son suivi, c'est l'appelant qui l'écrit.
    /// Refait, il ne change plus rien.
    public func move(from old: String, to new: String, correcting: Correcting = { book, _ in book }) throws {
        // Sur un disque qui confond majuscules et minuscules, ce serait le même dossier : le retirer perdrait tout.
        guard Self.isSafe(old), Self.isSafe(new), old.lowercased() != new.lowercased(), FileManager.default.fileExists(atPath: folder(old).path) else { return }
        guard try bookIds().contains(new) else {
            try setAside(new) // un dossier sans livre peut encore contenir des choix
            return try FileManager.default.moveItem(at: folder(old), to: folder(new))
        }
        guard let moved = try intact(old) else { return try setAside(old) }
        guard let there = try intact(new) else {
            try setAside(new)
            return try FileManager.default.moveItem(at: folder(old), to: folder(new))
        }
        let both = joined(there, moved, correcting, moving: true)
        try save(both.book, both.choices, isRepair: Self.isCut(there))
        if Self.isCut(moved) || moved.choices.losesCorrection(in: both.choices) { try setAside(old) } else { try remove(old) }
    }

    public struct Move: Codable, Equatable, Sendable {
        public let old, new: String
        public init(from old: String, to new: String) { (self.old, self.new) = (old, new) }
    }
    private var moves: URL { root.appendingPathComponent("deplacements.json") }
    /// Un déplacement peut être noté pendant qu'un autre se termine.
    private static let movesLock = NSLock()

    /// Note un déplacement avant de le faire : si l'app s'arrête au milieu, il est repris au lancement suivant.
    public func note(_ move: Move) throws {
        try Self.movesLock.withLock {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let noted: [Move] = try optional { try read(moves) } ?? []
            try write(Self.encoder.encode(noted + [move]), moves)
        }
    }

    /// Le plus ancien déplacement noté : à faire, puis à oublier une fois le livre et le suivi écrits.
    public func nextMove() throws -> Move? { try Self.movesLock.withLock { try optional { try read(moves) as [Move] }?.first } }

    public func forgetMove() throws {
        try Self.movesLock.withLock {
            let left = Array((try read(moves) as [Move]).dropFirst())
            if left.isEmpty { try FileManager.default.removeItem(at: moves) } else { try write(Self.encoder.encode(left), moves) }
        }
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

    /// Déjà rendu, il ne l'est pas : le rendre encore écraserait sa copie.
    public func draft() throws -> ExamAttempt? { try submittedDraft() == nil ? storedDraft() : nil }

    /// La copie rendue d'un examen dont le commencement est resté : l'app s'est arrêtée entre les deux.
    public func submittedDraft() throws -> ExamAttempt? {
        guard let draft = try storedDraft(), let copy = try? attempt("\(draft.id.uuidString).json"), copy.id == draft.id, copy.finished != nil else { return nil }
        return copy
    }

    private func storedDraft() throws -> ExamAttempt? { try optional { try attempt(Self.draftName) } }

    // MARK: - Emporter, reprendre

    /// Toute la base dans un fichier `.zip`.
    public func export(to url: URL) throws {
        try writeReadme()
        try FileManager.default.zipItem(at: root, to: url, shouldKeepParent: false, compressionMethod: .deflate)
    }

    /// `progress` : le suivi de la base ajoutée, que l'appelant réunit au sien.
    public struct Imported: Equatable, Sendable { public var added = 0, merged = 0, exams = 0, unread = 0, progress = StudyProgress() }

    /// Ajoute une base exportée à celle-ci, sans doublon : un livre déjà là garde sa lecture et reçoit les choix qu'il n'avait pas ; un livre
    /// contrôlé à la main remplace la lecture de l'app, et un livre abîmé est mis de côté.
    /// Tout est lu et vérifié avant la première écriture. `work` : dossier vide, effacé par l'appelant.
    /// Un examen illisible est passé, compté dans `unread` et signalé à `failure`.
    public func add(contentsOf archive: URL, work: URL, correcting: Correcting = { book, _ in book }, failure: (Error) -> Void = { _ in }) throws -> Imported {
        try Self.unzip(archive, to: work)
        let other = StudyFolder(work)
        let ids = try other.bookIds()
        var unread = 0
        let progress = try other.progress(), attempts = try other.attempts { unread += 1; failure($0) }
        guard !ids.isEmpty || !attempts.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        _ = try self.progress(settingAside: failure) // hors de portée : rien n'est ajouté
        let here = Set(try bookIds()), known = Set(try self.attempts().map(\.id))
        let books = try ids.map { id -> (version: Version, isRepair: Bool) in
            var theirs = (book: try other.book(id), choices: try other.choices(id))
            theirs.book.pageState = nil // celui du document sur l'autre appareil
            if let mine = try intact(id) { return (joined(mine, theirs, correcting), Self.isCut(mine)) }
            // Abîmé ici : son français suit le texte, il reste ; ses choix, eux, ne savent plus à quelles phrases ils vont.
            let kept = try remains(of: id)
            theirs.book.french = kept.french.merging(theirs.book.french) { _, new in new }
            return ((theirs.book, theirs.book.reserving(theirs.choices)), kept.isDamaged)
        }
        for item in books { try save(item.version.book, item.version.choices, isRepair: item.isRepair) }
        var out = Imported(added: ids.filter { !here.contains($0) }.count, merged: ids.filter(here.contains).count, unread: unread, progress: progress)
        for attempt in attempts where !known.contains(attempt.id) { try save(attempt); out.exams += 1 }
        return out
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
            count += 1
            guard entry.uncompressedSize <= 300_000_000 - total, count <= 20_000 else { throw CocoaError(.fileReadTooLarge) }
            total += entry.uncompressedSize
            let target = folder.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let file = try FileHandle(forWritingTo: target)
            defer { try? file.close() } // après une erreur seulement : sinon déjà fermé plus bas
            // La taille annoncée peut mentir : comptée au fur et à mesure.
            var size: UInt64 = 0
            _ = try archive.extract(entry) { chunk in
                size += UInt64(chunk.count)
                guard size <= entry.uncompressedSize else { throw CocoaError(.fileReadCorruptFile) }
                try file.write(contentsOf: chunk)
            }
            try file.close()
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
      (à partir de 0 ; négatif : page retirée du document, le reste est gardé), `meaning`, `forms` (constructions), `notes`.
    - `livres/<identifiant>/phrases.jsonl` : une phrase par ligne. `id` = `<leçon>#<numéro>`, `ja`, `reading` (ligne de lecture du
      livre), `translation`, `page`, `rubies` (furigana), `mark` (place de la tournure), `words`, `cuts` (où la phrase se coupe).
      `state` : `sure` (la lecture du livre confirme la phrase), `plausible` (bonne pour le cours, une lecture inhabituelle),
      `doubtful` (les deux lignes se contredisent), `incomplete` (il manque une ligne).
    - `livres/<identifiant>/mots.jsonl` : livre de mots seulement, un mot par ligne. `id` (numéro imprimé), `word`, `base` (forme à
      chercher), `reading`, `kind`, `meaning`, `lesson`, `page`, `isSure`. Sa phrase est `mot#<id>` dans `phrases.jsonl`.
    - `livres/<identifiant>/francais.json` : `texte du manuel` → `texte en français`, pour les sens, remarques et traductions.
    - `livres/<identifiant>/choix.json` : les choix faits à la main. `reserved` = phrases gardées pour l'examen, jamais montrées dans
      le cours ; `approved`, `rejected`, `corrected`.
    - `livres/<identifiant>/pages.json` : empreinte du texte de chaque page, pour ne relire que ce qui change. Numéro négatif : page retirée.
      `pageState` et `removedIds` dans `livre.json` : état des pages du document sur cet appareil ; ils ne servent pas ailleurs.
    - `livres/illisible.…/` et `suivi-illisible-….txt` : fichiers abîmés, gardés à côté. L'app ne les lit pas.
    - `suivi.json` et `examens/` : leçons vues, phrases déjà posées, examens passés.

    Les positions (`start`, `end`, `mark`, `cuts`) comptent des caractères, à partir de 0, fin exclue.

    ## Entretien

    - `lecons.jsonl`, `phrases.jsonl` et `mots.jsonl` se refont depuis les pages : corriger le texte de la page, ou passer par « Ma base ».
      Ceux d'un livre contrôlé (`control`) sont la bonne version : les corriger ici, puis augmenter `control` d'un.
    - `choix.json`, `francais.json`, `suivi.json` et `examens/` sont uniques : les sauvegarder.
    - Un nouveau type de manuel demande un lecteur de plus dans `StudyKit/ManualReader.swift`.
    """
}
