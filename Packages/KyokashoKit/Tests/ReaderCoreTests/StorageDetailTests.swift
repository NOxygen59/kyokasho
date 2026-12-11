// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
@testable import ReaderCore
import XCTest

/// P-31 : détail dépliable du stockage, sur de vrais dossiers temporaires (revue Codex du lot rapide).
final class StorageDetailTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-detail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String, bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    func testFileRootGivesItsOwnLine() throws {
        // Revue Codex 1 : la base SQLite est une racine fichier, pas un dossier.
        let base = try file("kyokasho.sqlite", bytes: 50_000)
        let result = StorageDetail.entries(in: [base], excluding: [])
        XCTAssertTrue(result.complete)
        XCTAssertEqual(result.entries.map(\.url.lastPathComponent), ["kyokasho.sqlite"])
        XCTAssertFalse(result.entries[0].isFolder)
    }

    func testExcludedFoldersAreLeftOutAtEveryDepth() throws {
        _ = try file("Library/a.bin", bytes: 40_000)
        _ = try file("Library/Support/counted/big.bin", bytes: 400_000)
        _ = try file("Library/Support/counted/inner/more.bin", bytes: 400_000)
        let free = try file("Library/Support/free.bin", bytes: 20_000)
        let library = root.appendingPathComponent("Library")
        let counted = library.appendingPathComponent("Support/counted")
        // Exclusion ancêtre et descendante : retirée une seule fois (revue Codex 4).
        let excluded = [counted, counted.appendingPathComponent("inner")]
        let result = StorageDetail.entries(in: [library], excluding: excluded)
        XCTAssertTrue(result.complete)
        let support = try XCTUnwrap(result.entries.first { $0.url.lastPathComponent == "Support" })
        XCTAssertEqual(support.bytes, StorageDetail.measure(free).bytes)
        let inside = StorageDetail.entries(in: [support.url], excluding: excluded)
        XCTAssertEqual(inside.entries.map(\.url.lastPathComponent), ["free.bin"])
    }

    func testFolderBoundaryAndTopmost() {
        let library = URL(fileURLWithPath: "/x/Library")
        XCTAssertTrue(StorageDetail.isInside(URL(fileURLWithPath: "/x/Library/a"), library))
        XCTAssertFalse(StorageDetail.isInside(URL(fileURLWithPath: "/x/Library2/a"), library))
        let topmost = StorageDetail.topmost([library, library.appendingPathComponent("a"), library],
                                            under: URL(fileURLWithPath: "/x"))
        XCTAssertEqual(topmost.map(\.path), ["/x/Library"])
    }

    func testMissingRootIsNotAnError() {
        let result = StorageDetail.entries(in: [root.appendingPathComponent("absent")], excluding: [])
        XCTAssertTrue(result.complete)
        XCTAssertTrue(result.entries.isEmpty)
    }

    func testExcludedUnreadableBranchIsNotWalked() throws {
        // Revue Codex 4 (passage 2) : une branche comptée ailleurs n'est pas parcourue, même illisible.
        let free = try file("Library/free.bin", bytes: 30_000)
        _ = try file("Library/counted/x.bin", bytes: 10_000)
        let counted = root.appendingPathComponent("Library/counted")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: counted.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: counted.path) }
        let library = root.appendingPathComponent("Library")
        let measured = StorageDetail.measure(library, excluding: [counted])
        XCTAssertTrue(measured.complete)
        XCTAssertEqual(measured.bytes, StorageDetail.measure(free).bytes)
        let result = StorageDetail.entries(in: [root], excluding: [counted])
        XCTAssertTrue(result.complete)
    }

    func testExcludedFileIsLeftOut() throws {
        // La base SQLite est comptée dans « Base » : « Autres » ne la reprend pas.
        let base = try file("Support/kyokasho.sqlite", bytes: 80_000)
        let other = try file("Support/settings.plist", bytes: 4_000)
        let measured = StorageDetail.measure(root.appendingPathComponent("Support"), excluding: [base])
        XCTAssertEqual(measured.bytes, StorageDetail.measure(other).bytes)
    }

    func testUnreadableFolderMakesTheDetailIncomplete() throws {
        _ = try file("Locked/inner/x.bin", bytes: 10_000)
        let locked = root.appendingPathComponent("Locked/inner")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let result = StorageDetail.entries(in: [root.appendingPathComponent("Locked")], excluding: [])
        XCTAssertFalse(result.complete)
    }
}
