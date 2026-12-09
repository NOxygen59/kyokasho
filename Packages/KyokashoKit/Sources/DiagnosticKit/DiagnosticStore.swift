// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Darwin
import Foundation

/// Fichiers de diagnostic d'un dossier (`Documents/Diagnostics` dans l'app, dossier temporaire dans les tests) :
/// mise à l'écart DEC-07 comme condition d'accès, écriture du journal avec rotation DEC-06, lecture, effacement et
/// poids. Réunion DIAG du 25/11 et revue R2 passage 3 : toutes les décisions sur les fichiers vivent ici pour être
/// éprouvées sur de vrais fichiers.
///
/// En production, les opérations disque synchrones s'appellent sur `diskQueue`. Les métadonnées en mémoire
/// (`isReady` et les générations) sont lisibles de partout, sans attendre une opération disque.
public final class DiagnosticStore: @unchecked Sendable {
    public let folder: URL
    /// Point d'ordre commun aux deux écrivains et aux captures. Ne pas faire de `sync` depuis cette file.
    public let diskQueue = DispatchQueue(label: "fr.noxygen59.kyokasho.diagnostics", qos: .utility)
    private let lock = NSLock()
    private var ready = false
    private var journalGeneration = UUID()
    private var energyGeneration = UUID()
    private var exportGeneration = UUID()

    public init(folder: URL) { self.folder = folder }

    public var journal: URL { folder.appendingPathComponent(DiagnosticJournalPolicy.currentName) }
    public var previousJournal: URL { folder.appendingPathComponent(DiagnosticJournalPolicy.previousName) }
    public var energy: URL { folder.appendingPathComponent("energie.csv") }

    /// Vrai seulement après une mise à l'écart réussie (ou déjà faite) : sinon ni écriture, ni lecture, ni partage.
    public var isReady: Bool { lock.withLock { ready } }

    /// Invalide toute capture antérieure à un essai d'effacement du journal, même partiel.
    public var journalRevision: UUID { lock.withLock { journalGeneration } }

    /// Jeton d'une mesure Batterie : à prendre avant son calcul, puis à revérifier sur la file avant l'ajout.
    public var energyRevision: UUID { lock.withLock { energyGeneration } }

    /// Vérifie la provenance d'une copie filtrée sans bloquer l'acteur principal sur le disque.
    func allowsExport(_ revision: UUID) -> Bool { lock.withLock { ready && exportGeneration == revision } }

    var exportRevision: UUID { lock.withLock { exportGeneration } }

    /// Opérations réelles : présence (une erreur d'accès n'est pas une absence) et déplacement sans remplacement.
    public func fileSystemOperations(_ fm: FileManager = .default) -> DiagnosticFileMigration.Operations {
        let folder = folder
        return .init(presence: { name in
            do {
                _ = try fm.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
                return .present
            } catch let error as NSError where (error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError)
                                              || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT)) {
                return .absent
            } catch {
                return .unknown
            }
        }, move: { from, to in
            // `moveItem` échoue si la cible existe : jamais d'écrasement.
            (try? fm.moveItem(at: folder.appendingPathComponent(from), to: folder.appendingPathComponent(to))) != nil
        })
    }

    /// Mise à l'écart et état. `record` n'est appelé qu'en cas de réussite (enregistrement de la révision).
    @discardableResult
    public func migrate(storedRevision: Int, operations: DiagnosticFileMigration.Operations? = nil,
                        record: (Int) -> Void) -> DiagnosticFileMigration.Outcome {
        let outcome = DiagnosticFileMigration.run(storedRevision: storedRevision, operations: operations ?? fileSystemOperations())
        if outcome == .ready { record(DiagnosticFileMigration.revision) }
        lock.withLock { ready = outcome == .ready }
        return outcome
    }

    /// Ajoute au journal ; au-delà du seuil, il devient le journal précédent (remplacement atomique) et un nouveau
    /// commence par une ligne de rotation, écrite seulement si le déplacement a réussi. Rien si pas prêt.
    @discardableResult
    public func appendJournal(_ text: String, rotationBytes: Int = DiagnosticJournalPolicy.rotationBytes,
                              now: Date = Date()) -> Bool {
        guard isReady else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let size = Self.size(journal), size > rotationBytes {
            let rotated: Bool
            if fm.fileExists(atPath: previousJournal.path) {
                rotated = (try? fm.replaceItemAt(previousJournal, withItemAt: journal)) != nil
            } else {
                rotated = (try? fm.moveItem(at: journal, to: previousJournal)) != nil
            }
            if rotated && !fm.fileExists(atPath: journal.path) {
                let note = DiagnosticLine.legacy(.alerte, area: DiagnosticZone.journal.rawValue,
                                                 message: "Rotation du journal : l'ancien (\(size) octets) est dans \(DiagnosticJournalPolicy.previousName)",
                                                 at: now)
                try? Data((note + "\n").utf8).write(to: journal)
            }
        }
        if let handle = try? FileHandle(forWritingTo: journal) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: journal)
        }
        return true
    }

    /// Ajoute une ligne au relevé de batterie : création avec `header` ou rotation avec le seul suffixe de `limit / 2`
    /// octets. Sur `diskQueue` : refuse une ancienne génération, un fichier non ordinaire ou un échec disque.
    @discardableResult
    public func appendEnergy(_ line: String, generation: UUID, header: String, limit: Int, rotate: (Data, Int) -> Data) -> Bool {
        appendEnergy(line, generation: generation, header: header, limit: limit, readAt: pread, rotate: rotate)
    }

    /// Même chemin d'écriture, avec la primitive de lecture observable par les tests de rotation.
    func appendEnergy(_ line: String, generation: UUID, header: String, limit: Int,
                      readAt: (Int32, UnsafeMutableRawPointer, Int, off_t) -> Int, rotate: (Data, Int) -> Data) -> Bool {
        dispatchPrecondition(condition: .onQueue(diskQueue))
        guard isReady, generation == energyRevision else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let directory = openFolder()
        guard directory >= 0 else { return false }
        defer { close(directory) }

        let name = energy.lastPathComponent
        var entry = stat()
        let exists = fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0
        if exists {
            guard (entry.st_mode & S_IFMT) == S_IFREG else { return false }
        } else {
            guard errno == ENOENT else { return false }
        }

        // Une entrée remplacée entre le contrôle et l'ouverture ne peut ni bloquer (FIFO) ni rediriger l'écriture.
        let flags = O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        let fd = exists ? openat(directory, name, flags) : openat(directory, name, flags | O_CREAT | O_EXCL, mode_t(0o666))
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var opened = stat()
        guard fstat(fd, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG, opened.st_nlink == 1,
              !exists || (opened.st_dev == entry.st_dev && opened.st_ino == entry.st_ino) else { return false }

        do {
            if !exists {
                try handle.write(contentsOf: Data((header + "\n").utf8))
            } else if opened.st_size > limit {
                let keep = max(0, limit / 2)
                let tail: Data
                if keep == 0 {
                    tail = Data()
                } else {
                    let section = Self.readSuffix(fd, stat: opened, limit: keep, readAt: readAt)
                    guard section.status == .truncated else { return false }
                    tail = section.bytes
                }
                // Même budget et même coupe au premier LF. Réécrire le descripteur contrôlé, jamais rouvrir le nom.
                let rotated = rotate(tail, keep)
                try handle.seek(toOffset: 0)
                try handle.write(contentsOf: rotated)
                try handle.truncate(atOffset: UInt64(rotated.count))
            }
            _ = try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
            return true
        } catch {
            return false
        }
    }

    /// Anciens fichiers mis à l'écart d'une famille (noms gérés seulement).
    public func isolated(_ family: DiagnosticFileMigration.Family) -> [URL] {
        DiagnosticFileMigration.isolatedNames(family).map { folder.appendingPathComponent($0) }
    }

    /// Effacement explicite sur la file disque commune. `false` signifie qu'au moins un retrait n'est pas confirmé.
    /// La coupure invalide d'abord les anciennes lectures/mesures de la famille et tout export, même en cas d'échec.
    /// Un dossier absent est déjà effacé ; l'effacement ne modifie jamais l'état DEC-07.
    @discardableResult
    func erase(_ family: DiagnosticFileMigration.Family) -> Bool {
        dispatchPrecondition(condition: .onQueue(diskQueue))
        lock.withLock {
            exportGeneration = UUID()
            if family == .journal { journalGeneration = UUID() } else { energyGeneration = UUID() }
        }
        let directory = openFolder()
        guard directory >= 0 else { return errno == ENOENT }
        defer { close(directory) }
        let actives = DiagnosticFileMigration.actives.filter { $0.family == family }.map(\.name)
        var complete = true
        for name in actives + DiagnosticFileMigration.isolatedNames(family) {
            var entry = stat()
            if fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) != 0 {
                if errno != ENOENT { complete = false }
                continue
            }
            // Ni suivi de lien ni suppression récursive : un dossier homonyme peut contenir d'autres données.
            guard (entry.st_mode & S_IFMT) == S_IFREG, entry.st_nlink == 1 else { complete = false; continue }
            if unlinkat(directory, name, 0) != 0, errno != ENOENT { complete = false }
        }
        return complete
    }

    /// Poids local de chaque famille (actifs et anciens fichiers mis à l'écart).
    public func sizes() -> (journal: Int, energy: Int) {
        let total = { (urls: [URL]) in urls.reduce(0) { $0 + (Self.size($1) ?? 0) } }
        return (total([journal, previousJournal] + isolated(.journal)), total([energy] + isolated(.energy)))
    }

    static func size(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
    }
}
