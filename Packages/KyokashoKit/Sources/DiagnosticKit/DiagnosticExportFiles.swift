// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Darwin
import Foundation

/// Dossier temporaire privé et unique. Un bail couvre la préparation terminée et la présentation système ; la purge
/// ne touche jamais un bail vivant, ni les autres fichiers temporaires. Aucun chemin actif n'est accepté en entrée.
public actor DiagnosticExportFiles {
    public static let shared = DiagnosticExportFiles(temporaryDirectory: FileManager.default.temporaryDirectory)

    public struct Lease: Identifiable, Sendable {
        public let id: UUID
        public let url: URL
        private let generation: DiagnosticExportGeneration

        /// Dernière vérification sur l'acteur principal, juste avant de présenter sans `await`.
        public var isCurrent: Bool { generation.isCurrent }

        fileprivate init(url: URL, generation: DiagnosticExportGeneration) {
            self.id = UUID()
            self.url = url
            self.generation = generation
        }
    }

    /// Aucun chemin ni message système ne sort du service. Les deux retraits sont tentés indépendamment.
    public struct EraseResult: Sendable {
        public let familyComplete: Bool
        public let privateCopyComplete: Bool
    }

    private enum Failure: Error { case busy, stale, unavailable }
    private static let directory = "KyokashoDiagnosticExport"
    private static let destination = "diagnostic.txt"
    private static let staging = ".diagnostic.pending"
    private let temporaryDirectory: URL
    private var active: UUID?
    private var erasing = false

    init(temporaryDirectory: URL) { self.temporaryDirectory = temporaryDirectory }

    /// À appeler au lancement ; les mêmes deux noms sont vérifiés avant chaque nouvelle préparation.
    @discardableResult
    public func purgeOrphans() -> Bool {
        guard active == nil else { return true }
        do {
            guard let directory = try openDirectory(create: false) else { return true }
            defer { close(directory) }
            return Self.purge(in: directory)
        } catch { return false }
    }

    /// N'expose l'URL qu'après fermeture et renommage atomique dans le dossier privé.
    public func prepare(_ payload: DiagnosticExportPayload) throws -> Lease {
        try Task.checkCancellation()
        guard !erasing, active == nil else { throw Failure.busy }
        guard payload.generation.isCurrent else { throw Failure.stale }
        guard let directory = try openDirectory(create: true) else { throw Failure.unavailable }
        defer { close(directory) }
        guard Self.purge(in: directory) else { throw Failure.unavailable }
        do {
            let fd = openat(directory, Self.staging, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            guard fd >= 0 else { throw Failure.unavailable }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: payload.bytes)
            try file.close()
            try Task.checkCancellation()
            guard renameat(directory, Self.staging, directory, Self.destination) == 0 else { throw Failure.unavailable }
            let lease = Lease(url: temporaryDirectory.appendingPathComponent(Self.directory, isDirectory: true)
                .appendingPathComponent(Self.destination), generation: payload.generation)
            active = lease.id
            return lease
        } catch {
            _ = Self.purge(in: directory)
            throw error
        }
    }

    /// Le coordinateur UIKit doit exclure une présentation (y compris pendant la libération du bail) jusqu'au retour.
    /// Aucune nouvelle préparation n'entre pendant la coupure ; un bail préparé mais non livré est révoqué.
    public func eraseUnshared(_ family: DiagnosticFileMigration.Family, in store: DiagnosticStore) async -> EraseResult? {
        guard !erasing else { return nil }
        erasing = true
        defer { erasing = false }
        let familyComplete = await store.readOnDisk { store.erase(family) }
        active = nil
        return EraseResult(familyComplete: familyComplete, privateCopyComplete: purgeOrphans())
    }

    /// Seul le bail courant peut libérer le fichier. Un retrait raté reste à rejouer, pas un bail bloqué.
    @discardableResult
    public func finish(_ lease: Lease) -> Bool {
        guard active == lease.id else { return false }
        active = nil
        return purgeOrphans()
    }

    private func openDirectory(create: Bool) throws -> Int32? {
        let parent = open(temporaryDirectory.path, O_RDONLY | O_DIRECTORY | O_NONBLOCK | O_CLOEXEC)
        guard parent >= 0 else { throw Failure.unavailable }
        defer { close(parent) }
        if create, mkdirat(parent, Self.directory, mode_t(0o700)) != 0, errno != EEXIST { throw Failure.unavailable }
        let directory = openat(parent, Self.directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard directory >= 0 else {
            if !create, errno == ENOENT { return nil }
            throw Failure.unavailable
        }
        var info = stat()
        guard fstat(directory, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else {
            close(directory)
            throw Failure.unavailable
        }
        return directory
    }

    private static func purge(in directory: Int32) -> Bool {
        let staged = unlinkat(directory, staging, 0) == 0 || errno == ENOENT
        let published = unlinkat(directory, destination, 0) == 0 || errno == ENOENT
        return staged && published
    }
}
