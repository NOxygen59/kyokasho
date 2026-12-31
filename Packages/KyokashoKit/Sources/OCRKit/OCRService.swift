// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import ReaderCore

/// Point d'entrée de l'OCR : choisit le moteur, lit le cache, lance un seul OCR à la fois par
/// page/moteur (pas de doublon), enregistre le résultat. Tout se passe hors du fil principal.
public actor OCRService {
    /// Émis uniquement après un `store` réussi. userInfo : documentId, pageIndex, engine.
    /// L'observateur UI doit rejoindre le fil principal et relire le cache, jamais réécrire le résultat.
    public nonisolated static let cacheUpdated = Notification.Name("kyokasho.ocrCacheUpdated")

    /// Moteurs connus. L'app ajoute ceux qui ont besoin d'un modèle (ONNX, IA) avec `register`.
    public nonisolated static var engines: [any OCREngine] { registry.withLock { $0 } }
    private nonisolated static let registry = LockedValue<[any OCREngine]>([PDFTextEngine(), VisionOCREngine()])

    public nonisolated static func register(_ engine: any OCREngine) {
        registry.withLock { list in
            list.removeAll { $0.id == engine.id }
            list.append(engine)
        }
    }

    private let database: AppDatabase
    private var running: [String: Task<OCRPage, Error>] = [:]
    /// AV-16-02 G2 : appelants qui attendent encore chaque lecture en cours. Le dernier qui part (lecteur fermé, page
    /// quittée) arrête la lecture ; une analyse du document qui l'attend aussi la garde en vie.
    private var waiters: [String: Int] = [:]
    /// Tests seulement : appelants en attente de la fin d'une lecture abandonnée, par clé.
    private var waitingOnAbandoned: [String: Int] = [:]
    /// Tests seulement : appelé dans l'acteur, au moment où `beginPageMutation` a fini d'attendre les lectures.
    private var pageMutationBarrierPassed: (@Sendable () -> Void)?
    /// Un changement de pagination interdit les lectures et écritures sur les anciens index.
    private var documentsBeingReplaced: [String: Int] = [:]
    private var documentGeneration: [String: UInt64] = [:]
    /// Relecture appliquée à chaque nouveau résultat avant sa mise en cache (dictionnaire, posée par l'app).
    private var postProcess: (@Sendable (OCRPage) async -> OCRPage)?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// E4 L4 : fabrique du parcours d'une lecture de page (défaut : centre de l'app ; injectable par les tests).
    private let journey: OCRPageJourney.Factory

    public init(database: AppDatabase, postProcess: (@Sendable (OCRPage) async -> OCRPage)? = nil) {
        self.init(database: database, postProcess: postProcess, journey: OCRPageJourney.app)
    }

    init(database: AppDatabase, postProcess: (@Sendable (OCRPage) async -> OCRPage)?, journey: @escaping OCRPageJourney.Factory) {
        self.database = database
        self.postProcess = postProcess
        self.journey = journey
    }

    public nonisolated static func engine(_ id: String) -> (any OCREngine)? {
        engines.first { $0.id == id }
    }

    /// Moteur d'une nouvelle lecture de la page (`OCRSelectionPolicy.engineToRead`), hors d'un lecteur ouvert.
    public nonisolated static func resolve(usesPDFText: Bool, url: URL, pageIndex: Int) -> String {
        OCRSelectionPolicy.engineToRead(pinned: nil, hasTextLayer: usesPDFText && PDFTextEngine.hasTextLayer(url: url, pageIndex: pageIndex),
                                        isInstalled: { engine($0)?.isAvailable == true })
    }

    /// Lecture déjà faite que la règle unique retient, hors d'un lecteur ouvert : celle que la page affiche.
    public func retained(documentId: String, url: URL, pageIndex: Int, usesPDFText: Bool) async -> OCRPage? {
        let hasText = usesPDFText ? await Task.detached { PDFTextEngine.hasTextLayer(url: url, pageIndex: pageIndex) }.value : false
        let found = OCRSelectionPolicy.lookupOrder(pinned: nil, hasTextLayer: hasText)
            .compactMap { cached(documentId: documentId, pageIndex: pageIndex, engine: $0) }
        return OCRSelectionPolicy.retained(among: found, choiceOrder: OCRSelectionPolicy.cacheOrder(pinned: nil, hasTextLayer: hasText))
    }

    /// Lecture de départ d'une analyse : la lecture retenue, sinon une nouvelle. Une correction à la main reste donc le texte de
    /// départ : corriger une autre lecture à côté la ferait passer derrière (relecture R2 de `24dbced1`). Une lecture Apple
    /// Vision non corrigée cède la place au kit s'il est installé.
    public func startingPage(documentId: String, url: URL, pageIndex: Int, usesPDFText: Bool) async throws -> OCRPage {
        let kept = await retained(documentId: documentId, url: url, pageIndex: pageIndex, usesPDFText: usesPDFText)
        if let kept, kept.hasManualEdits || (kept.engine != OCREngineID.vision && !kept.lines.isEmpty) { return kept }
        let engine = await Task.detached { Self.resolve(usesPDFText: usesPDFText, url: url, pageIndex: pageIndex) }.value
        let fresh = try await page(documentId: documentId, url: url, pageIndex: pageIndex, engine: engine)
        return fresh.lines.isEmpty ? kept ?? fresh : fresh
    }

    /// Une lecture OCR de la page, de n'importe quel moteur, contient du texte.
    private func hasReadText(documentId: String, pageIndex: Int) -> Bool {
        [OCREngineID.ndlocr, OCREngineID.ppocr5, OCREngineID.glmocr, OCREngineID.vision].contains {
            cached(documentId: documentId, pageIndex: pageIndex, engine: $0)?.lines.isEmpty == false
        }
    }

    /// Résultat en cache, sans rien calculer.
    public func cached(documentId: String, pageIndex: Int, engine: String) -> OCRPage? {
        guard let record = try? database.ocrResult(documentId: documentId, pageIndex: pageIndex, engine: engine) else { return nil }
        guard let stored = try? decoder.decode(OCRPage.self, from: record.json),
              let page = stored.readable(atAdditionalRotation: additionalRotation(documentId: documentId, pageIndex: pageIndex))
        else { return nil }
        var fixed = OCRTargetLanguage.forDocument(documentId) == .japanese ? JapaneseOCRText.normalize(page) : page
        fixed.lines = fixed.lines.map { $0.downgradingDuplicateBoxes() }
        // Page lue avant que ses corrections mises de côté (cours remplacé) n'y soient remises. Jamais pendant une lecture de
        // cette page : son résultat écraserait la page corrigée, et la réserve serait déjà vidée.
        let reading = "\(documentId)#\(pageIndex)#\(engine)#"
        guard documentsBeingReplaced[documentId] == nil, !running.keys.contains(where: { $0.hasPrefix(reading) }),
              let stashed = StashedCorrections.applied(to: fixed, documentId: documentId, pageIndex: pageIndex) else { return fixed }
        do {
            try database.save(OCRResultRecord(documentId: documentId, pageIndex: pageIndex, engine: engine,
                                              json: encoder.encode(stashed.page), durationMs: stashed.page.durationMs))
            stashed.commit()
            return stashed.page
        } catch {
            DiagnosticCenter.shared.emit(.erreur, .fallback("ocr_corrections_ecriture", zone: .ocr, error: error, ref: nil))
            return fixed // Réserve gardée : nouvel essai à la prochaine lecture du cache.
        }
    }

    public func additionalRotation(documentId: String, pageIndex: Int) -> Int {
        (try? database.pageTransforms(documentId: documentId)[pageIndex]?.rotation) ?? 0
    }

    /// Résultat de la page (cache, sinon calcul + mise en cache).
    ///
    /// E4 L4 (`E4-L4-CONTRAT.md`) : enveloppe du parcours `ocr`, ouvert par le corps après la réutilisation du cache ;
    /// corps appelé une fois, même résultat ou même erreur relancée.
    public func page(documentId: String, url: URL, pageIndex: Int, engine: String, force: Bool = false) async throws -> OCRPage {
        let trace = OCRPageJourney(journey, documentId: documentId)
        do {
            let result = try await performPage(documentId: documentId, url: url, pageIndex: pageIndex, engine: engine,
                                               force: force, trace: trace)
            trace.succeeded(result, force: force)
            return result
        } catch {
            trace.failed(error)
            throw error
        }
    }

    private func performPage(documentId: String, url: URL, pageIndex: Int, engine: String, force: Bool,
                             trace: OCRPageJourney) async throws -> OCRPage {
        try Task.checkCancellation()
        guard documentsBeingReplaced[documentId] == nil else { throw CancellationError() }
        let generation = documentGeneration[documentId, default: 0]
        if !force, let hit = cached(documentId: documentId, pageIndex: pageIndex, engine: engine) { return hit }
        trace.begin() // E4 L4 : travail entrepris (rien sur un cache réutilisé)
        let rotation = additionalRotation(documentId: documentId, pageIndex: pageIndex)
        let key = "\(documentId)#\(pageIndex)#\(engine)#r\(rotation)"
        // Lecture abandonnée (annulée par son dernier appelant) encore en cours : attendre sa fin réelle plutôt que la
        // rejoindre (elle lèverait CancellationError) ou en lancer une seconde en parallèle. Elle reste dans `running`
        // jusqu'à sa fin, donc `beginPageMutation` l'attend toujours (revue T3 Codex, repli D3).
        while let abandoned = running[key], abandoned.isCancelled {
            trace.waitingOnAbandoned() // E4 L4 : jalon au premier tour seulement
            waitingOnAbandoned[key, default: 0] += 1
            _ = await abandoned.result
            let left = (waitingOnAbandoned[key] ?? 1) - 1
            waitingOnAbandoned[key] = left > 0 ? left : nil
            try Task.checkCancellation()
            guard documentsBeingReplaced[documentId] == nil,
                  documentGeneration[documentId, default: 0] == generation else { throw CancellationError() }
            if running[key] == abandoned {
                running[key] = nil
                waiters[key] = nil
            }
        }
        if let existing = running[key] {
            trace.joined() // E4 L4 : lecture en cours rejointe
            let outcome = outcomes[key]
            let result = try await wait(for: existing, key: key)
            guard documentsBeingReplaced[documentId] == nil,
                  documentGeneration[documentId, default: 0] == generation,
                  !Task.isCancelled else { throw CancellationError() }
            // Même page que le créateur, corrections remises comprises ; s'il n'a pas encore écrit, la réserve est intacte.
            return outcome?.page ?? StashedCorrections.applied(to: result, documentId: documentId, pageIndex: pageIndex)?.page ?? result
        }
        guard let implementation = Self.engine(engine) else { throw OCRError.pageUnavailable }
        let process = postProcess
        let japanese = OCRTargetLanguage.forDocument(documentId) == .japanese
        // Relecture dans la même tâche : un second appel pour la même page reçoit le résultat déjà relu.
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()  // Abandonnée avant même de démarrer : aucun moteur lancé.
            var result = try await DiagnosticThreadHook.withContext(documentID: documentId, page: pageIndex) {
                try await implementation.recognize(.pdfPage(url: url, index: pageIndex, additionalRotation: rotation))
            }
            // Plus personne n'attend (G2) : pas de relecture coûteuse pour rien.
            try Task.checkCancellation()
            if japanese {
                result = DiagnosticThreadHook.measure(.ocrNormalize, documentID: documentId, page: pageIndex) {
                    JapaneseOCRText.normalize(result)
                }
            }
            if result.engine != OCREngineID.pdfText, let process {
                result = await process(result)
                try Task.checkCancellation()  // Abandonnée pendant la relecture : pas de résultat (revue finale Codex).
            }
            if japanese {
                result = DiagnosticThreadHook.measure(.ocrNormalize, documentID: documentId, page: pageIndex) {
                    JapaneseOCRText.normalize(result)
                }
            }
            return result
        }
        running[key] = task
        let outcome = Outcome()
        outcomes[key] = outcome
        trace.launched() // E4 L4 : nouvelle lecture lancée
        // Seulement si la clé désigne encore cette lecture (un appelant arrivé après l'abandon a pu la remplacer).
        defer { if running[key] == task { running[key] = nil; waiters[key] = nil; outcomes[key] = nil } }
        let result = try await wait(for: task, key: key)
        // La tâche détachée peut terminer même si son appelant a été annulé pendant PageShift : génération et
        // changement de pages en cours protègent l'écriture.
        guard documentsBeingReplaced[documentId] == nil,
              documentGeneration[documentId, default: 0] == generation,
              // Lecture abandonnée ou déjà supplantée par une plus récente sur la même clé : elle n'écrit pas
              // (elle écraserait le résultat récent). Le seul départ du créateur, lui, ne l'empêche pas.
              !task.isCancelled, running[key] == task else { throw CancellationError() }
        // Une lecture menée à terme est mise en cache même si son créateur est parti (revue T3 Codex) : un coappelant
        // qui l'attendait (analyse du document) l'a reçue, et une lecture abandonnée a déjà levé dans la tâche.
        // Corrections d'un cours remplacé : rapprochées, écrites, puis retirées de la réserve sans suspension.
        let stashed = StashedCorrections.applied(to: result, documentId: documentId, pageIndex: pageIndex)
        let final = stashed?.page ?? result
        // Rien trouvé là où une autre lecture a du texte : pas enregistré, sinon la page vide passerait devant ce texte dans le
        // lecteur, la recherche et l'export, ou écraserait une lecture corrigée (relecture R2 de `2c71f6a0`).
        if final.lines.isEmpty, hasReadText(documentId: documentId, pageIndex: pageIndex) { return final }
        let json = try encoder.encode(final)
        do {
            try database.save(OCRResultRecord(documentId: documentId, pageIndex: pageIndex, engine: engine,
                                              json: json, durationMs: result.durationMs))
        } catch where Task.isCancelled {
            // Créateur parti et écriture refusée (document supprimé entre-temps, revue T1 DeepSeek V4 Pro) :
            // c'est une annulation, pas une erreur à afficher.
            throw CancellationError()
        }
        stashed?.commit()
        outcome.page = final
        guard !Task.isCancelled else { throw CancellationError() }
        return final
    }

    /// Page enregistrée par le créateur d'une lecture, partagée avec ceux qui l'attendent. Lue et écrite sur l'acteur seulement.
    private final class Outcome { var page: OCRPage? }
    private var outcomes: [String: Outcome] = [:]

    /// « Relire avec le kit » sur une page corrigée, une fois la nouvelle lecture enregistrée : les lectures corrigées des autres
    /// moteurs ne passent plus devant elle. Leur texte reste, seule la marque « corrigé à la main » part.
    public func releaseCorrections(documentId: String, pageIndex: Int, keeping engine: String, expectedGeneration: UInt64) throws {
        for other in try database.ocrEngines(documentId: documentId, pageIndex: pageIndex) where other != engine {
            guard var page = cached(documentId: documentId, pageIndex: pageIndex, engine: other), page.hasManualEdits else { continue }
            for index in page.lines.indices { page.lines[index].edited = nil }
            // Date d'origine : l'export prend la lecture la plus récente, qui doit rester celle du kit.
            let read = try database.ocrResult(documentId: documentId, pageIndex: pageIndex, engine: other)?.createdAt ?? Date()
            try store(page, documentId: documentId, pageIndex: pageIndex, expectedGeneration: expectedGeneration, createdAt: read)
        }
    }

    /// Génération des index de pages du document : change à chaque ajout ou suppression de pages (`beginPageMutation`).
    /// À capturer au début d'un travail qui écrira dans le cache, puis à passer à `store(expectedGeneration:)`.
    public func generation(documentId: String) -> UInt64 {
        documentGeneration[documentId, default: 0]
    }

    /// Remplace le résultat en cache (relecture par l'IA, correction à la main).
    /// - Parameters:
    ///   - expectedGeneration: génération capturée au début du travail. Si les pages ont changé depuis, l'index
    ///     `pageIndex` peut désigner une autre page : l'écriture est refusée (`CancellationError`), sans notification
    ///     (étape 2 de la reconstruction de l'OCR ; revue Codex de d87e048, §2). `nil` : refus seulement pendant le
    ///     changement de pages, comme avant.
    public func store(_ page: OCRPage, documentId: String, pageIndex: Int, expectedGeneration: UInt64? = nil, createdAt: Date = Date()) throws {
        guard documentsBeingReplaced[documentId] == nil else { throw CancellationError() }
        if let expectedGeneration, documentGeneration[documentId, default: 0] != expectedGeneration {
            throw CancellationError()
        }
        let normalized = OCRTargetLanguage.forDocument(documentId) == .japanese ? JapaneseOCRText.normalize(page) : page
        // DEC-C3 (10/11/2026) : remise des corrections manuelles mises de côté par un
        // remplacement de document, au moment où le nouveau résultat est enregistré. Rien de
        // tout cela hors d'un remplacement : le dossier de secours est absent, une seule
        // vérification de contenu.
        let stashed = StashedCorrections.applied(to: normalized, documentId: documentId, pageIndex: pageIndex)
        let final = stashed?.page ?? normalized
        try database.save(OCRResultRecord(documentId: documentId, pageIndex: pageIndex, engine: final.engine,
                                          json: try encoder.encode(final), durationMs: final.durationMs, createdAt: createdAt))
        stashed?.commit()
        NotificationCenter.default.post(name: Self.cacheUpdated, object: nil,
                                        userInfo: ["documentId": documentId, "pageIndex": pageIndex, "engine": normalized.engine])
    }

    /// Pages (source) dont le texte OCR contient `query`, avec un extrait autour.
    /// Un seul résultat par page : version corrigée, sinon premier moteur de `engines` qui a du texte pour la page. Le texte
    /// du PDF ne compte que corrigé : PDFKit cherche déjà dans l'original, et ses pages rempliraient la liste en double.
    // FDR-6.2 : décode toutes les pages → index FTS5 (GRDB) rempli à l'enregistrement. Voir § 6 étape 6.
    /// `nonisolated` (recette 1.6.4, point 11) : la recherche ne fait plus la queue derrière les lectures OCR en cours de
    /// l'acteur, qui pouvaient la retarder au point que la carte affichait « Aucun résultat ». Elle ne lit que la base
    /// (sûre entre fils) avec son propre décodeur, et les rotations des pages en une seule requête au lieu d'une par page.
    public nonisolated func search(_ query: String, documentId: String, engines: [String]) -> [(page: Int, context: String)] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let records = try? database.ocrResults(documentId: documentId) else { return [] }
        let japanese = OCRTargetLanguage.forDocument(documentId) == .japanese
        let rotations = ((try? database.pageTransforms(documentId: documentId)) ?? [:]).mapValues(\.rotation)
        let decoder = JSONDecoder()
        var bestByPage: [Int: OCRPage] = [:]
        for record in records {
            // Recherche remplacée, effacée, ou livre fermé : le reste du livre ne se lit plus.
            guard !Task.isCancelled else { return [] }
            guard let rank = engines.firstIndex(of: record.engine),
                  let stored = try? decoder.decode(OCRPage.self, from: record.json),
                  let page = stored.readable(atAdditionalRotation: rotations[record.pageIndex] ?? 0), !page.lines.isEmpty,
                  record.engine != OCREngineID.pdfText || page.hasManualEdits
            else { continue }
            // Version corrigée à la main d'abord, comme à l'écran ; sinon ordre des moteurs.
            if let current = bestByPage[record.pageIndex], let currentRank = engines.firstIndex(of: current.engine),
               current.hasManualEdits == page.hasManualEdits ? currentRank <= rank : current.hasManualEdits { continue }
            bestByPage[record.pageIndex] = japanese ? JapaneseOCRText.normalize(page) : page
        }
        var results: [(Int, String)] = []
        for (pageIndex, page) in bestByPage.sorted(by: { $0.key < $1.key }) {
            let text = page.lines.map(\.text).joined()
            guard let range = text.range(of: needle, options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]) else { continue }
            let start = text.index(range.lowerBound, offsetBy: -15, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 25, limitedBy: text.endIndex) ?? text.endIndex
            results.append((pageIndex, String(text[start..<end])))
        }
        return results
    }

    /// Attend une lecture en cours en comptant l'appelant. Annulé, l'appelant cesse de compter : s'il était le dernier,
    /// la lecture elle-même est annulée (une tâche détachée n'hérite pas de l'annulation de ceux qui l'attendent).
    private func wait(for task: Task<OCRPage, Error>, key: String) async throws -> OCRPage {
        waiters[key, default: 0] += 1
        let result = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.leave(key, task: task) }
        }
        // Fin normale : l'appelant ne compte plus. Annulé, `leave` s'en charge.
        if !Task.isCancelled, running[key] == task, let n = waiters[key] { waiters[key] = max(0, n - 1) }
        return result
    }

    /// Un appelant annulé s'en va ; le dernier annule la lecture. Ignoré si cette clé sert déjà une autre lecture.
    private func leave(_ key: String, task: Task<OCRPage, Error>) {
        guard running[key] == task else { return }
        let n = (waiters[key] ?? 1) - 1
        waiters[key] = max(0, n)
        guard n <= 0 else { return }
        // L'entrée reste dans `running` jusqu'à la fin réelle du moteur : `beginPageMutation` l'attend, et un appelant
        // qui arrive entre-temps attend cette fin dans `page` au lieu de rejoindre une lecture annulée.
        task.cancel()
    }

    /// Tests : appelants comptés et état de la lecture d'une clé interne (`document#page#moteur#rRotation`).
    func lectureState(_ key: String) -> (waiters: Int, running: Bool, abandoned: Bool, waitingOnAbandoned: Int) {
        (waiters[key] ?? 0, running[key] != nil, running[key]?.isCancelled ?? false, waitingOnAbandoned[key] ?? 0)
    }

    /// Tests : crochet synchrone appelé à la sortie de la barrière de `beginPageMutation`.
    func setPageMutationBarrierHook(_ hook: (@Sendable () -> Void)?) { pageMutationBarrierPassed = hook }

    /// Tests : un changement de pages du document a commencé (`beginPageMutation` a déjà capturé les lectures à attendre).
    func isReplacingPages(_ documentId: String) -> Bool { documentsBeingReplaced[documentId] != nil }

    /// Annule les OCR en cours d'un document (page quittée, lecteur fermé).
    public func cancelAll(documentId: String) {
        for (key, task) in running where key.hasPrefix(documentId + "#") { task.cancel() }
    }

    /// Ferme l'entrée puis attend les moteurs déjà démarrés. Un moteur ignorant l'annulation ne
    /// peut plus enregistrer son résultat, car `page` contrôle encore l'état avant l'écriture.
    public func beginPageMutation(documentId: String) async {
        documentsBeingReplaced[documentId, default: 0] += 1
        documentGeneration[documentId, default: 0] &+= 1
        let tasks = running.filter { $0.key.hasPrefix(documentId + "#") }.map(\.value)
        tasks.forEach { $0.cancel() }
        for task in tasks { _ = await task.result }
        pageMutationBarrierPassed?()
    }

    /// Rouvre l'entrée. La génération change aussi ici : une génération lue **pendant** le changement (l'acteur est
    /// réentrant pendant l'attente des moteurs dans `beginPageMutation`) ne doit pas rester valable après lui
    /// (relecture indépendante de e438892, B1).
    public func endPageMutation(documentId: String) {
        guard let count = documentsBeingReplaced[documentId] else { return }
        documentGeneration[documentId, default: 0] &+= 1
        if count == 1 { documentsBeingReplaced[documentId] = nil }
        else { documentsBeingReplaced[documentId] = count - 1 }
    }
}

/// Valeur protégée par un verrou (registre de moteurs partagé entre fils).
final class LockedValue<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func withLock<R>(_ body: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return body(&value) }
}
