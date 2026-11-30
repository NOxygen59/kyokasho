// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
@testable import OCRKit
import XCTest

/// PLAN-DIAG-001 E3 tranche 8 (inventaire `E3-T8-INVENTAIRE-LOCALMODELS.md`, AV-DIAG-009) : modèles importés sur de vrais
/// dossiers temporaires — même repli et mêmes effets qu'avant, événement complet sur une vraie erreur, silence pour une
/// absence normale ; liste illisible et dossier non rendu signalés pour le message de l'app.
final class LocalModelsDiagnosticsTests: XCTestCase {
    private var root: URL!
    private var models: URL!
    private var events: [DiagnosticEvent] = []
    private var report: LocalModels.Report { { [unowned self] in self.events.append($0) } }
    private var locked: [URL] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("modloc-diag-\(UUID().uuidString)", isDirectory: true)
        models = root.appendingPathComponent("Models", isDirectory: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        events = []
        locked = []
    }

    override func tearDownWithError() throws {
        for url in locked { chmod(url.path, 0o755) }
        try? FileManager.default.removeItem(at: root)
    }

    private func lock(_ url: URL, _ mode: mode_t) {
        chmod(url.path, mode)
        locked.append(url)
    }

    /// Faux modèle complet (petits fichiers), comme `LocalModelsTests`.
    private func fakeModel(_ name: String = "ModeleSentinelle") throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"model_type": "qwen3_5"}"#.write(to: folder.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        for file in LocalModels.requiredFiles where file != "config.json" {
            try "{}".write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        try "{{ messages }}".write(to: folder.appendingPathComponent("chat_template.jinja"), atomically: true, encoding: .utf8)
        try Data(repeating: 1, count: 1_000).write(to: folder.appendingPathComponent("model.safetensors"))
        return folder
    }

    private func measured(_ body: () throws -> Any?) throws -> DiagnosticCause {
        do { _ = try body() } catch {
            let ns = error as NSError
            return .systeme(domain: ns.domain, code: ns.code)
        }
        XCTFail("l'appel direct devait échouer")
        return .aucune
    }

    private func assertFallback(_ event: DiagnosticEvent?, _ step: String, cause: DiagnosticCause,
                                file: StaticString = #filePath, line: UInt = #line) {
        guard let event else { return XCTFail("aucun événement", file: file, line: line) }
        XCTAssertEqual(event.step.description, step, file: file, line: line)
        XCTAssertEqual(event.level, .erreur, file: file, line: line)
        XCTAssertEqual(event.zone, .modeles, file: file, line: line)
        XCTAssertEqual(event.outcome, .repli, file: file, line: line)
        XCTAssertEqual(event.cause, cause, file: file, line: line)
        XCTAssertNil(event.ref, file: file, line: line)
        XCTAssertNil(event.op, file: file, line: line)
        XCTAssertNil(event.parent, file: file, line: line)
        XCTAssertNil(event.durationMs, file: file, line: line)
        XCTAssertNil(event.memoryMB, file: file, line: line)
        XCTAssertTrue(event.counts.isEmpty, file: file, line: line)
        let text = DiagnosticLine.event(event, at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(text.contains("[erreur] [modeles] étape=\(step) issue=repli"), text, file: file, line: line)
        for leak in ["ModeleSentinelle", "modeles-sentinelle", "modloc-diag", "/private", "/var", "doc="] {
            XCTAssertFalse(text.contains(leak), text, file: file, line: line)
        }
    }

    // MARK: - Validation (sites 1 à 6)

    func testNominalValidationAndInstallAreSilent() throws {
        let folder = try fakeModel()
        let (info, _) = try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report).infos.map(\.id), [info.id])
        _ = LocalModels.spec(info, in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(events.isEmpty, "absences normales (local.json, index, chat_template.json) silencieuses")
    }

    func testMissingConfigIsSilentAndSameError() throws {
        let folder = try fakeModel()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try LocalModels.validate(folder, filter: DiagnosticOnceFilter(), report: report)) {
            XCTAssertEqual($0 as? LocalModels.ImportError, .unreadableConfig)
        }
        XCTAssertTrue(events.isEmpty)
    }

    func testBrokenJSONFilesKeepTheirErrorAndEmit() throws {
        let cause = try measured { try JSONSerialization.jsonObject(with: Data("{pas du json".utf8)) }
        let cases: [(file: String, step: String, error: LocalModels.ImportError?)] = [
            ("config.json", "modele_config_illisible", .unreadableConfig),
            ("tokenizer_config.json", "modele_tokenizer_illisible", .unreadableTokenizer),
            ("model.safetensors.index.json", "modele_index_illisible", nil),
        ]
        for item in cases {
            events = []
            let folder = try fakeModel("ModeleSentinelle-\(item.step)")
            try Data("{pas du json".utf8).write(to: folder.appendingPathComponent(item.file))
            for _ in 0..<2 {
                XCTAssertThrowsError(try LocalModels.validate(folder, filter: DiagnosticOnceFilter(), report: report)) { error in
                    if let expected = item.error { XCTAssertEqual(error as? LocalModels.ImportError, expected, item.file) }
                    else if case .badWeights = error as? LocalModels.ImportError {} else { XCTFail("badWeights attendu : \(error)") }
                }
            }
            XCTAssertEqual(events.count, 2, "\(item.file) : refus déjà affiché, non plafonné")
            for event in events { assertFallback(event, item.step, cause: cause) }
        }
    }

    func testNonObjectJSONRootIsSameRefusalWithoutEvent() throws {
        let folder = try fakeModel()
        try Data("[1, 2]".utf8).write(to: folder.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try LocalModels.validate(folder, report: report)) {
            XCTAssertEqual($0 as? LocalModels.ImportError, .unreadableConfig)
        }
        XCTAssertTrue(events.isEmpty, "racine non objet : aucune erreur système à journaliser")
    }

    func testUnreadableModelFolderListingEmits() throws {
        let folder = try fakeModel()
        lock(folder, 0o311) // traversable (lecture des fichiers par chemin), mais pas listable
        let cause = try measured { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        _ = try? LocalModels.validate(folder, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(events.filter { $0.step.description == "modele_dossier_liste" }.count, 1)
        assertFallback(events.first { $0.step.description == "modele_dossier_liste" }, "modele_dossier_liste", cause: cause)
    }

    // MARK: - Installation et retour arrière (sites 7 à 13)

    /// Dossier de l'utilisateur non inscriptible : iOS/macOS refuse de le déplacer (renommer un dossier demande d'écrire
    /// son lien parent), il est donc **copié** ; la copie garde ses droits, `local.json` ne peut pas y être écrit, l'import
    /// échoue comme avant et la préparation ne peut pas être retirée (site 10) : elle reste, l'original est intact.
    /// (Un refus du retour d'un dossier déplacé — `keptAside` — n'est pas provocable sans crochet : couvert par relecture.)
    func testFailedCopyStagingNotRemovedEmits() throws {
        let folder = try fakeModel()
        lock(folder, 0o555)
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, available: { 1 << 40 }, filter: DiagnosticOnceFilter(),
                                                     report: report))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("model.safetensors").path), "original intact")
        let leftovers = try FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)
        XCTAssertEqual(leftovers.count, 1, "préparation restée")
        let staging = try XCTUnwrap(leftovers.first)
        // `removeItem` efface ce qu'il peut (dont la marque `.copie`) puis échoue sur la copie protégée : comportement
        // préexistant, inchangé (au prochain nettoyage, cette copie serait rendue comme un dossier récupéré, sans perte).
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.appendingPathComponent("local-modelesentinelle/model.safetensors").path))
        let cause = try measured { try FileManager.default.removeItem(at: staging) }
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_preparation_echec_non_effacee", cause: cause)
        for item in try FileManager.default.subpathsOfDirectory(atPath: staging.path) { locked.append(staging.appendingPathComponent(item)) }
    }

    func testFreeSpaceUnknownEmits() throws {
        let missing = root.appendingPathComponent("absent-sentinelle", isDirectory: true)
        let cause = try measured { try missing.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) }
        XCTAssertNil(LocalModels.freeSpace(at: missing, report: report))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_place_libre", cause: cause)
        XCTAssertNotNil(LocalModels.freeSpace(at: root, report: report))
        XCTAssertEqual(events.count, 1, "nominal silencieux")
    }

    func testRestoreTokenizerFailures() throws {
        let folder = try fakeModel()
        let config = folder.appendingPathComponent("tokenizer_config.json")
        let backup = folder.appendingPathComponent("tokenizer_config.original.json")
        // Nominal : copie corrigée retirée, original remis.
        try Data("corrigé".utf8).write(to: config)
        try Data("original".utf8).write(to: backup)
        LocalModels.restoreTokenizer(in: folder, report: report)
        XCTAssertEqual(try Data(contentsOf: config), Data("original".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertTrue(events.isEmpty)
        // Retrait et remise refusés : dossier non inscriptible, les deux fichiers restent tels quels.
        try Data("corrigé".utf8).write(to: config)
        try Data("original".utf8).write(to: backup)
        lock(folder, 0o555)
        let removeCause = try measured { try FileManager.default.removeItem(at: config) }
        LocalModels.restoreTokenizer(in: folder, report: report)
        XCTAssertEqual(try Data(contentsOf: config), Data("corrigé".utf8))
        XCTAssertEqual(try Data(contentsOf: backup), Data("original".utf8), "sauvegarde gardée")
        XCTAssertEqual(events.count, 1, "retrait refusé, fichier encore là : la remise n'est pas tentée (comme avant)")
        assertFallback(events.first, "modele_tokenizer_retour_retrait", cause: removeCause)
    }

    func testRestoreTokenizerPutBackRefusedEmits() throws {
        let folder = try fakeModel()
        let config = folder.appendingPathComponent("tokenizer_config.json")
        let backup = folder.appendingPathComponent("tokenizer_config.original.json")
        try FileManager.default.removeItem(at: config)
        // La sauvegarde est un dossier placé dans un sous-dossier verrouillé ? Plus simple : config remplacé par un dossier
        // non vide, impossible à « retirer » par removeItem ? (removeItem efface les dossiers.) On rend la remise impossible
        // en faisant de la sauvegarde un lien vers un fichier absent… non : on verrouille le dossier après avoir retiré config.
        try Data("original".utf8).write(to: backup)
        lock(folder, 0o555)
        let cause = try measured { try FileManager.default.moveItem(at: backup, to: config) }
        LocalModels.restoreTokenizer(in: folder, report: report)
        XCTAssertEqual(try Data(contentsOf: backup), Data("original".utf8), "sauvegarde gardée")
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        XCTAssertEqual(events.count, 1, "copie absente : retrait silencieux ; remise refusée : une ligne")
        assertFallback(events.first, "modele_tokenizer_retour_remise", cause: cause)
    }

    // MARK: - Liste (sites 14 à 16, classe c)

    func testInstalledReportMissingRootSilentUnreadableSignals() throws {
        let absent = root.appendingPathComponent("aucun-modele", isDirectory: true)
        let none = LocalModels.installedReport(in: absent, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(none.infos.isEmpty); XCTAssertFalse(none.unreadable)
        XCTAssertTrue(events.isEmpty, "aucun modèle encore : silence, sans message")
        // Dossier illisible.
        let (info, _) = try LocalModels.install(try fakeModel(), into: models, report: { _ in })
        lock(models, 0o311)
        let cause = try measured { try FileManager.default.contentsOfDirectory(at: self.models, includingPropertiesForKeys: nil) }
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 {
            let listed = LocalModels.installedReport(in: models, filter: filter, report: report)
            XCTAssertTrue(listed.infos.isEmpty, "masqué comme avant"); XCTAssertTrue(listed.unreadable, "message")
        }
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "modeles_liste_lecture", cause: cause)
        chmod(models.path, 0o755)
        XCTAssertEqual(LocalModels.installed(in: models, report: report).map(\.id), [info.id], "fichiers restés sur le disque")
    }

    func testBrokenInfoHidesModelAndSignalsMissingInfoDoesNot() throws {
        let (info, _) = try LocalModels.install(try fakeModel(), into: models, report: { _ in })
        let infoURL = models.appendingPathComponent(info.id).appendingPathComponent("local.json")
        try Data("{abîmé".utf8).write(to: infoURL)
        let cause = try measured { try JSONDecoder().decode(LocalModels.Info.self, from: Data("{abîmé".utf8)) }
        let broken = LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(broken.infos.isEmpty); XCTAssertTrue(broken.unreadable)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_fiche_illisible", cause: cause)
        events = []
        try FileManager.default.removeItem(at: infoURL)
        let missing = LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(missing.infos.isEmpty); XCTAssertFalse(missing.unreadable, "fiche absente : cas normal")
        XCTAssertTrue(events.isEmpty)
    }

    func testSpecWithUnreadableFolderHasNoFilesAndEmits() throws {
        let (info, _) = try LocalModels.install(try fakeModel(), into: models, report: { _ in })
        let folder = models.appendingPathComponent(info.id)
        lock(folder, 0o311)
        let cause = try measured { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 { XCTAssertTrue(LocalModels.spec(info, in: models, filter: filter, report: report).files.isEmpty) }
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "modele_fichiers_liste", cause: cause)
    }

    // MARK: - Nettoyage (sites 17 à 23, classe c pour les dossiers déplacés)

    private func movedStaging(_ name: String = "local-modeles-sentinelle") throws -> (staging: URL, moved: URL) {
        let staging = models.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        let moved = staging.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
        try Data("poids".utf8).write(to: moved.appendingPathComponent("model.safetensors"))
        return (staging, moved)
    }

    func testLeftoversNominalAreSilent() throws {
        let (_, moved) = try movedStaging()
        let recovery = root.appendingPathComponent("Récupérés", isDirectory: true)
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: recovery, report: report)
        XCTAssertEqual(result.recovered.count, 1); XCTAssertEqual(result.keptHidden, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(LocalModels.removeLeftovers(in: root.appendingPathComponent("absent"), report: report), [])
        XCTAssertTrue(events.isEmpty, "dossier des modèles absent : silence")
    }

    func testRecoveryMoveRefusedKeepsFolderHiddenAndSignals() throws {
        let (staging, moved) = try movedStaging()
        // Destination impossible : un fichier ordinaire à la place du dossier de récupération.
        let recovery = root.appendingPathComponent("Récupérés")
        try Data("fichier".utf8).write(to: recovery)
        let createCause = try measured { try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: true) }
        let target = recovery.appendingPathComponent("Modèle-récupéré-" + moved.lastPathComponent, isDirectory: true)
        let moveCause = try measured {
            let probe = self.root.appendingPathComponent("sonde", isDirectory: true)
            try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: probe, to: target)
            return nil
        }
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: recovery, report: report)
        XCTAssertEqual(result.recovered, []); XCTAssertEqual(result.keptHidden, 1, "message")
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("model.safetensors")), Data("poids".utf8), "jamais effacé")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.path), "préparation gardée")
        XCTAssertEqual(events.map(\.step.description), ["modele_recuperation_dossier", "modele_recuperation_deplacement"])
        assertFallback(events[0], "modele_recuperation_dossier", cause: createCause)
        assertFallback(events[1], "modele_recuperation_deplacement", cause: moveCause)
    }

    func testRecoveryListingRefusedKeepsStagingAndSignals() throws {
        let (staging, moved) = try movedStaging()
        lock(staging, 0o311)
        let cause = try measured { try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) }
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: root.appendingPathComponent("R"), report: report)
        XCTAssertEqual(result.recovered, []); XCTAssertEqual(result.keptHidden, 1)
        chmod(staging.path, 0o755)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path), "dossier gardé")
        XCTAssertEqual(events.first?.step.description, "modele_recuperation_liste")
        assertFallback(events.first, "modele_recuperation_liste", cause: cause)
    }

    func testUnfinishedCopyNotRemovedEmitsWithoutSignal() throws {
        let staging = models.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        let inner = staging.appendingPathComponent("local-copie", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data().write(to: staging.appendingPathComponent(".copie"))
        try Data("x".utf8).write(to: inner.appendingPathComponent("f"))
        lock(inner, 0o555)
        let cause = try measured { try FileManager.default.removeItem(at: staging) }
        let result = LocalModels.removeLeftoversReport(in: models, report: report)
        XCTAssertEqual(result.keptHidden, 0, "copie : l'original est resté, pas de message")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_copie_inachevee_non_effacee", cause: cause)
    }

    // MARK: - Annulation

    func testCancellationIsNeverAFallback() {
        LocalModels.fallback("modele_place_libre", CancellationError(), filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(events.isEmpty)
    }
}
