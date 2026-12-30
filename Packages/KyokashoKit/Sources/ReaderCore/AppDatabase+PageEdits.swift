// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import GRDB

/// Modifications des pages d'un document (#49), côté base de l'app. Plan revu par Codex le 29/10/2026 :
///
/// - **Identité des pages** (`pageIdentity`) : chaque page physique a un identifiant stable et garde son numéro
///   imprimé (R5). La table est créée à la première modification, depuis la numérotation actuelle.
/// - **Version de mise en page** (`document.layoutVersion`) : change à chaque opération ; l'opération appliquée est
///   enregistrée (`pageEdit`) **dans la même transaction**. Une reprise reconnaît donc l'opération par son
///   identifiant, pas par le seul nombre de pages (deux opérations peuvent donner le même total).
/// - **Archive** (`pageEditRow`) : les lignes des pages retirées sont copiées dans la même transaction, avant d'être
///   effacées ; aucune donnée active n'est modifiée si la copie échoue (R1). L'archive suit le document : effacée
///   avec lui (cascade), conservée tant qu'il est dans la corbeille.
extension AppDatabase {
    /// Tables rangées par numéro de page, toutes clés comprises (mêmes six tables que `shiftPages`).
    static let pageTables = ["ocrResult", "highlight", "inkDrawing", "bookmark", "pageComment", "pageTransform"]

    public enum PageEditKind: String, Codable, Sendable { case insertion, removal, restoration }

    public struct PageEditError: LocalizedError {
        public let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// Une page physique : position actuelle (base 0), identifiant stable, numéro imprimé s'il est connu.
    public struct PageIdentity: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
        public static let databaseTableName = "pageIdentity"
        public var documentId: String
        public var position: Int
        public var pageId: String
        public var printedNumber: Int?
    }

    /// Une opération appliquée. `pageOrder` = identifiants de toutes les pages **avant** l'opération, dans l'ordre :
    /// les instantanés de la même génération permettent de retrouver aussi les voisines temporairement absentes.
    public struct PageEdit: Equatable, Sendable {
        public var id: String
        public var documentId: String
        public var kind: PageEditKind
        public var versionBefore: Int
        public var versionAfter: Int
        public var appliedAt: Date
        public var mapping: PageMapping
        public var pageOrder: [String]
        /// Suppression restaurée : identifiant de l'opération de restauration.
        public var restoredBy: String? = nil
        /// Archive effacée à l'échéance (30 jours) : plus restaurable.
        public var purgedAt: Date? = nil
        /// Identifiants des pages retirées par cette opération, dans l'ordre.
        ///
        /// `mappingJSON` (indices) et `pageOrderJSON` (ordre) sont lus séparément du disque : un journal
        /// altéré peut garder des indices au-delà de `pageOrder`. L'accès lève alors « Plan de restauration
        /// altéré » au lieu de planter par indexation hors bornes (contre-revue DeepSeek, P2 n°2) : même
        /// classe de scénario C2.4 que l'aide `archivedPositions`. L'écran (`RemovePagesView`) dégrade via
        /// `try?`, la base arrête la reprise ou la restauration sans rien modifier.
        public func removedPageIds() throws -> [String] {
            try mapping.removed.map { index -> String in
                guard pageOrder.indices.contains(index) else {
                    throw PageEditError(String(localized: "Plan de restauration altéré : reprise arrêtée.", bundle: .main))
                }
                return pageOrder[index]
            }
        }
    }

    /// Où reviennent les pages d'une suppression (S3), selon l'ordre historique de leurs identités. Ce qui a été
    /// ajouté ou retiré depuis est conservé : seules les pages de cette archive sont réinsérées (R2).
    public struct RestorationPlan: Codable, Equatable, Sendable {
        public var archiveId: String
        /// Pages actuelles → positions après restauration ; les positions insérées sont les pages restaurées.
        public var mapping: PageMapping
        /// Identifiant de page restaurée → nouvelle position.
        public var positions: [String: Int]
        /// Identifiant de page restaurée → position dans le PDF d'origine de la suppression (copie de l'opération).
        public var originalIndices: [String: Int]
        /// Cartes détachées par la suppression → nouvelle page (rattachées seulement si toujours sans page).
        public var cards: [Int64: Int]
    }

    /// Valeur SQLite archivée telle quelle (texte, nombre, blob ou NULL), pour réinsérer une ligne à l'identique.
    public enum ArchivedValue: Codable, Equatable, Sendable {
        case null, integer(Int64), real(Double), text(String), blob(Data)

        init(_ value: DatabaseValue) {
            switch value.storage {
            case .null: self = .null
            case .int64(let v): self = .integer(v)
            case .double(let v): self = .real(v)
            case .string(let v): self = .text(v)
            case .blob(let v): self = .blob(v)
            }
        }

        var databaseValue: DatabaseValue {
            switch self {
            case .null: return .null
            case .integer(let v): return v.databaseValue
            case .real(let v): return v.databaseValue
            case .text(let v): return v.databaseValue
            case .blob(let v): return v.databaseValue
            }
        }
    }

    /// Ligne archivée d'une page retirée.
    public struct ArchivedRow: Equatable, Sendable {
        public var tableName: String
        public var pageId: String
        public var columns: [String: ArchivedValue]
    }

    public func layoutVersion(documentId: String) throws -> Int? {
        try writer.read { db in
            try Int.fetchOne(db, sql: "SELECT layoutVersion FROM document WHERE id = ?", arguments: [documentId])
        }
    }

    public func pageIdentities(documentId: String) throws -> [PageIdentity] {
        try writer.read { db in
            try PageIdentity.filter(Column("documentId") == documentId).order(Column("position")).fetchAll(db)
        }
    }

    public func pageEdit(id: String) throws -> PageEdit? {
        try writer.read { db in try Self.fetchEdit(db, id: id) }
    }

    public func archivedRows(editId: String) throws -> [ArchivedRow] {
        try writer.read { db in try Self.archivedRows(db, editId: editId) }
    }

    /// Applique `mapping` à tout ce que la base range par numéro de page, en **une** transaction : archive des lignes
    /// des pages retirées, effacement de ces lignes, renumérotation des autres, identités des pages, position de
    /// lecture, page 1, nombre de pages, taille, version, et enregistrement de l'opération.
    ///
    /// Rejouable : si `editId` est déjà enregistré, rien n'est refait et la fonction renvoie `false`. Sinon, le
    /// document doit être exactement dans l'état attendu (`expectedVersion` et `mapping.oldCount`), sans quoi rien
    /// n'est modifié. Les cartes (`review.sqlite`) sont dans une autre base : une modification des
    /// pages y touche seulement via `ReviewStore.setSourcePages` ; le remplacement d'un cours
    /// (C2.2, DEC-C2 = A) les suit via `ReviewStore.remapDocumentId(from:to:)`.
    ///
    /// `detachedCards` (suppression) : cartes dont la page est retirée → ancienne page, archivées pour la restauration.
    /// `restoring` (restauration) : plan calculé par `restorationPlan` ; il est recalculé dans la transaction et doit
    /// être identique, puis les identités et les lignes archivées sont réinsérées à leurs nouvelles positions.
    @discardableResult
    public func remapPages(documentId: String, mapping: PageMapping, editId: String, kind: PageEditKind,
                           expectedVersion: Int, fileSize: Int64, detachedCards: [Int64: Int] = [:],
                           restoring: RestorationPlan? = nil, at date: Date = Date()) throws -> Bool {
        try writer.write { db in
            if let done = try Self.fetchEdit(db, id: editId) {
                // Rejeu (journal encore présent) : seule la **même** opération, sur un document resté dans l'état
                // qu'elle a produit, est reconnue ; toute divergence arrête la reprise (revue Codex F2).
                let current = try Row.fetchOne(db, sql: "SELECT pageCount, fileSize, layoutVersion FROM document WHERE id = ?",
                                               arguments: [documentId])
                guard done.documentId == documentId, done.kind == kind, done.mapping == mapping,
                      done.versionBefore == expectedVersion, let current,
                      current["layoutVersion"] as Int == done.versionAfter, current["pageCount"] as Int == mapping.newCount,
                      current["fileSize"] as Int64 == fileSize else {
                    throw PageEditError(String(localized: "Opération déjà enregistrée avec d'autres valeurs : reprise arrêtée sans modification.", bundle: .main))
                }
                // F2 : les cartes sont installées APRÈS cette transaction. Le journal rejoué ne peut donc pas
                // substituer un autre plan : le reconstruire depuis l'archive et les identités déjà réinsérées.
                guard (kind == .restoration) == (restoring != nil), kind == .removal || detachedCards.isEmpty else {
                    throw PageEditError(String(localized: "Métadonnées de reprise incohérentes.", bundle: .main))
                }
                if let restoring {
                    guard let archive = try Self.fetchEdit(db, id: restoring.archiveId),
                          archive.documentId == documentId, archive.restoredBy == editId, archive.kind == .removal,
                          archive.purgedAt == nil else { throw PageEditError(String(localized: "Archive de reprise incohérente.", bundle: .main)) }
                    let identities = try PageIdentity.filter(Column("documentId") == documentId).fetchAll(db)
                    let removedIds = try archive.removedPageIds()
                    let removed = Set(removedIds)
                    let positions = Dictionary(uniqueKeysWithValues: identities.filter { removed.contains($0.pageId) }.map { ($0.pageId, $0.position) })
                    let expected = RestorationPlan(archiveId: archive.id, mapping: done.mapping, positions: positions,
                        originalIndices: try Self.archivedPositions(of: removedIds, in: archive.pageOrder),
                        cards: try Self.restoredCards(db, archiveId: archive.id, positions: positions))
                    guard positions.count == removed.count, restoring == expected else {
                        throw PageEditError(String(localized: "Plan de restauration altéré : reprise arrêtée.", bundle: .main))
                    }
                }
                if kind == .removal {
                    let positions = try Self.archivedPositions(of: try done.removedPageIds(), in: done.pageOrder)
                    guard try detachedCards == Self.restoredCards(db, archiveId: done.id, positions: positions) else {
                        throw PageEditError(String(localized: "Cartes détachées altérées : reprise arrêtée.", bundle: .main))
                    }
                }
                return false
            }
            guard let row = try Row.fetchOne(db, sql: """
                SELECT pageCount, layoutVersion, lastPageIndex, firstPageIndex FROM document WHERE id = ?
                """, arguments: [documentId]) else { throw PageEditError(String(localized: "Document introuvable.", bundle: .main)) }
            guard row["layoutVersion"] as Int == expectedVersion, row["pageCount"] as Int == mapping.oldCount else {
                throw PageEditError(String(localized: "Le document a changé depuis la préparation : aucune modification des pages.", bundle: .main))
            }
            guard (kind == .restoration) == (restoring != nil), restoring.map({ $0.mapping == mapping }) ?? true,
                  kind == .removal || detachedCards.isEmpty,
                  detachedCards.values.allSatisfy({ mapping.target(of: $0) == nil && $0 < mapping.oldCount }) else {
                throw PageEditError(String(localized: "Opération de pages incohérente : aucune modification.", bundle: .main))
            }
            if let restoring {
                // L'état a pu changer depuis la préparation : le plan doit être exactement celui d'aujourd'hui.
                guard try Self.plan(db, documentId: documentId, archiveId: restoring.archiveId) == restoring else {
                    throw PageEditError(String(localized: "Le document a changé depuis la préparation de la restauration : rien n'est modifié.", bundle: .main))
                }
            }
            let identities = try Self.identities(db, documentId: documentId, pageCount: mapping.oldCount,
                                                 firstPageIndex: row["firstPageIndex"])
            let order = identities.map(\.pageId)
            let version = expectedVersion + 1
            // 0. L'opération d'abord (l'archive s'y rattache) ; même transaction : rien n'existe si la suite échoue.
            try db.execute(sql: """
                INSERT INTO pageEdit (id, documentId, kind, versionBefore, versionAfter, appliedAt, mappingJSON, pageOrderJSON)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [editId, documentId, kind.rawValue, expectedVersion, version, date,
                                 try JSONEncoder().encode(mapping), try JSONEncoder().encode(order)])

            // 1. Archive, avant tout effacement : lignes des six tables ET identité de chaque page retirée (position
            //    d'origine, numéro imprimé, même `nil` ; revue Codex F3), pour une restauration exacte.
            let removed = mapping.removed
            let archivedTables = Self.pageTables.map { ($0, "pageIndex") } + [("pageIdentity", "position")]
            for (table, column) in archivedTables where !removed.isEmpty {
                let rows = try Row.fetchAll(db, sql: "SELECT * FROM \(table) WHERE documentId = ? AND \(column) IN (\(removed.map(String.init).joined(separator: ",")))",
                                            arguments: [documentId])
                for archived in rows {
                    let columns = Dictionary(uniqueKeysWithValues: archived.columnNames.map { ($0, ArchivedValue(archived[$0] as DatabaseValue)) })
                    try db.execute(sql: "INSERT INTO pageEditRow (editId, tableName, pageId, rowJSON) VALUES (?, ?, ?, ?)",
                                   arguments: [editId, table, order[archived[column] as Int], try JSONEncoder().encode(columns)])
                }
            }
            for (card, page) in detachedCards.sorted(by: { $0.key < $1.key }) {
                try db.execute(sql: "INSERT INTO pageEditRow (editId, tableName, pageId, rowJSON) VALUES (?, 'card', ?, ?)",
                               arguments: [editId, order[page], try JSONEncoder().encode(["id": ArchivedValue.integer(card)])])
            }
            // 2. Effacement des pages retirées.
            for table in Self.pageTables where !removed.isEmpty {
                try db.execute(sql: "DELETE FROM \(table) WHERE documentId = ? AND pageIndex IN (\(removed.map(String.init).joined(separator: ",")))",
                               arguments: [documentId])
            }
            if !removed.isEmpty {
                try db.execute(sql: "DELETE FROM pageIdentity WHERE documentId = ? AND position IN (\(removed.map(String.init).joined(separator: ",")))",
                               arguments: [documentId])
            }
            // 3. Renumérotation en deux temps (valeurs négatives puis positives) : jamais deux lignes sur la même clé.
            let moves = mapping.targets.enumerated().compactMap { old, new in new.flatMap { $0 == old ? nil : (old, $0) } }
            for (table, column) in Self.pageTables.map({ ($0, "pageIndex") }) + [("pageIdentity", "position")] where !moves.isEmpty {
                for (old, new) in moves {
                    try db.execute(sql: "UPDATE \(table) SET \(column) = ? WHERE documentId = ? AND \(column) = ?",
                                   arguments: [-1 - new, documentId, old])
                }
                try db.execute(sql: "UPDATE \(table) SET \(column) = -1 - \(column) WHERE documentId = ? AND \(column) < 0",
                               arguments: [documentId])
            }
            // 4. Nouvelles pages : nouvel identifiant, sans numéro imprimé connu. Pages restaurées : leur identité et
            //    leurs lignes archivées reviennent, à leur nouvelle position ; l'archive est marquée restaurée.
            if let restoring {
                let rows = try Self.archivedRows(db, editId: restoring.archiveId)
                for (pageId, position) in restoring.positions {
                    for archived in rows where archived.pageId == pageId && archived.tableName != "card" {
                        let column = archived.tableName == "pageIdentity" ? "position" : "pageIndex"
                        var values = archived.columns
                        values[column] = .integer(Int64(position))
                        let names = values.keys.sorted()
                        try db.execute(sql: "INSERT INTO \(archived.tableName) (\(names.joined(separator: ", "))) VALUES (\(names.map { _ in "?" }.joined(separator: ", ")))",
                                       arguments: StatementArguments(names.map { values[$0]!.databaseValue }))
                    }
                }
                try db.execute(sql: "UPDATE pageEdit SET restoredBy = ? WHERE id = ?", arguments: [editId, restoring.archiveId])
            } else {
                for position in mapping.inserted {
                    try PageIdentity(documentId: documentId, position: position, pageId: UUID().uuidString, printedNumber: nil).insert(db)
                }
            }
            // 5. Document : la position de lecture et la page 1 suivent leur page, ou la plus proche qui reste.
            try db.execute(sql: """
                UPDATE document SET pageCount = ?, fileSize = ?, layoutVersion = ?, lastPageIndex = ?, firstPageIndex = ?
                WHERE id = ?
                """, arguments: [mapping.newCount, fileSize, version, Self.nearest(row["lastPageIndex"], in: mapping),
                                 Self.nearest(row["firstPageIndex"], in: mapping), documentId])
            return true
        }
    }

    /// Plan de restauration d'une suppression, sur l'état actuel du document.
    public func restorationPlan(documentId: String, archiveId: String) throws -> RestorationPlan {
        try writer.read { db in try Self.plan(db, documentId: documentId, archiveId: archiveId) }
    }

    /// Opérations du document, de la plus ancienne à la plus récente.
    public func pageEdits(documentId: String) throws -> [PageEdit] {
        try writer.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM pageEdit WHERE documentId = ? ORDER BY versionBefore, appliedAt",
                                arguments: [documentId]).compactMap { try Self.fetchEdit(db, id: $0) }
        }
    }

    /// Correspondance entre la mise en page `version` et l'actuelle (liens du chat, R4). `nil` si la chaîne est
    /// rompue (remplacement Drive, opération inconnue) : un ancien numéro ne peut alors plus être suivi avec certitude.
    public func pageMapping(documentId: String, fromVersion version: Int) throws -> PageMapping? {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT pageCount, layoutVersion FROM document WHERE id = ?", arguments: [documentId]),
                  let chain = try Self.chain(db, documentId: documentId, from: version, to: row["layoutVersion"]) else { return nil }
            let count: Int = row["pageCount"]
            guard var composed = chain.first?.mapping else {
                return count > 0 ? try PageMapping(oldCount: count, newCount: count, targets: Array(0..<count)) : nil
            }
            for edit in chain.dropFirst() { composed = try composed.then(edit.mapping) }
            return composed
        }
    }

    /// Les pages d'un document, pour qui les a vues dans un état passé.
    public struct PageMoves: Equatable, Sendable {
        /// Repère de l'état actuel : la dernière opération, sinon la version. Il ne se confond pas avec celui d'un autre historique.
        public var state: String
        /// Identifiants des pages dans l'état demandé, dans l'ordre ; `nil` : cet état n'est pas dans l'historique.
        public var before: [String]?
        public var now: [String]
    }

    /// `state` : le repère rendu la dernière fois. `nil` : document inconnu.
    public func pageMoves(documentId: String, since state: String? = nil) throws -> PageMoves? {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT pageCount, layoutVersion FROM document WHERE id = ?", arguments: [documentId]) else { return nil }
            let version: Int = row["layoutVersion"], count: Int = row["pageCount"]
            func name(_ version: Int) throws -> String {
                try String.fetchOne(db, sql: "SELECT id FROM pageEdit WHERE documentId = ? AND versionAfter = ?", arguments: [documentId, version]) ?? "v\(version)"
            }
            var now = try PageIdentity.filter(Column("documentId") == documentId).order(Column("position")).fetchAll(db).map(\.pageId)
            // Aucune opération depuis l'import : les pages n'ont pas encore d'identifiant.
            if now.isEmpty { now = (0..<count).map(String.init) }
            var moves = PageMoves(state: try name(version), before: nil, now: now)
            if state == moves.state { moves.before = now } else if let state {
                let from = try state.hasPrefix("v") ? Int(state.dropFirst())
                    : Int.fetchOne(db, sql: "SELECT versionAfter FROM pageEdit WHERE documentId = ? AND id = ?", arguments: [documentId, state])
                // Le même numéro de version peut venir d'un autre historique.
                if let from, try name(from) == state { moves.before = try Self.chain(db, documentId: documentId, from: from, to: version)?.first?.pageOrder }
            }
            return moves
        }
    }

    /// Efface l'archive d'une suppression à son échéance (rejouable). L'opération reste dans l'historique.
    public func purgeArchive(editId: String, at date: Date = Date()) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM pageEditRow WHERE editId = ?", arguments: [editId])
            try db.execute(sql: "UPDATE pageEdit SET purgedAt = COALESCE(purgedAt, ?) WHERE id = ?", arguments: [date, editId])
        }
    }

    /// Numéros imprimés des documents dont les pages ont des identités (affichage, R5) : document → numéro par position.
    public func printedNumbers() throws -> [String: [Int?]] {
        try writer.read { db in
            var out: [String: [Int?]] = [:]
            for identity in try PageIdentity.order(Column("documentId"), Column("position")).fetchAll(db) {
                out[identity.documentId, default: []].append(identity.printedNumber)
            }
            return out
        }
    }

    /// « Page 1 » choisie à la main alors que les pages ont des identités : la numérotation repart de cette page, en
    /// séquence (choix explicite de l'utilisateur ; les numéros gardés après suppression sont alors recalculés).
    public func renumberPrintedPages(documentId: String, firstPageIndex: Int) throws {
        try writer.write { db in
            try db.execute(sql: """
                UPDATE pageIdentity SET printedNumber = CASE WHEN position >= ? THEN position - ? + 1 ELSE NULL END
                WHERE documentId = ?
                """, arguments: [firstPageIndex, firstPageIndex, documentId])
        }
    }

    /// Opérations de `from` jusqu'à `to`, consécutives ; `nil` si un maillon manque.
    private static func chain(_ db: Database, documentId: String, from: Int, to: Int) throws -> [PageEdit]? {
        guard from <= to else { return nil }
        var edits: [PageEdit] = []
        var version = from
        while version < to {
            guard let id = try String.fetchOne(db, sql: "SELECT id FROM pageEdit WHERE documentId = ? AND versionBefore = ?",
                                               arguments: [documentId, version]),
                  let edit = try fetchEdit(db, id: id), edit.versionAfter == version + 1 else { return nil }
            edits.append(edit)
            version += 1
        }
        return edits
    }

    private static func plan(_ db: Database, documentId: String, archiveId: String) throws -> RestorationPlan {
        guard let archive = try fetchEdit(db, id: archiveId), archive.documentId == documentId, archive.kind == .removal else {
            throw PageEditError(String(localized: "Suppression introuvable pour ce document.", bundle: .main))
        }
        guard archive.restoredBy == nil else { throw PageEditError(String(localized: "Ces pages ont déjà été restaurées.", bundle: .main)) }
        guard archive.purgedAt == nil else { throw PageEditError(String(localized: "Ces pages ont été effacées : restauration impossible.", bundle: .main)) }
        guard let row = try Row.fetchOne(db, sql: "SELECT pageCount, layoutVersion FROM document WHERE id = ?", arguments: [documentId]),
              try chain(db, documentId: documentId, from: archive.versionAfter, to: row["layoutVersion"]) != nil else {
            // Remplacement du PDF depuis (Drive) : d'autres pages ; ne jamais y réinsérer une ancienne archive.
            throw PageEditError(String(localized: "Le document a été remplacé depuis cette suppression : restauration impossible.", bundle: .main))
        }
        let current = try PageIdentity.filter(Column("documentId") == documentId).order(Column("position")).fetchAll(db).map(\.pageId)
        let removed = try archive.removedPageIds()
        guard current.count == row["pageCount"] as Int, Set(current).isDisjoint(with: removed) else {
            throw PageEditError(String(localized: "Identités des pages incohérentes : restauration impossible.", bundle: .main))
        }
        // F1 : les instantanés des suppressions ultérieures ont des trous. Reconstituer l'ordre de la même
        // génération de PDF, en gardant les identités absentes et en y insérant seulement les nouvelles pages.
        // Ainsi B reste avant C même si B était absente quand C a été supprimée. Un remplacement coupe la chaîne.
        var history: [PageEdit] = []
        var version: Int = row["layoutVersion"]
        while let id = try String.fetchOne(db, sql: "SELECT id FROM pageEdit WHERE documentId = ? AND versionAfter = ?",
                                          arguments: [documentId, version]),
              let edit = try fetchEdit(db, id: id), edit.versionBefore == version - 1 {
            history.append(edit)
            version = edit.versionBefore
        }
        var canonical: [String] = []
        for snapshot in history.reversed().map(\.pageOrder) + [current] {
            for (index, id) in snapshot.enumerated() where !canonical.contains(id) {
                // Les pages ajoutées dans un trou viennent après les anciennes pages de ce trou, comme avec
                // l'ancien placement des restaurations juste après leur prédécesseur ; leur ordre mutuel reste intact.
                let successor = snapshot.dropFirst(index + 1).lazy.compactMap { canonical.firstIndex(of: $0) }.first
                canonical.insert(id, at: successor ?? canonical.count)
            }
        }
        let live = Set(current)
        guard canonical.filter({ live.contains($0) }) == current else {
            throw PageEditError(String(localized: "Ordre des pages incohérent avec l'historique : restauration arrêtée.", bundle: .main))
        }
        let wanted = live.union(removed)
        let order = canonical.filter { wanted.contains($0) }
        guard order.count == current.count + removed.count else {
            throw PageEditError(String(localized: "Historique des pages incomplet : restauration arrêtée.", bundle: .main))
        }
        let mapping = try PageMapping(oldCount: current.count, newCount: order.count, targets: current.map { order.firstIndex(of: $0) })
        let positions = Dictionary(uniqueKeysWithValues: removed.map { ($0, order.firstIndex(of: $0)!) })
        let cards = try restoredCards(db, archiveId: archiveId, positions: positions)
        return RestorationPlan(archiveId: archiveId, mapping: mapping, positions: positions,
                               // Même journal altéré que C2.4 : identifiant absent de l'ordre enregistré ou répété.
                               // Toute cette information sort du journal : un désemballage forcé ici ferait crasher
                               // l'app pour des données sur le point d'être restaurées (et bientôt réinsérées).
                               originalIndices: try archivedPositions(of: removed, in: archive.pageOrder),
                               cards: cards)
    }

    /// Position d'archive (index dans l'ordre de l'opération) pour chaque page retirée, en journal rejoué.
    /// Un identifiant absent de l'ordre enregistré, ou un même identifiant répété (Dictionary invalide), signale
    /// un journal altéré : erreur propre de reprise, jamais un plantage par désemballage forcé (C2.4).
    private static func archivedPositions(of pageIds: [String], in pageOrder: [String]) throws -> [String: Int] {
        var positions: [String: Int] = [:]
        for id in pageIds {
            guard let index = pageOrder.firstIndex(of: id), positions[id] == nil else {
                throw PageEditError(String(localized: "Plan de restauration altéré : reprise arrêtée.", bundle: .main))
            }
            positions[id] = index
        }
        return positions
    }

    /// Inventaire autoritatif des cartes : l'archive SQL, jamais un champ du journal accepté seul.
    private static func restoredCards(_ db: Database, archiveId: String, positions: [String: Int]) throws -> [Int64: Int] {
        var cards: [Int64: Int] = [:]
        for archived in try archivedRows(db, editId: archiveId) where archived.tableName == "card" {
            if case .integer(let id)? = archived.columns["id"], let position = positions[archived.pageId] { cards[id] = position }
        }
        return cards
    }

    private static func archivedRows(_ db: Database, editId: String) throws -> [ArchivedRow] {
        try Row.fetchAll(db, sql: "SELECT tableName, pageId, rowJSON FROM pageEditRow WHERE editId = ? ORDER BY rowid",
                         arguments: [editId]).map { row in
            ArchivedRow(tableName: row["tableName"], pageId: row["pageId"],
                        columns: try JSONDecoder().decode([String: ArchivedValue].self, from: row["rowJSON"] as Data))
        }
    }

    /// Nouvelle position d'une ancienne page ; si elle est retirée, celle de la page suivante qui reste, sinon de la
    /// précédente. Une suppression valide garde toujours au moins une page.
    static func nearest(_ page: Int, in mapping: PageMapping) -> Int {
        let clamped = min(max(page, 0), mapping.oldCount - 1)
        if let target = mapping.target(of: clamped) { return target }
        if let after = (clamped..<mapping.oldCount).lazy.compactMap(mapping.target(of:)).first { return after }
        return (0..<clamped).reversed().lazy.compactMap(mapping.target(of:)).first ?? 0
    }

    /// Identités du document ; créées au premier besoin depuis la numérotation actuelle (page 1 = `firstPageIndex`).
    /// Une table incomplète n'est jamais complétée en devinant : l'opération s'arrête.
    private static func identities(_ db: Database, documentId: String, pageCount: Int, firstPageIndex: Int) throws -> [PageIdentity] {
        let existing = try PageIdentity.filter(Column("documentId") == documentId).order(Column("position")).fetchAll(db)
        if existing.isEmpty {
            let created = (0..<pageCount).map { position in
                PageIdentity(documentId: documentId, position: position, pageId: UUID().uuidString,
                             printedNumber: position >= firstPageIndex ? position - firstPageIndex + 1 : nil)
            }
            for identity in created { try identity.insert(db) }
            return created
        }
        guard existing.map(\.position) == Array(0..<pageCount) else {
            throw PageEditError(String(localized: "Identités des pages incohérentes : aucune modification des pages.", bundle: .main))
        }
        return existing
    }

    private static func fetchEdit(_ db: Database, id: String) throws -> PageEdit? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM pageEdit WHERE id = ?", arguments: [id]),
              let kind = PageEditKind(rawValue: row["kind"]) else { return nil }
        return PageEdit(id: row["id"], documentId: row["documentId"], kind: kind,
                        versionBefore: row["versionBefore"], versionAfter: row["versionAfter"], appliedAt: row["appliedAt"],
                        mapping: try JSONDecoder().decode(PageMapping.self, from: row["mappingJSON"] as Data),
                        pageOrder: try JSONDecoder().decode([String].self, from: row["pageOrderJSON"] as Data),
                        restoredBy: row["restoredBy"], purgedAt: row["purgedAt"])
    }
}
