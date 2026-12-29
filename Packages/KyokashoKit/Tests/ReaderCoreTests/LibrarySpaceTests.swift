// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import XCTest

final class LibrarySpaceTests: XCTestCase {
    func testPersistedIdentifiersAndInvalidSelection() {
        XCTAssertEqual(LibrarySpace.study.paletteKey, "appearance.ipadLibrary.palette.study")
        XCTAssertEqual(LibrarySpace.manga.paletteKey, "appearance.ipadLibrary.palette.manga")
        XCTAssertEqual(LibrarySpace.paletteID("paper", available: ["paper"]), "paper")
        XCTAssertNil(LibrarySpace.paletteID("retired", available: ["paper"]))
        XCTAssertNil(LibrarySpace.paletteID(nil, available: ["paper"]))
    }

    func testDocumentSpaceTakesPriorityAndReturnRestoresLibrary() {
        let overrides: [LibrarySpace: String] = [.study: "paper", .manga: "night"]
        let available: Set<String> = ["paper", "night"]
        let comic = LibraryDocument(id: "comic", title: "Manga", originalFileName: "manga.cbz", pageCount: 1, fileSize: 1)
        let book = LibraryDocument(id: "book", title: "Livre", originalFileName: "book.pdf", pageCount: 1, fileSize: 1)
        XCTAssertEqual(LibrarySpace(document: comic), .manga)
        XCTAssertEqual(LibrarySpace(document: book), .study)
        XCTAssertEqual(LibrarySpace.effectivePaletteID(general: "general", overrides: overrides, library: .study,
                                                       document: LibrarySpace(document: comic), available: available, enabled: true), "night")
        XCTAssertEqual(LibrarySpace.effectivePaletteID(general: "general", overrides: overrides, library: .manga,
                                                       document: LibrarySpace(document: book), available: available, enabled: true), "paper")
        XCTAssertEqual(LibrarySpace.effectivePaletteID(general: "general", overrides: overrides, library: .study,
                                                       document: nil, available: available, enabled: true), "paper")
    }

    func testFallbackForMissingInvalidOrDisabledOverrides() {
        for overrides: [LibrarySpace: String] in [[:], [.manga: "retired"]] {
            XCTAssertEqual(LibrarySpace.effectivePaletteID(general: "general", overrides: overrides, library: .study,
                                                           document: .manga, available: ["night"], enabled: true), "general")
        }
        XCTAssertEqual(LibrarySpace.effectivePaletteID(general: "general", overrides: [.manga: "night"], library: .study,
                                                       document: .manga, available: ["night"], enabled: false), "general")
    }

    /// Décision du 14/12/2026 : un ancien thème enregistré devient le nouveau, partout où il était choisi ; une seconde
    /// lecture n'écrit plus rien, et un choix valide, absent ou retiré n'est pas touché.
    private func migrated(_ stored: [String: String], spaces: Bool = true) -> [String: String] {
        var stored = stored
        let known = Set(ThemeMigration.replacements.values).union(["genko"])
        for (key, id) in ThemeMigration.changes(available: known, spaces: spaces, { stored[$0] }) { stored[key] = id }
        XCTAssertTrue(ThemeMigration.changes(available: known, spaces: spaces) { stored[$0] }.isEmpty, "sans effet la deuxième fois")
        return stored
    }

    func testStoredThemesFollowTheirReplacement() {
        let general = "theme.id", study = LibrarySpace.study.paletteKey, manga = LibrarySpace.manga.paletteKey
        XCTAssertEqual(migrated([general: "papier", manga: "sakura"]), [general: "koi", manga: "rose"])
        // L'ancien choix de l'espace principal devient celui de l'app ; le manga garde ce qu'il affichait.
        XCTAssertEqual(migrated([general: "atelier", study: "papier"]), [general: "koi", manga: "chrome"])
        XCTAssertEqual(migrated([general: "atelier", study: "papier", manga: "genko"]), [general: "koi", manga: "genko"])
        XCTAssertEqual(migrated([study: "papier"]), [general: "koi", manga: "chrome"])
        XCTAssertEqual(migrated([general: "papier", study: "papier"]), [general: "koi"])
        // Thème retiré : l'exception s'en va, le reste n'est pas touché.
        XCTAssertEqual(migrated([general: "showa", study: "showa"]), [general: "showa"])
        XCTAssertEqual(migrated([general: "atelier", study: "papier"], spaces: false), [general: "chrome", study: "koi"])
        XCTAssertEqual(ThemeMigration.replacements.count, 13)
        XCTAssertTrue(Set(ThemeMigration.replacements.values).isDisjoint(with: ThemeMigration.replacements.keys))
    }
}
