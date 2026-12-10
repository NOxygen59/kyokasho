// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Darwin
import Foundation

/// Octets d'une même coupure du journal. L'analyse n'occupe pas la file disque.
public struct DiagnosticJournalCapture: Sendable {
    public enum Source: Hashable, Sendable { case previous, current }
    public enum Status: Equatable, Sendable { case blocked, absent, unreadable, empty, available, truncated }

    struct Section: Sendable {
        let status: Status
        var bytes = Data()
        var offset: Int64 = 0
    }

    public let asOf: Date
    public let revision: UUID
    let previous: Section
    let current: Section
}

/// Les trois entrées d'un export, jamais exposées comme URL ni utilisées par l'écran Journal.
public struct DiagnosticExportCapture: Sendable {
    let current, previous, battery: DiagnosticJournalCapture.Section
    let generation: DiagnosticExportGeneration
}

/// Suit la coupure jusqu'au bail, sans garder les octets bruts dans le fichier préparé ou la feuille UIKit.
struct DiagnosticExportGeneration: Sendable {
    let store: DiagnosticStore
    let revision: UUID
    var isCurrent: Bool { store.allowsExport(revision) }
}

extension DiagnosticStore {
    /// Coupure unique sur la file des deux écrivains. `nil` signifie que DEC-07 interdit tout export.
    public func captureExport(energyByteLimit: Int) -> DiagnosticExportCapture? {
        captureExport(journalByteLimit: DiagnosticJournalPolicy.rotationBytes, energyByteLimit: energyByteLimit)
    }

    func captureExport(journalByteLimit: Int, energyByteLimit: Int) -> DiagnosticExportCapture? {
        dispatchPrecondition(condition: .onQueue(diskQueue))
        precondition(journalByteLimit > 0 && energyByteLimit > 0)
        guard isReady else { return nil }
        let generation = DiagnosticExportGeneration(store: self, revision: exportRevision)
        let directory = openFolder()
        guard directory >= 0 else {
            let section = DiagnosticJournalCapture.Section(status: errno == ENOENT ? .absent : .unreadable)
            return .init(current: section, previous: section, battery: section, generation: generation)
        }
        defer { close(directory) }
        return .init(current: Self.readSection(DiagnosticJournalPolicy.currentName, in: directory, limit: journalByteLimit),
                     previous: Self.readSection(DiagnosticJournalPolicy.previousName, in: directory, limit: journalByteLimit),
                     battery: Self.readSection(energy.lastPathComponent, in: directory, limit: energyByteLimit),
                     generation: generation)
    }

    /// Octets pour le résumé Batterie existant, sans faire attendre les écrivains sur un CSV spécial ou surdimensionné.
    /// Ne prépare aucun fichier partageable ; le résumé ignore déjà son en-tête et accepte une fin de relevé.
    public func captureEnergyForSummary(byteLimit: Int) -> Data {
        dispatchPrecondition(condition: .onQueue(diskQueue))
        precondition(byteLimit > 0)
        guard isReady else { return Data() }
        let directory = openFolder()
        guard directory >= 0 else { return Data() }
        defer { close(directory) }
        let section = Self.readSection(energy.lastPathComponent, in: directory, limit: byteLimit)
        guard section.offset > 0 else { return section.bytes }
        let bytes = section.bytes
        // Même convention que la rotation Batterie : reprendre après le premier retour à la ligne.
        guard let first = bytes.firstIndex(of: 10) else { return Data() }
        return bytes[(first + 1)...]
    }

    /// Lit les deux actifs seulement, en un seul tour de `diskQueue`. Aucun accès si DEC-07 est bloqué.
    public func captureJournal(now: () -> Date = Date.init) -> DiagnosticJournalCapture {
        captureJournal(byteLimit: DiagnosticJournalPolicy.rotationBytes, now: now)
    }

    func captureJournal(byteLimit: Int, now: () -> Date) -> DiagnosticJournalCapture {
        dispatchPrecondition(condition: .onQueue(diskQueue))
        precondition(byteLimit > 0)
        let asOf = now()
        let revision = journalRevision
        func unavailable(_ status: DiagnosticJournalCapture.Status) -> DiagnosticJournalCapture {
            .init(asOf: asOf, revision: revision, previous: .init(status: status), current: .init(status: status))
        }
        guard isReady else { return unavailable(.blocked) }
        // Ancre les deux lectures dans le même dossier ordinaire, sans suivre un lien au nom Diagnostics.
        let directory = openFolder()
        guard directory >= 0 else { return unavailable(errno == ENOENT ? .absent : .unreadable) }
        defer { close(directory) }
        return .init(asOf: asOf, revision: revision,
                     previous: Self.readSection(DiagnosticJournalPolicy.previousName, in: directory, limit: byteLimit),
                     current: Self.readSection(DiagnosticJournalPolicy.currentName, in: directory, limit: byteLimit))
    }

    /// Ancre les accès par nom dans un dossier ouvert sans suivre un lien au nom Diagnostics.
    func openFolder() -> Int32 {
        open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    }

    private static func readSection(_ name: String, in directory: Int32, limit: Int) -> DiagnosticJournalCapture.Section {
        var entry = stat()
        guard fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else {
            return .init(status: errno == ENOENT ? .absent : .unreadable)
        }
        // Un lien physique peut aussi donner un autre fichier à lire sous le nom attendu.
        guard (entry.st_mode & S_IFMT) == S_IFREG, entry.st_nlink == 1 else { return .init(status: .unreadable) }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return .init(status: errno == ENOENT ? .absent : .unreadable) }
        defer { close(fd) }
        var before = stat()
        guard fstat(fd, &before) == 0, before.st_dev == entry.st_dev, before.st_ino == entry.st_ino, before.st_nlink == 1
        else { return .init(status: .unreadable) }
        return readSuffix(fd, stat: before, limit: limit)
    }

    /// Lit au plus `limit` octets d'un fichier ordinaire déjà ouvert, sans déplacer sa position d'écriture.
    /// `readAt` permet de mesurer les lectures réelles en test ; le chemin normal appelle `pread`.
    static func readSuffix(_ fd: Int32, stat before: stat, limit: Int,
                           readAt: (Int32, UnsafeMutableRawPointer, Int, off_t) -> Int = pread)
        -> DiagnosticJournalCapture.Section {
        guard (before.st_mode & S_IFMT) == S_IFREG, before.st_size >= 0 else { return .init(status: .unreadable) }
        guard before.st_size > 0 else { return .init(status: .empty) }
        let count = Int(min(Int64(limit), before.st_size))
        let offset = before.st_size - Int64(count)
        var bytes = Data(count: count)
        let complete = bytes.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return false }
            var read = 0
            while read < count {
                let n = readAt(fd, base.advanced(by: read), count - read, offset + Int64(read))
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { return false }
                read += n
            }
            return true
        }
        // L'app sérialise ses propres écrivains, mais Fichiers peut modifier un actif de l'extérieur.
        var after = stat()
        guard complete, fstat(fd, &after) == 0, after.st_size == before.st_size,
              after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec else { return .init(status: .unreadable) }
        // Le lecteur reçoit le suffixe brut et décide où reprendre à une frontière de ligne.
        return .init(status: offset > 0 ? .truncated : .available, bytes: bytes, offset: offset)
    }
}
