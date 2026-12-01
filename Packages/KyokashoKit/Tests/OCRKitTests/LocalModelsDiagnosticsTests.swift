// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@_spi(Testing) import DiagnosticKit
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
        LocalModels.fault = nil
        LocalModels.trace = nil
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
            return .systeme(domain: .test(ns.domain), code: ns.code)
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
                    else {
                        XCTAssertEqual(error as? LocalModels.ImportError,
                                       .badWeights(String(localized: "index des poids illisible ou vide", bundle: .main)))
                    }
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

    /// Octets de chaque fichier d'un dossier, par chemin relatif (positions et contenus).
    private func snapshot(_ folder: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            var isDir: ObjCBool = false
            let url = folder.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue { out[path] = try Data(contentsOf: url) }
        }
        return out
    }

    /// Site 10, branche **copie** : dossier de l'utilisateur non inscriptible, donc non déplaçable ; la copie garde ses droits,
    /// `local.json` ne peut pas y être écrit (erreur initiale), la préparation ne peut pas être retirée (ligne) : l'erreur
    /// initiale est propagée, l'original et la copie restante sont intacts. Erreurs mesurées sur des **jumeaux** distincts.
    func testFailedCopyStagingNotRemovedEmits() throws {
        let folder = try fakeModel()
        let neighbour = root.appendingPathComponent("voisin.txt")
        try Data("voisin".utf8).write(to: neighbour)
        let before = try snapshot(folder)
        // Sonde 1 (écriture de la fiche) et sonde 2 (retrait d'une préparation marquée) : deux arbres indépendants.
        let probeCopy = root.appendingPathComponent("sonde-ecriture/copie", isDirectory: true)
        try FileManager.default.createDirectory(at: probeCopy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: folder, to: probeCopy)
        let probeStaging = root.appendingPathComponent("sonde-retrait/.import-jumeau", isDirectory: true)
        try FileManager.default.createDirectory(at: probeStaging, withIntermediateDirectories: true)
        try Data().write(to: probeStaging.appendingPathComponent(".copie"))
        let probeInner = probeStaging.appendingPathComponent("local-jumeau", isDirectory: true)
        try FileManager.default.copyItem(at: folder, to: probeInner)
        lock(probeCopy, 0o555); lock(probeInner, 0o555); lock(folder, 0o555)
        let initialCause = try measured { try Data("{}".utf8).write(to: probeCopy.appendingPathComponent("local.json"), options: .atomic) }
        let removeCause = try measured { try FileManager.default.removeItem(at: probeStaging) }
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, available: { 1 << 40 }, filter: DiagnosticOnceFilter(),
                                                     report: report)) {
            let ns = $0 as NSError
            XCTAssertEqual(DiagnosticCause.systeme(domain: .test(ns.domain), code: ns.code), initialCause, "erreur initiale propagée")
        }
        let leftovers = try FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)
        XCTAssertEqual(leftovers.count, 1, "préparation restée")
        let staging = try XCTUnwrap(leftovers.first)
        let copy = staging.appendingPathComponent(LocalModels.id(for: folder.lastPathComponent))
        locked.append(copy)                               // droits rendus au nettoyage, même si une relecture échoue
        chmod(folder.path, 0o755); chmod(copy.path, 0o755) // et avant les relectures
        XCTAssertEqual(try snapshot(folder), before, "original intact, à sa place (branche copie)")
        XCTAssertEqual(try snapshot(copy), before, "copie restante intacte")
        XCTAssertEqual(try Data(contentsOf: neighbour), Data("voisin".utf8))
        // Préexistant, inchangé : `removeItem` a déjà effacé ce qu'il pouvait (dont la marque `.copie`) avant d'échouer.
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_preparation_echec_non_effacee", cause: removeCause)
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
        XCTAssertEqual(LocalModels.installedReport(in: models, report: report).infos.map(\.id), [info.id], "fichiers restés sur le disque")
    }

    func testBrokenInfoHidesModelAndSignalsMissingInfoDoesNot() throws {
        let (info, _) = try LocalModels.install(try fakeModel(), into: models, report: { _ in })
        let infoURL = models.appendingPathComponent(info.id).appendingPathComponent("local.json")
        try Data("{abîmé".utf8).write(to: infoURL)
        let cause = try measured {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(LocalModels.Info.self, from: Data("{abîmé".utf8))
        }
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
        XCTAssertEqual(result.recovered.count, 1); XCTAssertFalse(result.incomplete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.path))
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(LocalModels.removeLeftoversReport(in: root.appendingPathComponent("absent"), report: report).recovered, [])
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
        XCTAssertEqual(result.recovered, []); XCTAssertTrue(result.incomplete, "message")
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
        XCTAssertEqual(result.recovered, []); XCTAssertTrue(result.incomplete)
        chmod(staging.path, 0o755)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path), "dossier gardé")
        XCTAssertEqual(events.first?.step.description, "modele_recuperation_liste")
        assertFallback(events.first, "modele_recuperation_liste", cause: cause)
    }

    // MARK: - Annulation

    func testCancellationIsNeverAFallback() {
        LocalModels.fallback("modele_place_libre", CancellationError(), filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(events.isEmpty)
    }

    // MARK: - Compléments de l'approbation Codex (E3-T8-APPROBATION-CODEX.md, points 3 à 9)

    /// Site 1 : métadonnées d'une partie des poids illisibles (sous-dossier non traversable) → « manquant » comme avant.
    func testUnreadableShardMetadataIsMissingAndCapped() throws {
        let folder = try fakeModel()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("model.safetensors"))
        let sub = folder.appendingPathComponent("parties", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10).write(to: sub.appendingPathComponent("p1.safetensors"))
        try JSONSerialization.data(withJSONObject: ["weight_map": ["w": "parties/p1.safetensors"]])
            .write(to: folder.appendingPathComponent("model.safetensors.index.json"))
        lock(sub, 0o000)
        let cause = try measured {
            try sub.appendingPathComponent("p1.safetensors").resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
        }
        let filter = DiagnosticOnceFilter()
        for _ in 0..<2 {
            XCTAssertThrowsError(try LocalModels.validate(folder, filter: filter, report: report)) {
                XCTAssertEqual($0 as? LocalModels.ImportError, .missing(["parties/p1.safetensors"]))
            }
        }
        XCTAssertEqual(events.count, 1, "plafond")
        assertFallback(events.first, "modele_taille_illisible", cause: cause)
    }

    /// Site 3 : liste refusée → la vérification des liens saute la boucle (un vrai lien n'est alors pas vu), la suite est
    /// inchangée et rend le même candidat.
    func testListingRefusedSkipsLinkLoopAndContinues() throws {
        let folder = try fakeModel()
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("lien"), withDestinationURL: root)
        XCTAssertThrowsError(try LocalModels.validate(folder, report: { _ in })) {
            XCTAssertEqual($0 as? LocalModels.ImportError, .symbolicLink("lien"), "liste lisible : lien refusé")
        }
        lock(folder, 0o311)
        let cause = try measured { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
        let candidate = try LocalModels.validate(folder, filter: DiagnosticOnceFilter(), report: report)
        chmod(folder.path, 0o755)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("lien"))
        let expectedCandidate = try LocalModels.validate(folder, report: { _ in })
        XCTAssertEqual([candidate.id, candidate.name, candidate.modelType],
                       [expectedCandidate.id, expectedCandidate.name, expectedCandidate.modelType])
        // Préexistant, hors `try?` : `size(of:)` parcourt le dossier ; non listable, l'énumérateur ne rend rien, taille 0.
        XCTAssertEqual(candidate.size, 0); XCTAssertEqual(expectedCandidate.size, 1_047)
        XCTAssertEqual(candidate.id, expectedCandidate.id); XCTAssertEqual(candidate.name, "ModeleSentinelle")
        XCTAssertEqual(candidate.modelType, "qwen3_5")
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("model.safetensors")), Data(repeating: 1, count: 1_000))
        XCTAssertEqual(events.map(\.step.description), ["modele_dossier_liste"])
        assertFallback(events.first, "modele_dossier_liste", cause: cause)
    }

    /// Sites 2, 5, 6 : lecture refusée (fichier présent, prétest franchi) distincte du JSON abîmé ; même refus.
    func testReadRefusedKeepsRefusalAndEmits() throws {
        let cases: [(file: String, step: String)] = [("config.json", "modele_config_illisible"),
                                                     ("tokenizer_config.json", "modele_tokenizer_illisible"),
                                                     ("model.safetensors.index.json", "modele_index_illisible")]
        for item in cases {
            events = []
            let folder = try fakeModel("ModeleSentinelle-lecture-\(item.step)")
            let url = folder.appendingPathComponent(item.file)
            if item.file == "model.safetensors.index.json" {
                try JSONSerialization.data(withJSONObject: ["weight_map": ["w": "model.safetensors"]]).write(to: url)
            }
            lock(url, 0o000)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "prétest franchi")
            let cause = try measured { try Data(contentsOf: url) }
            XCTAssertThrowsError(try LocalModels.validate(folder, filter: DiagnosticOnceFilter(), report: report)) { error in
                switch item.file {
                case "config.json": XCTAssertEqual(error as? LocalModels.ImportError, .unreadableConfig)
                case "tokenizer_config.json": XCTAssertEqual(error as? LocalModels.ImportError, .unreadableTokenizer)
                default: XCTAssertEqual(error as? LocalModels.ImportError,
                                        .badWeights(String(localized: "index des poids illisible ou vide", bundle: .main)))
                }
            }
            XCTAssertEqual(events.count, 1, item.file)
            assertFallback(events.first, item.step, cause: cause)
        }
    }

    func testEmptyWeightMapIsRefusedWithoutEvent() throws {
        let folder = try fakeModel()
        try JSONSerialization.data(withJSONObject: ["weight_map": [String: String]()])
            .write(to: folder.appendingPathComponent("model.safetensors.index.json"))
        XCTAssertThrowsError(try LocalModels.validate(folder, report: report)) {
            XCTAssertEqual($0 as? LocalModels.ImportError, .badWeights(String(localized: "index des poids illisible ou vide", bundle: .main)))
        }
        XCTAssertTrue(events.isEmpty, "aucune erreur levée : pas de ligne")
    }

    /// Sites 11-12 : sauvegarde absente → aucune tentative ; config absente → remise tentée (couvert ci-dessus).
    func testRestoreTokenizerWithoutBackupDoesNothing() throws {
        let folder = try fakeModel()
        let config = folder.appendingPathComponent("tokenizer_config.json")
        let before = try Data(contentsOf: config)
        lock(folder, 0o555)
        LocalModels.restoreTokenizer(in: folder, report: report)
        XCTAssertEqual(try Data(contentsOf: config), before)
        XCTAssertTrue(events.isEmpty)
    }

    /// Sites 14-15 : liste partielle (une fiche illisible ne masque pas sa voisine), lecture refusée distincte du décodage,
    /// identifiant différent masqué sans signal, relecture après réparation sans attendre un lancement.
    func testInstalledReportPartialListAndRepair() throws {
        let (good, _) = try LocalModels.install(try fakeModel("ModeleSentinelle-A"), into: models, report: { _ in })
        let (bad, _) = try LocalModels.install(try fakeModel("ModeleSentinelle-B"), into: models, report: { _ in })
        _ = (good, bad)
        let baseline = LocalModels.installedReport(in: models, report: { _ in }).infos   // dates relues (ISO 8601 à la seconde)
        let badInfo = models.appendingPathComponent(bad.id).appendingPathComponent("local.json")
        let saved = try Data(contentsOf: badInfo)
        lock(badInfo, 0o000)
        let readCause = try measured { try Data(contentsOf: badInfo) }
        let refused = LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(refused.infos.map(\.id), [good.id], "voisine valide visible"); XCTAssertTrue(refused.unreadable)
        assertFallback(events.first, "modele_fiche_illisible", cause: readCause)
        chmod(badInfo.path, 0o644)
        // Identifiant différent : masqué, sans ligne ni signal.
        events = []
        let other = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        var changed = other; changed["id"] = "local-autre"
        try JSONSerialization.data(withJSONObject: changed).write(to: badInfo)
        let mismatch = LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(mismatch.infos.map(\.id), [good.id]); XCTAssertFalse(mismatch.unreadable)
        XCTAssertTrue(events.isEmpty)
        // Réparée : relue tout de suite.
        try saved.write(to: badInfo)
        let repaired = LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(repaired.infos, baseline, "ordre par nom et fiches relues entières")
        XCTAssertEqual(baseline.map(\.id), [good.id, bad.id]); XCTAssertFalse(repaired.unreadable)
        XCTAssertTrue(events.isEmpty)
    }

    /// Le filtre ne change ni le repli ni le signal : filtre saturé (capacité 0) → mêmes résultats, aucune ligne.
    func testSaturatedFilterChangesNothingButEmission() throws {
        _ = try LocalModels.install(try fakeModel(), into: models, report: { _ in })
        lock(models, 0o311)
        let full = DiagnosticOnceFilter(capacity: 0)
        let a = LocalModels.installedReport(in: models, filter: full, report: report)
        XCTAssertTrue(a.infos.isEmpty); XCTAssertTrue(a.unreadable)
        XCTAssertTrue(events.isEmpty); XCTAssertEqual(full.saturated, 1)
    }

    /// Site 17 : liste de `Models/` refusée → ligne, aucun signal (aucune préparation constatée).
    func testCleanupRootListingRefusedEmitsWithoutSignal() throws {
        _ = try movedStaging()
        lock(models, 0o311)
        let cause = try measured { try FileManager.default.contentsOfDirectory(at: self.models, includingPropertiesForKeys: nil, options: []) }
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: root.appendingPathComponent("R"), report: report)
        XCTAssertEqual(result.recovered, []); XCTAssertFalse(result.incomplete)
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modeles_nettoyage_liste", cause: cause)
    }

    /// Site 19 puis 23 (relecture) : préparation illisible → aucun retrait ; deux étapes distinctes, dans l'ordre.
    func testUnreadableStagingIsNeverRemoved() throws {
        let (staging, moved) = try movedStaging()
        lock(staging, 0o311)
        let listCause = try measured { try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) }
        let rereadCause = try measured { try FileManager.default.contentsOfDirectory(atPath: staging.path) }
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: root.appendingPathComponent("R"), report: report)
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(events.map(\.step.description), ["modele_recuperation_liste", "modele_preparation_relecture"])
        assertFallback(events[0], "modele_recuperation_liste", cause: listCause)
        assertFallback(events[1], "modele_preparation_relecture", cause: rereadCause)
        chmod(staging.path, 0o755)
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("model.safetensors")), Data("poids".utf8))
    }

    /// Site 23 (retrait) : préparation vide constatée, retrait refusé → ligne, pas de signal.
    func testEmptyStagingRemovalRefusedEmitsWithoutSignal() throws {
        let staging = models.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        lock(models, 0o555)
        let cause = try measured { try FileManager.default.removeItem(at: staging) }
        let result = LocalModels.removeLeftoversReport(in: models, report: report)
        XCTAssertFalse(result.incomplete)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_preparation_vide_non_effacee", cause: cause)
    }

    /// Sites 20 et 22, nettoyage mixte : un dossier rendu, un autre (protégé) gardé ; cible prise jamais écrasée.
    func testMixedRecoveryKeepsFailedOneAndNeverOverwrites() throws {
        let (staging, ok) = try movedStaging("local-ok")
        let kept = staging.appendingPathComponent("local-garde", isDirectory: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try Data("poids-garde".utf8).write(to: kept.appendingPathComponent("model.safetensors"))
        try Data("{}".utf8).write(to: kept.appendingPathComponent("local.json"))
        let recovery = root.appendingPathComponent("R", isDirectory: true)
        let taken = recovery.appendingPathComponent("Modèle-récupéré-local-ok", isDirectory: true)
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        try Data("témoin".utf8).write(to: taken.appendingPathComponent("t"))
        lock(kept, 0o555)
        let ficheCause = try measured { try FileManager.default.removeItem(at: kept.appendingPathComponent("local.json")) }
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: recovery, report: report)
        XCTAssertEqual(result.recovered.map(\.lastPathComponent), ["Modèle-récupéré-local-ok-2"], "seuls les vrais déplacements")
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(try Data(contentsOf: taken.appendingPathComponent("t")), Data("témoin".utf8), "cible prise intacte")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ok.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.path), "préparation non vide gardée")
        chmod(kept.path, 0o755)
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent("model.safetensors")), Data("poids-garde".utf8))
        let steps = events.map(\.step.description)
        XCTAssertTrue(steps.contains("modele_recuperation_fiche_non_effacee"), "\(steps)")
        XCTAssertTrue(steps.contains("modele_recuperation_deplacement"), "\(steps)")
        assertFallback(events.first { $0.step.description == "modele_recuperation_fiche_non_effacee" },
                       "modele_recuperation_fiche_non_effacee", cause: ficheCause)
    }

    func testCocoaCancellationIsSilentAndLeavesFilterUnused() {
        let filter = DiagnosticOnceFilter(capacity: 1)
        LocalModels.fallback("modele_place_libre", NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError), filter: filter,
                             report: report)
        LocalModels.fallback("modele_place_libre", CancellationError(), filter: filter, report: report)
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(LocalModels.isFailure(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError), skipMissing: false))
        LocalModels.fallback("modele_place_libre", NSError(domain: NSCocoaErrorDomain, code: 257), filter: filter, report: report)
        XCTAssertEqual(events.count, 1, "filtre non consommé par les annulations")
    }

    func testFilterKeysSameStepOtherCauseOtherStep() {
        let filter = DiagnosticOnceFilter()
        let a = NSError(domain: NSCocoaErrorDomain, code: 257), b = NSError(domain: NSCocoaErrorDomain, code: 513)
        for _ in 0..<2 { LocalModels.fallback("modele_fichiers_liste", a, filter: filter, report: report) }
        LocalModels.fallback("modele_fichiers_liste", b, filter: filter, report: report)
        LocalModels.fallback("modele_taille_illisible", a, filter: filter, report: report)
        XCTAssertEqual(events.map { "\($0.step) \($0.cause.text)" },
                       ["modele_fichiers_liste NSCocoaErrorDomain#257", "modele_fichiers_liste NSCocoaErrorDomain#513",
                        "modele_taille_illisible NSCocoaErrorDomain#257"])
    }

    // MARK: - Revue R2 passage 1 (R2-CODEX-E3T8-cd5c765.md)

    /// Même panne de fiche répétée avec le **même** filtre : deux signaux, une ligne ; après réparation, signal éteint.
    func testSameInfoFailureTwiceSignalsTwiceOneLineThenRepairs() throws {
        _ = try LocalModels.install(try fakeModel(), into: models, report: { _ in })
        let baseline = LocalModels.installedReport(in: models, report: { _ in }).infos
        let info = try XCTUnwrap(baseline.first)
        let url = models.appendingPathComponent(info.id).appendingPathComponent("local.json")
        let saved = try Data(contentsOf: url)
        try Data("{abîmé".utf8).write(to: url)
        let filter = DiagnosticOnceFilter()
        XCTAssertTrue(LocalModels.installedReport(in: models, filter: filter, report: report).unreadable)
        XCTAssertTrue(LocalModels.installedReport(in: models, filter: filter, report: report).unreadable, "signal même si la ligne est plafonnée")
        XCTAssertEqual(events.count, 1)
        try saved.write(to: url)
        let repaired = LocalModels.installedReport(in: models, filter: filter, report: report)
        XCTAssertFalse(repaired.unreadable); XCTAssertEqual(repaired.infos, [info])
    }

    func testExistingEmptyRootIsSilent() {
        let result = LocalModels.installedReport(in: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(result.infos.isEmpty); XCTAssertFalse(result.unreadable); XCTAssertTrue(events.isEmpty)
    }

    /// Absence normale puis vraie panne, même filtre : l'absence n'occupe pas le filtre.
    func testMissingThenRealFailureSameFilter() {
        let filter = DiagnosticOnceFilter(capacity: 1)
        LocalModels.fallback("modele_fiche_illisible", NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError), skipMissing: true,
                             filter: filter, report: report)
        XCTAssertTrue(events.isEmpty)
        LocalModels.fallback("modele_fiche_illisible", NSError(domain: NSCocoaErrorDomain, code: 257), skipMissing: true, filter: filter,
                             report: report)
        XCTAssertEqual(events.count, 1)
    }

    /// Décodage : une erreur classée « absent » n'est jamais traitée comme une absence (ligne et signal gardés).
    func testDecodeErrorIsNeverTreatedAsMissing() throws {
        let missingLike = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)
        XCTAssertTrue(LocalModels.isFailure(missingLike, skipMissing: false))
        LocalModels.fallback("modele_config_illisible", missingLike, filter: nil, report: report)
        XCTAssertEqual(events.count, 1, "règle d'absence réservée aux lectures et retraits")
    }

    /// Même règle sur le vrai chemin de `validate` : une erreur « absent » levée au décodage de `config.json` (injectée, le
    /// décodeur JSON n'en lève pas) garde sa ligne.
    func testDecodeMissingLikeErrorInValidateEmits() throws {
        let folder = try fakeModel()
        LocalModels.fault = { if $0 == "json_decodage" { throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError) } }
        XCTAssertThrowsError(try LocalModels.validate(folder, report: report)) {
            XCTAssertEqual($0 as? LocalModels.ImportError, .unreadableConfig)
        }
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_config_illisible", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: NSFileReadNoSuchFileError))
    }

    /// Sentinelles de description, `userInfo`, nom et contenu jamais rendues.
    func testSentinelErrorDetailsNeverRendered() {
        let sentinel = NSError(domain: NSCocoaErrorDomain, code: 513, userInfo: [
            NSLocalizedDescriptionKey: "DescriptionSentinelle", NSFilePathErrorKey: "/private/var/ModeleSentinelle/model.safetensors",
            NSLocalizedFailureReasonErrorKey: "ContenuSentinelle"])
        LocalModels.fallback("modele_place_libre", sentinel, filter: nil, report: report)
        assertFallback(events.first, "modele_place_libre", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513))
        let text = DiagnosticLine.event(events[0], at: Date(timeIntervalSince1970: 0))
        for leak in ["DescriptionSentinelle", "ContenuSentinelle", "model.safetensors"] { XCTAssertFalse(text.contains(leak), text) }
    }

    // Sites non provocables sur disque : point d'injection de test, chemin de production réel du `catch`.

    func testSite4LinkMetadataRefusedIsNotALink() throws {
        let folder = try fakeModel()
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("lien"), withDestinationURL: root)
        var calls = 0
        LocalModels.fault = { key in if key == "lien" { calls += 1; throw NSError(domain: NSCocoaErrorDomain, code: 257) } }
        let filter = DiagnosticOnceFilter()
        _ = try LocalModels.validate(folder, filter: filter, report: report)
        XCTAssertGreaterThan(calls, 1, "chaque entrée tentée")
        XCTAssertEqual(events.filter { $0.step.description == "modele_lien_verification" }.count, 1, "plafond")
        assertFallback(events.first { $0.step.description == "modele_lien_verification" }, "modele_lien_verification",
                       cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 257))
    }

    func testSite7StagingRemovalRefusedAfterSuccessKeepsSuccess() throws {
        let folder = try fakeModel()
        LocalModels.fault = { if $0 == "preparation_retrait" { throw NSError(domain: NSCocoaErrorDomain, code: 513) } }
        let (info, method) = try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(method, .moved)
        LocalModels.fault = nil
        XCTAssertEqual(LocalModels.installed(in: models).map(\.id), [info.id], "succès et cache invalidé")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_preparation_non_effacee", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513))
        LocalModels.fault = { if $0 == "preparation_retrait" { throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError) } }
        events = []
        _ = try LocalModels.install(try fakeModel("ModeleSentinelle-2"), into: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertTrue(events.isEmpty, "préparation déjà absente : silence")
    }

    /// Sites 8-9 : dossier **déplacé**, échec après le déplacement (fiche), retour : fiche retirée, tokenizer rendu, remise.
    func testSites8And9MovedRollback() throws {
        // Remise réussie, retrait de fiche refusé : ligne, puis dossier rendu, erreur initiale propagée.
        var folder = try fakeModel()
        let original = try Data(contentsOf: folder.appendingPathComponent("model.safetensors"))
        let initial = NSError(domain: NSCocoaErrorDomain, code: 640)
        LocalModels.fault = { key in
            if key == "fiche_ecriture" { throw initial }
            if key == "retour_fiche" { throw NSError(domain: NSCocoaErrorDomain, code: 513) }
        }
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)) {
            XCTAssertEqual($0 as NSError, initial, "erreur initiale gardée")
        }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("model.safetensors")), original, "dossier rendu à sa place")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: models.path), [], "préparation retirée")
        XCTAssertEqual(events.map(\.step.description), ["modele_retour_fiche_non_effacee"])
        assertFallback(events.first, "modele_retour_fiche_non_effacee", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513))
        // Remise refusée : `keptAside`, préparation gardée, jamais effacée.
        events = []
        folder = try fakeModel("ModeleSentinelle-3")
        LocalModels.fault = { key in
            if key == "fiche_ecriture" { throw initial }
            if key == "retour_dossier" { throw NSError(domain: NSCocoaErrorDomain, code: 513) }
        }
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)) {
            guard case .keptAside = $0 as? LocalModels.ImportError else { return XCTFail("keptAside attendu : \($0)") }
        }
        LocalModels.fault = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let stagings = try FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)
        XCTAssertEqual(stagings.count, 1)
        let kept = try XCTUnwrap(stagings.first).appendingPathComponent(LocalModels.id(for: "ModeleSentinelle-3"))
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent("model.safetensors")), original, "gardé tel quel")
        XCTAssertEqual(events.map(\.step.description), ["modele_retour_dossier"])
        assertFallback(events.first, "modele_retour_dossier", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513))
    }

    /// Site 13 dans `install` : place libre illisible → `.unknownFreeSpace`, sans copie ni changement de l'original ;
    /// valeur fournie → le disque n'est pas consulté.
    func testSite13UnknownFreeSpaceInInstall() throws {
        let folder = try fakeModel()
        let original = try Data(contentsOf: folder.appendingPathComponent("model.safetensors"))
        lock(folder, 0o555) // le déplacement est refusé : branche copie
        var consulted = 0
        LocalModels.fault = { if $0 == "place_libre" { consulted += 1; throw NSError(domain: NSCocoaErrorDomain, code: 256) } }
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)) {
            XCTAssertEqual($0 as? LocalModels.ImportError, .unknownFreeSpace)
        }
        XCTAssertEqual(consulted, 1)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("model.safetensors")), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: models.path), [], "aucune copie, préparation retirée")
        assertFallback(events.first, "modele_place_libre", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 256))
        events = []
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, available: { 1 }, filter: DiagnosticOnceFilter(), report: report)) {
            guard case .notEnoughSpace = $0 as? LocalModels.ImportError else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(consulted, 1, "valeur fournie : disque non consulté")
        XCTAssertTrue(events.isEmpty)
    }

    /// Site 23 : préparation vide disparue avant son retrait → silence, même retour, aucun signal.
    func testSite23EmptyStagingVanishedIsSilent() throws {
        let staging = models.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var calls = 0
        LocalModels.fault = { if $0 == "preparation_vide_retrait" { calls += 1; throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError) } }
        let result = LocalModels.removeLeftoversReport(in: models, report: report)
        XCTAssertEqual(calls, 1); XCTAssertEqual(result.recovered, []); XCTAssertFalse(result.incomplete)
        XCTAssertTrue(events.isEmpty)
    }

    /// Site 18 avec sonde jumelle : copie inachevée non effacée → aucune récupération, aucun signal, marque vérifiée avant.
    func testSite18TwinProbe() throws {
        func copyStaging(in parent: URL) throws -> (URL, URL) {
            let staging = parent.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
            let inner = staging.appendingPathComponent("local-copie", isDirectory: true)
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
            try Data().write(to: staging.appendingPathComponent(".copie"))
            try Data("x".utf8).write(to: inner.appendingPathComponent("f"))
            lock(inner, 0o555)
            return (staging, inner)
        }
        let twinParent = root.appendingPathComponent("jumeau", isDirectory: true)
        try FileManager.default.createDirectory(at: twinParent, withIntermediateDirectories: true)
        let (twin, _) = try copyStaging(in: twinParent)
        let cause = try measured { try FileManager.default.removeItem(at: twin) }
        let (staging, inner) = try copyStaging(in: models)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staging.appendingPathComponent(".copie").path), "marque présente avant")
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: root.appendingPathComponent("R"), report: report)
        XCTAssertEqual(result.recovered, []); XCTAssertFalse(result.incomplete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("R").path), "copie jamais rendue")
        XCTAssertEqual(events.count, 1)
        assertFallback(events.first, "modele_copie_inachevee_non_effacee", cause: cause)
        chmod(inner.path, 0o755)
        XCTAssertEqual(try Data(contentsOf: inner.appendingPathComponent("f")), Data("x".utf8))
    }

    /// Composition du message de la section (AV9-02) : aucun signal, chacun seul, les deux, action, relecture saine.
    func testSectionNoticeComposition() {
        let recovered = String(localized: "Import interrompu retrouvé : ton dossier est dans Fichiers › Sur mon iPad › Kyōkasho › Modèles récupérés.", bundle: .main)
        let kept = String(localized: "Un import interrompu n'a pas pu être rendu : ton dossier reste gardé dans l'app, rien n'est effacé. Partage le journal de diagnostic.", bundle: .main)
        let unreadable = String(localized: "Un modèle importé n'a pas pu être lu : ses fichiers restent sur l'iPad. Partage le journal de diagnostic.", bundle: .main)
        var n = LocalModels.SectionNotice()
        n.reloaded(cleaned: (recovered: [], incomplete: false), unreadable: false)
        XCTAssertNil(n.text, "aucun signal")
        n.reloaded(cleaned: (recovered: [root], incomplete: true), unreadable: true)
        XCTAssertEqual(n.text, [recovered, kept, unreadable].joined(separator: "\n"), "récupération mixte et liste illisible")
        n.reloaded(cleaned: nil, unreadable: true)
        XCTAssertEqual(n.text, [recovered, kept, unreadable].joined(separator: "\n"), "relecture : pas de répétition, nettoyage gardé")
        n.action = "Retour d'action"
        n.reloaded(cleaned: nil, unreadable: false)
        XCTAssertEqual(n.text, ["Retour d'action", recovered, kept].joined(separator: "\n"), "relecture saine : avertissement éteint, action gardée")
        n.startAction()
        XCTAssertNil(n.text, "nouvelle action : retour et nettoyage précédents effacés")
        n.reloaded(cleaned: nil, unreadable: true)
        XCTAssertEqual(n.text, unreadable, "chacun seul")
        var k = LocalModels.SectionNotice()
        k.reloaded(cleaned: (recovered: [], incomplete: true), unreadable: false)
        XCTAssertEqual(k.text, kept)
    }

    // MARK: - Revue R2 passage 2 (R2-CODEX-E3T8-passage2-857bf3c.md)

    /// Point 5 : même filtre borné sur `installedReport` : fiche absente (ni ligne ni signal, filtre non consommé), puis
    /// fiche réellement illisible (ligne et signal).
    func testMissingThenUnreadableInfoSameBoundedFilter() throws {
        let (a, _) = try LocalModels.install(try fakeModel("ModeleSentinelle-A"), into: models, report: { _ in })
        let (b, _) = try LocalModels.install(try fakeModel("ModeleSentinelle-B"), into: models, report: { _ in })
        let filter = DiagnosticOnceFilter(capacity: 1)
        try FileManager.default.removeItem(at: models.appendingPathComponent(a.id).appendingPathComponent("local.json"))
        let first = LocalModels.installedReport(in: models, filter: filter, report: report)
        XCTAssertEqual(first.infos.map(\.id), [b.id]); XCTAssertFalse(first.unreadable); XCTAssertTrue(events.isEmpty)
        let infoB = models.appendingPathComponent(b.id).appendingPathComponent("local.json")
        lock(infoB, 0o000)
        let cause = try measured { try Data(contentsOf: infoB) }
        let second = LocalModels.installedReport(in: models, filter: filter, report: report)
        XCTAssertTrue(second.infos.isEmpty); XCTAssertTrue(second.unreadable)
        XCTAssertEqual(events.count, 1, "filtre non consommé par l'absence")
        assertFallback(events.first, "modele_fiche_illisible", cause: cause)
    }

    /// Point 5 : annulations (deux formes) injectées à la frontière du site 4 dans `validate` : même candidat, aucune ligne,
    /// filtre borné non consommé avant un vrai refus.
    func testCancellationAtLinkBoundaryInValidate() throws {
        let folder = try fakeModel()
        let expected = try LocalModels.validate(folder, report: { _ in })
        let filter = DiagnosticOnceFilter(capacity: 1)
        for cancel in [CancellationError() as Error, NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)] {
            LocalModels.fault = { if $0 == "lien" { throw cancel } }
            XCTAssertEqual(try LocalModels.validate(folder, filter: filter, report: report), expected)
        }
        XCTAssertTrue(events.isEmpty)
        LocalModels.fault = { if $0 == "lien" { throw NSError(domain: NSCocoaErrorDomain, code: 257) } }
        XCTAssertEqual(try LocalModels.validate(folder, filter: filter, report: report), expected)
        XCTAssertEqual(events.count, 1, "vrai refus admis après les annulations")
    }

    /// Point 6a : le cache (`specs`) est bien invalidé quand le retrait de la préparation échoue après un succès.
    func testSite7CacheInvalidatedDespiteStagingRemovalRefused() throws {
        let store = ModelStore(root: models)
        XCTAssertTrue(LocalModels.specs(store: store).isEmpty, "cache amorcé vide")
        LocalModels.fault = { if $0 == "preparation_retrait" { throw NSError(domain: NSCocoaErrorDomain, code: 513) } }
        let (info, _) = try LocalModels.install(try fakeModel(), into: models, filter: DiagnosticOnceFilter(), report: report)
        XCTAssertEqual(LocalModels.specs(store: store).map(\.id), [info.id], "même API : cache relu")
        XCTAssertEqual(events.map(\.step.description), ["modele_preparation_non_effacee"])
    }

    /// Point 6b : retour d'un dossier **déplacé** après écriture de la fiche, avec tokenizer normalisé. Ordre tracé :
    /// retrait de la fiche → tokenizer d'origine remis (vérifié au moment de la remise) → remise du dossier.
    func testSites8And9TracedRollbackWithNormalizedTokenizer() throws {
        let tokenizer = Data(#"{"tokenizer_class": "Qwen3_5Tokenizer", "x": 1}"#.utf8)
        func model(_ name: String) throws -> (URL, [String: Data]) {
            let folder = try fakeModel(name)
            try tokenizer.write(to: folder.appendingPathComponent("tokenizer_config.json"))
            return (folder, try snapshot(folder))
        }
        let neighbour = root.appendingPathComponent("voisin.txt")
        try Data("voisin".utf8).write(to: neighbour)
        let initial = NSError(domain: NSCocoaErrorDomain, code: 640)
        func prepared() throws -> URL {
            let staging = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil).first)
            return try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil).first)
        }
        // 1. Retour complet : fiche retirée, tokenizer remis, dossier rendu ; erreur initiale propagée, aucune ligne.
        var (folder, before) = try model("ModeleSentinelle-R1")
        var trace: [String] = []
        LocalModels.fault = { key in
            trace.append(key)
            if key == "apres_fiche" {
                let p = try prepared()
                XCTAssertTrue(FileManager.default.fileExists(atPath: p.appendingPathComponent("local.json").path), "fiche écrite")
                XCTAssertNotEqual(try Data(contentsOf: p.appendingPathComponent("tokenizer_config.json")), tokenizer, "normalisé")
                throw initial
            }
            if key == "retour_dossier" {
                XCTAssertEqual(try Data(contentsOf: try prepared().appendingPathComponent("tokenizer_config.json")), tokenizer,
                               "tokenizer d'origine remis avant la remise du dossier")
            }
        }
        var observed = false
        LocalModels.trace = { key in
            guard key == "retour_tokenizer", let p = try? prepared() else { return }
            observed = true
            XCTAssertFalse(FileManager.default.fileExists(atPath: p.appendingPathComponent("local.json").path), "fiche déjà retirée")
            let current = try? Data(contentsOf: p.appendingPathComponent("tokenizer_config.json"))
            let json = current.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            XCTAssertEqual(json?["tokenizer_class"] as? String, "TokenizersBackend", "tokenizer présent et encore normalisé juste avant sa remise")
            XCTAssertTrue(FileManager.default.fileExists(atPath: p.appendingPathComponent("tokenizer_config.original.json").path),
                          "sauvegarde d'origine encore là")
        }
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)) {
            XCTAssertEqual($0 as NSError, initial)
        }
        XCTAssertTrue(observed, "ordre observé : fiche retirée, puis tokenizer remis, puis dossier remis")
        LocalModels.trace = nil
        XCTAssertEqual(trace.filter { !["lien", "json_decodage"].contains($0) }, ["fiche_ecriture", "apres_fiche", "retour_fiche", "retour_dossier"],
                       "après la validation : ordre d'installation puis de retour")
        XCTAssertEqual(try snapshot(folder), before, "dossier rendu à l'identique (fiche retirée, sauvegarde retirée)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: models.path), [])
        XCTAssertTrue(events.isEmpty)
        // 2. Retrait de la fiche refusé : ligne ; dossier rendu avec la fiche (préexistant), tokenizer d'origine.
        (folder, before) = try model("ModeleSentinelle-R2")
        LocalModels.fault = { key in
            if key == "apres_fiche" { throw initial }
            if key == "retour_fiche" { throw NSError(domain: NSCocoaErrorDomain, code: 513) }
        }
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)) {
            XCTAssertEqual($0 as NSError, initial)
        }
        var after = try snapshot(folder)
        XCTAssertNotNil(after.removeValue(forKey: "local.json"), "fiche restée (retrait refusé)")
        XCTAssertEqual(after, before)
        assertFallback(events.first, "modele_retour_fiche_non_effacee", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513))
        // 3. Remise refusée : `keptAside` avec le chemin exact de la préparation gardée, contenu d'origine sans fiche.
        events = []
        (folder, before) = try model("ModeleSentinelle-R3")
        LocalModels.fault = { key in
            if key == "apres_fiche" { throw initial }
            if key == "retour_dossier" { throw NSError(domain: NSCocoaErrorDomain, code: 513) }
        }
        var thrown: Error?
        XCTAssertThrowsError(try LocalModels.install(folder, into: models, filter: DiagnosticOnceFilter(), report: report)) { thrown = $0 }
        LocalModels.fault = nil
        let stagings = try FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)
        XCTAssertEqual(stagings.count, 1)
        let staging = try XCTUnwrap(stagings.first)
        guard case .keptAside(let path) = thrown as? LocalModels.ImportError else { return XCTFail("keptAside attendu") }
        XCTAssertEqual(URL(fileURLWithPath: path).resolvingSymlinksInPath(), staging.resolvingSymlinksInPath(), "chemin de la préparation gardée")
        XCTAssertEqual(try snapshot(staging.appendingPathComponent(LocalModels.id(for: "ModeleSentinelle-R3"))), before, "gardé tel quel")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(try Data(contentsOf: neighbour), Data("voisin".utf8))
        XCTAssertEqual(events.map(\.step.description), ["modele_retour_dossier"])
    }

    /// Point 7b : nettoyage mixte — un dossier rendu, un autre gardé (fiche puis déplacement refusés, dans cet ordre),
    /// collision jamais écrasée, poursuite vers une autre préparation ; causes mesurées sur des jumeaux.
    func testMixedRecoveryFullEvidence() throws {
        let (staging, ok) = try movedStaging("local-ok")
        let kept = staging.appendingPathComponent("local-garde", isDirectory: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try Data("poids-garde".utf8).write(to: kept.appendingPathComponent("model.safetensors"))
        try Data("tok-garde".utf8).write(to: kept.appendingPathComponent("tokenizer_config.json"))
        try Data("{}".utf8).write(to: kept.appendingPathComponent("local.json"))
        let (_, other) = try movedStaging("local-suite")
        let recovery = root.appendingPathComponent("R", isDirectory: true)
        let taken = recovery.appendingPathComponent("Modèle-récupéré-local-ok", isDirectory: true)
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        try Data("témoin".utf8).write(to: taken.appendingPathComponent("t"))
        // Jumeau : même structure, mêmes droits, ailleurs.
        let twinParent = root.appendingPathComponent("jumeau", isDirectory: true)
        let twin = twinParent.appendingPathComponent("local-garde", isDirectory: true)
        try FileManager.default.createDirectory(at: twin, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: twin.appendingPathComponent("local.json"))
        lock(twin, 0o555)
        let ficheCause = try measured { try FileManager.default.removeItem(at: twin.appendingPathComponent("local.json")) }
        let moveCause = try measured {
            try FileManager.default.moveItem(at: twin, to: recovery.appendingPathComponent("sonde", isDirectory: true)); return nil
        }
        lock(kept, 0o555)
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: recovery, report: report)
        XCTAssertEqual(Set(result.recovered.map(\.lastPathComponent)), ["Modèle-récupéré-local-ok-2", "Modèle-récupéré-local-suite"],
                       "seuls les vrais déplacements, poursuite vers l'autre préparation")
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(try Data(contentsOf: taken.appendingPathComponent("t")), Data("témoin".utf8), "collision intacte")
        XCTAssertEqual(try Data(contentsOf: recovery.appendingPathComponent("Modèle-récupéré-local-ok-2/model.safetensors")), Data("poids".utf8))
        XCTAssertEqual(try Data(contentsOf: recovery.appendingPathComponent("Modèle-récupéré-local-suite/model.safetensors")), Data("poids".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ok.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
        chmod(kept.path, 0o755)
        XCTAssertEqual(try snapshot(kept), ["model.safetensors": Data("poids-garde".utf8), "tokenizer_config.json": Data("tok-garde".utf8),
                                            "local.json": Data("{}".utf8)], "dossier gardé à sa place, intact")
        let keptEvents = events.filter {
            ["modele_recuperation_fiche_non_effacee", "modele_recuperation_deplacement"].contains($0.step.description)
        }
        XCTAssertEqual(keptEvents.map(\.step.description), ["modele_recuperation_fiche_non_effacee", "modele_recuperation_deplacement"])
        guard keptEvents.count == 2 else { return XCTFail("deux lignes attendues") }
        assertFallback(keptEvents[0], "modele_recuperation_fiche_non_effacee", cause: ficheCause)
        assertFallback(keptEvents[1], "modele_recuperation_deplacement", cause: moveCause)
        XCTAssertEqual(events.count, 2, "aucune autre ligne")
    }

    /// Point 7c : la préparation vide disparaît réellement à la frontière (retirée par le crochet), puis le vrai retrait
    /// échoue « introuvable » : silence, même retour, aucun signal, préparation absente.
    func testSite23RealVanishBeforeRemoval() throws {
        let staging = models.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        LocalModels.fault = { if $0 == "preparation_vide_retrait" { try FileManager.default.removeItem(at: staging) } }
        let result = LocalModels.removeLeftoversReport(in: models, report: report)
        XCTAssertEqual(result.recovered, []); XCTAssertFalse(result.incomplete)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertTrue(events.isEmpty)
    }

    /// Revue R2 passage 3 (7b) : poursuite **après** le refus, dans un ordre déterministe : le premier déplacement tenté
    /// est refusé (injection à la frontière), et à ce moment l'autre préparation n'est pas encore rendue ; elle l'est ensuite.
    func testCleanupContinuesAfterRefusalDeterministic() throws {
        let (_, first) = try movedStaging("local-un")
        let (_, second) = try movedStaging("local-deux")
        // La fiche est retirée juste avant chaque déplacement : au crochet, le dossier en cours est celui qui n'en a plus.
        for folder in [first, second] { try Data("{}".utf8).write(to: folder.appendingPathComponent("local.json")) }
        let recovery = root.appendingPathComponent("R", isDirectory: true)
        var refused: [URL] = []
        var recoveredAtRefusal: [String]?
        LocalModels.fault = { key in
            guard key == "recuperation_deplacement", refused.isEmpty else { return }
            recoveredAtRefusal = try FileManager.default.contentsOfDirectory(atPath: recovery.path) // une lecture ratée échoue
            refused = [first, second].filter { !FileManager.default.fileExists(atPath: $0.appendingPathComponent("local.json").path) }
            throw NSError(domain: NSCocoaErrorDomain, code: 513)
        }
        let result = LocalModels.removeLeftoversReport(in: models, recoverTo: recovery, report: report)
        XCTAssertEqual(recoveredAtRefusal, [], "au moment du refus : dossier de récupération créé, lu, et vide")
        guard refused.count == 1 else { return XCTFail("un seul dossier en cours au refus : \(refused)") }
        let other = refused[0] == first ? second : first
        XCTAssertTrue(FileManager.default.fileExists(atPath: refused[0].path), "le dossier refusé reste à sa place")
        XCTAssertEqual(try Data(contentsOf: refused[0].appendingPathComponent("model.safetensors")), Data("poids".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path), "l'autre, traité après le refus, est parti")
        XCTAssertEqual(result.recovered.map(\.lastPathComponent), ["Modèle-récupéré-" + other.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: recovery.appendingPathComponent("Modèle-récupéré-" + other.lastPathComponent + "/model.safetensors")),
                       Data("poids".utf8))
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(events.map(\.step.description), ["modele_recuperation_deplacement"])
        guard events.count == 1 else { return XCTFail("une ligne attendue") }
        assertFallback(events[0], "modele_recuperation_deplacement", cause: .systeme(domain: .test(NSCocoaErrorDomain), code: 513))
    }
}
