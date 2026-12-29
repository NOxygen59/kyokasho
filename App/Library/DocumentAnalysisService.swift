// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI
import UIKit

/// « Analyser le document entier » : 1) OCR habituel de chaque page, 2) lecture de chaque page par le kit choisi
/// (`ReadingKit`), puis GLM-OCR à côté de l'ancien OvisOCR2 (un modèle à la fois pour la mémoire), 3) vote ligne par ligne → fiabilité et choix conseillés. Rapport : `Analysis/<id>.json` ; lectures
/// brutes : `Analysis/<id>/<lecteur>-<page>.md` (une analyse arrêtée reprend là où elle s'était arrêtée).
/// Lourd par choix : l'écran reste allumé, l'app doit rester ouverte.
@MainActor
final class DocumentAnalysisService: ObservableObject {
    static let shared = DocumentAnalysisService()

    struct Progress: Equatable {
        var documentId: String
        var phase: String
        var done: Int
        var total: Int
        var phaseStarted: Date
        var cancelling = false
        /// L'analyse, qui lit aussi les pages manquantes : la lecture automatique lui laisse le livre. Traduire, corriger ou
        /// relancer une boucle n'en lit aucune : elle attend, puis reprend.
        var readsBook = false
    }

    @Published private(set) var progress: Progress? {
        didSet {
            // Analyse, traduction ou relance finie : les pages en boucle, donc la fiabilité, suivent les nouveaux textes.
            if progress == nil, let id = oldValue?.documentId { Task { await refreshLoops(id) } }
        }
    }
    /// Change à chaque enregistrement d'un rapport (les vues relisent `report(for:)`).
    @Published private(set) var revision = 0
    @Published private(set) var lastError: String? { didSet { errorDocumentId = nil } }
    /// Livre concerné par `lastError` quand elle n'a de sens que pour lui (`setError`) : jamais montrée sur un autre.
    private(set) var errorDocumentId: String?
    /// Cache de lecture, **pas** publié : `report(for:)` peut être appelé pendant l'affichage.
    private var cache: [String: DocumentAnalysis] = [:]
    private var task: Task<Void, Never>?
    /// Document traité par `task` (analyse, corrections OvisOCR2 ou traduction). Toutes les créations de
    /// tâche se font derrière un garde `progress == nil`, donc une seule tâche vit à la fois et cette valeur
    /// désigne sans ambiguïté « la tâche en cours » ; le `defer` de chaque tâche remet les deux à `nil`.
    private var taskDocumentId: String?
    @Published private(set) var correctionsDone: Int?

    nonisolated static var folder: URL {
        DocumentAITextStore.folder
    }
    nonisolated static func rawURL(_ id: String, _ reader: String, _ page: Int) -> URL {
        DocumentAITextStore.url(documentId: id, reader: reader, page: page)
    }

    func report(for id: String) -> DocumentAnalysis? {
        if let r = cache[id] { return r }
        let url = Self.folder.appendingPathComponent("\(id).json")
        guard let data = try? Data(contentsOf: url), let r = try? JSONDecoder().decode(DocumentAnalysis.self, from: data) else { return nil }
        cache[id] = r
        return r
    }

    /// Faux : écriture refusée, déjà dite à l'écran. La version en mémoire reste la bonne (elle suit les textes) et part
    /// avec le prochain enregistrement.
    @discardableResult
    private func save(_ r: DocumentAnalysis) -> Bool {
        cache[r.documentId] = r
        defer { revision += 1 }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(r).write(to: Self.folder.appendingPathComponent("\(r.documentId).json"), options: .atomic)
        } catch {
            Diagnostics.failure("analyse_rapport_ecriture", zone: .analyse, error: error, documentId: r.documentId)
            setError(String(localized: "Le rapport d'analyse n'a pas pu être enregistré."), for: r.documentId)
            return false
        }
        return true
    }

    private func setError(_ message: String, for documentId: String) {
        lastError = message
        errorDocumentId = documentId
    }

    /// Relit le rapport enregistré, le modifie et le réenregistre (jamais une copie périmée).
    func setCorrectionError(_ message: String?) { lastError = message }

    /// Commence le rapport d'un livre jamais analysé. Faux : écriture refusée, ou rapport présent mais illisible, jamais remplacé.
    private func ensureReport(_ id: String) -> Bool {
        if report(for: id) != nil { return true }
        do {
            let data = try Data(contentsOf: Self.folder.appendingPathComponent("\(id).json"))
            _ = try JSONDecoder().decode(DocumentAnalysis.self, from: data)
            return true
        } catch where DiagnosticFileError.isMissing(error) {
            return save(DocumentAnalysis(documentId: id))
        } catch {
            Diagnostics.failure("analyse_rapport_lecture", zone: .analyse, error: error, documentId: id)
            setError(String(localized: "Le rapport d'analyse de ce livre est illisible : rien n'a été changé."), for: id)
            return false
        }
    }

    /// `creating` : le rapport d'un livre jamais analysé est commencé, sans aucune page votée. Faux : rien n'est enregistré.
    @discardableResult
    func update(_ id: String, creating: Bool = false, _ change: (inout DocumentAnalysis) -> Void) -> Bool {
        if creating, !ensureReport(id) { return false }
        guard var r = report(for: id) else { return false }
        change(&r)
        return save(r)
    }

    /// Numéro de la dernière recherche de boucles : une recherche plus récente, des pages déplacées ou l'oubli du livre
    /// périment celles d'avant, qui ne publient plus rien.
    private(set) var loopSearches: [String: Int] = [:]
    func beginLoopSearch(_ id: String) -> Int {
        loopSearches[id, default: 0] += 1
        return loopSearches[id] ?? 0
    }

    /// Le protocole PageShift installe un rapport final sur disque : oublier uniquement son cache.
    func reloadAfterPageShift(_ id: String) {
        cache[id] = nil
        forgetLoopOutcomes(id)
        _ = beginLoopSearch(id)
        revision += 1
    }

    /// Une nouvelle lecture brute rend le vote précédent de cette page périmé.
    func invalidatePage(_ source: Int, documentId: String) {
        update(documentId) { $0.pages[source] = nil }
    }

    /// Les votes reposent sur les résultats OCR : vider ce cache rend tous les votes précédents périmés.
    /// Les lectures OvisOCR2 et les traductions restent enregistrées.
    func invalidateReports(for documentIds: [String]) {
        correctionsDone = nil
        for id in documentIds where report(for: id) != nil {
            update(id) { $0.pages.removeAll() }
        }
    }

    func forget(_ id: String) {
        cache[id] = nil
        forgetLoopOutcomes(id)
        _ = beginLoopSearch(id)
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("\(id).json"))
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(id, isDirectory: true))
        revision += 1
    }

    /// Modèles qui liront le document en plus de l'OCR habituel. `ovisocr2` : le kit choisi, quel qu'il soit.
    static var readers: [String] {
        // Un nouveau kit se suffit : pas de GLM-OCR à côté.
        switch ReadingKit.current {
        case .auto, .fast: return [ModelSpec.ovisocr2.id]
        case .ovis2, nil: return voters
        }
    }

    /// Lecteurs dont les lectures gardées comptent au vote, même s'ils ne sont pas relancés.
    private static var voters: [String] {
        var list: [String] = []
        if ReadingKit.current != nil { list.append(ModelSpec.ovisocr2.id) }
        if GLMOCREngine().isAvailable { list.append(OCREngineID.glmocr) }
        return list
    }

    /// Relance choisie (#41) : modèles, plage de pages, relecture des pages déjà lues. `nil` : tout, sans relire.
    struct Options: Equatable {
        var readers: [String]
        var pages: ClosedRange<Int>
        var reread = false
    }

    func start(_ document: LibraryDocument, model: AppModel, options: Options? = nil) {
        guard document.capabilities.study else { return }
        guard progress == nil, !PageShift.isBusy(document.id), !LibraryBackupService.inProgress else { return }
        lastError = nil
        let id = document.id
        guard ensureReport(id) else { return }
        let url = model.storage.url(for: id)
        let usesPDFText = model.settings(for: document).usesPDFText
        let service = model.ocr
        let dictionary = model.dictionary
        let all = 0...max(0, document.pageCount - 1)
        let range = options.map { $0.pages.clamped(to: all) } ?? all
        // La page ouverte et la suite d'abord, le début du livre après : ce qu'il lit est prêt en premier.
        let first = range.contains(document.lastPageIndex) ? document.lastPageIndex : range.lowerBound
        let pages = document.pageCount > 0 ? Array(first...range.upperBound) + Array(range.lowerBound..<first) : []
        // Ordre de `readers` gardé (le plus lourd en dernier), filtré par le choix.
        let readers = Self.readers.filter { options?.readers.contains($0) ?? true }
        let reread = options?.reread ?? false
        let ovis = ModelSpec.ovisocr2.id
        // Choix figé au départ : un réglage ou un modèle qui change en route ne change pas de lecteur en plein livre.
        let kit = ReadingKit.current, voters = Self.voters
        update(id) {
            $0.engines = Array(Set($0.engines + readers)).sorted { a, b in
                (Self.readers.firstIndex(of: a) ?? 99) < (Self.readers.firstIndex(of: b) ?? 99)
            }
            $0.recordRun(.init(date: Date(), engines: readers.map { $0 == ovis ? Self.reader(kit ?? .ovis2) : $0 }, firstPage: range.lowerBound, lastPage: range.upperBound,
                               reread: reread))
        }
        progress = Progress(documentId: id, phase: String(localized: "Lecture OCR"), done: 0, total: pages.count, phaseStarted: Date(), readsBook: true)
        UIApplication.shared.isIdleTimerDisabled = true
        Diagnostics.log("analyse doc \(Diagnostics.ref(document.id)) : pages \(range.lowerBound + 1)–\(range.upperBound + 1), lecteurs \(readers)\(reread ? ", relecture" : "")", "analyse")

        // Toute tâche créée est marquée de son document avant la création : c'est la clé qui borne
        // l'attente de `cancelAndFinish` au bon document (revue DeepSeek constat n°1).
        taskDocumentId = id
        task = Task { [weak self] in
            let cpuID = ActivityCenter.shared.beginDiagnostic(.analysis, progress: .init(total: document.pageCount, stage: .ocr))
            defer { ActivityCenter.shared.endDiagnostic(cpuID) }
            defer {
                // Une longue traduction en cours garde l'écran allumé.
                UIApplication.shared.isIdleTimerDisabled = TextTranslator.shared.busy
                self?.progress = nil
                // Tâche finie (normalement ou annulée) : plus rien à attendre ensuite.
                self?.task = nil
                self?.taskDocumentId = nil
            }
            // 1. OCR habituel (en cache le plus souvent).
            var base: [Int: OCRPage] = [:]
            var errors: [Int: String] = [:]
            for (rank, p) in pages.enumerated() {
                guard !Task.isCancelled, let self else { return }
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: p, total: document.pageCount, stage: .ocr))
                do { base[p] = try await service.startingPage(documentId: id, url: url, pageIndex: p, usesPDFText: usesPDFText) }
                catch { errors[p] = String(localized: "OCR : \(error.localizedDescription)") }
                self.step(done: rank + 1)
            }
            // 2. Chaque modèle lit toutes les pages, l'un après l'autre (un seul modèle en mémoire).
            for reader in readers {
                guard let self, !Task.isCancelled else { return }
                if reader == ovis, let kit, kit != .ovis2 {
                    // Toutes les pages, même celles que l'OCR habituel n'a pas pu lire.
                    let failed = await self.readWithKit(kit, pages, of: document, url: url, reread: reread, service: service, cpuID: cpuID)
                    errors.merge(failed) { $1 }
                    continue
                }
                self.phase(reader == ovis ? String(localized: "Lecture IA") : String(localized: "Lecture \(Self.name(reader))"), total: pages.count)
                for (rank, p) in pages.enumerated() {
                    guard !Task.isCancelled else { break }
                    ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: p, total: document.pageCount, stage: .aiReading))
                    let file = Self.rawURL(id, reader, p)
                    // Texte intégré au PDF : seul OvisOCR2 lit quand même la page, pour le texte des images (#41).
                    let wanted = base[p].map { $0.engine != OCREngineID.pdfText || reader == ovis } ?? false
                    if let b = base[p], wanted, reread || !FileManager.default.fileExists(atPath: file.path) {
                        do {
                            let budget = Self.tokenBudget(b)
                            let text = try await Diagnostics.measure("\(reader) p. \(p) (≤ \(budget) jetons)", "analyse") {
                                try await Self.read(reader, url: url, page: p, maxTokens: budget, service: service, documentId: id,
                                                    replacing: FileManager.default.fileExists(atPath: file.path))
                            }
                            // BUG-001 : arrêtée, la génération rend le texte déjà produit sans lever d'erreur. Ce
                            // texte partiel n'est jamais gardé : le fichier ferait passer la page pour lue.
                            guard !Task.isCancelled else { break }
                            try ActivityCenter.shared.measure(activity: cpuID) {
                                try DocumentAITextStore.write(text, documentId: id, reader: reader, page: p)
                            }
                        } catch {
                            guard !Task.isCancelled else { break }
                            Diagnostics.failure("lecture_ia_page", zone: .analyse, error: error, documentId: id)
                            errors[p] = "\(Self.name(reader)) : \(error.localizedDescription)"
                        }
                    }
                    self.step(done: rank + 1)
                }
                await Self.unload(reader)
            }
            // 3. Vote (calcul lourd : hors du fil principal).
            guard let self, !Task.isCancelled else { return }
            self.phase(String(localized: "Vote"), total: pages.count)
            for (rank, p) in pages.enumerated() {
                guard !Task.isCancelled else { return }
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: p, total: document.pageCount, stage: .voting))
                await self.vote(p, documentId: id, base: base[p], error: errors[p], dictionary: dictionary, voters: voters)
                self.step(done: rank + 1)
            }
            if let r = self.report(for: id) {
                Diagnostics.log("analyse finie : fiabilité \(Int(r.reliability * 100)) %, \(r.openDisagreements) désaccord(s), \(r.errorPages) page(s) en erreur", "analyse")
            }
        }
    }

    /// Compare les lectures d'une page et range le résultat dans le rapport ; désaccords déjà réglés gardés.
    private func vote(_ p: Int, documentId id: String, base: OCRPage?, error: String?, dictionary: DictionaryModel, voters: [String]) async {
        let ovis = ModelSpec.ovisocr2.id
        var page: DocumentAnalysis.Page
        if let b = base, b.engine != OCREngineID.pdfText {
            // Toutes les lectures gardées comptent, même d'un modèle non relancé cette fois.
            let readings = voters.reduce(into: [String: String]()) { r, reader in
                r[reader] = DocumentAITextStore.read(documentId: id, reader: reader, page: p)
            }
            page = await Task.detached {
                // OvisOCR2 conseillé d'abord (#41), surtout utile sur les scans.
                await DocumentAnalysis.vote(source: p, base: b, readings: readings, preferred: ovis) { candidates in
                    await DocumentAnalysisService.preferred(candidates, dictionary: dictionary)
                }
            }.value
        } else {
            page = .init(source: p, baseEngine: base?.engine ?? "")
        }
        page.error = error
        // PDF à texte intégré : ce qu'Ovis voit en plus (images d'illustration).
        var extra: [String]?
        if let b = base, b.engine == OCREngineID.pdfText,
           let reading = DocumentAITextStore.read(documentId: id, reader: ovis, page: p) {
            extra = DocumentAnalysis.textOutsideBase(b.text, reading: reading)
        }
        update(id) { report in
            if let extra {
                var map = report.imageText ?? [:]
                map[p] = extra.isEmpty ? nil : extra
                report.imageText = map
            }
            // Désaccords déjà réglés (appliqués ou « garder tel quel ») : ils le restent.
            let settled = Set(report.pages[p]?.disagreements.filter(\.settled).map(\.line) ?? [])
            for i in page.disagreements.indices where settled.contains(page.disagreements[i].line) {
                page.disagreements[i].settled = true
            }
            report.pages[p] = page
            report.date = Date()
        }
    }

    /// Ce qu'est devenue une page relancée (AV-BOUCLES-02).
    enum LoopOutcome: Equatable {
        case fixed
        /// Nouveau texte refusé (boucle, vide ou coupé) : l'ancien est gardé.
        case stillLooping
        /// Page relue, donc anciennes traductions (ces langues) effacées, mais au moins une n'a pas pu être refaite.
        case needsTranslation(Set<String>)
        case failed(String)
    }

    /// Le bilan compte en numéros de page : pages déplacées ou livre effacé, il ne veut plus rien dire.
    private func forgetLoopOutcomes(_ id: String) {
        if loopOutcomes?.documentId == id { loopOutcomes = nil }
    }

    private static func loops(_ text: String?) -> Bool { text.map { RepetitionDetector.find(in: $0) != nil } ?? false }

    /// Dernière relance d'un document, gardée fenêtre fermée.
    @Published private(set) var loopOutcomes: (documentId: String, pages: [Int: LoopOutcome])?

    /// Relance les pages en boucle données (PLAN-OVIS-BOUCLES-001, AV-BOUCLES-02) : le kit sur les lectures en boucle,
    /// vote de ces pages, puis le traducteur sur les traductions. Un nouveau texte ne remplace l'ancien que s'il est bon
    /// (`DocumentAITextStore.replaceLoop`) ; arrêtée, chaque fichier est l'ancien ou le nouveau, jamais un texte coupé.
    func retryLoops(_ loops: [RepetitionDetector.PageLoop], in document: LibraryDocument, model: AppModel) {
        guard document.capabilities.study, !loops.isEmpty else { return }
        guard progress == nil, !PageShift.isBusy(document.id), !LibraryBackupService.inProgress else { return }
        lastError = nil
        let id = document.id, ovis = ModelSpec.ovisocr2.id
        let pages = loops.filter { $0.sources.contains { $0.reader == ovis } }.map(\.page).sorted()
        let looping = Dictionary(loops.map { ($0.page, Set($0.sources.map(\.reader)).subtracting([ovis])) }, uniquingKeysWith: { $0.union($1) })
        // Relire efface les traductions de la page : jamais sans pouvoir les refaire.
        let kit = ReadingKit.current ?? .ovis2, translator = PageTranslator.current
        if translator == nil,
           looping.values.contains(where: { !$0.isEmpty }) || pages.contains(where: { !DocumentAITextStore.translations(documentId: id, page: $0).isEmpty }) {
            setError(String(localized: "Installe un traducteur : ces pages ont des traductions à refaire."), for: id)
            return
        }
        let url = model.storage.url(for: id), usesPDFText = model.settings(for: document).usesPDFText
        let service = model.ocr, dictionary = model.dictionary
        let journey = DiagnosticJourney(.analyse, "boucles_relance", ref: DiagnosticCenter.shared.ref(id))
        loopOutcomes = (id, [:])
        progress = Progress(documentId: id, phase: String(localized: "Lecture IA"), done: 0, total: pages.count, phaseStarted: Date())
        UIApplication.shared.isIdleTimerDisabled = true
        taskDocumentId = id
        task = Task { [weak self] in
            let cpuID = ActivityCenter.shared.beginDiagnostic(.analysis, progress: .init(total: document.pageCount, stage: .aiReading))
            var outcomes: [Int: LoopOutcome] = [:] { didSet { self?.loopOutcomes = (id, outcomes) } }
            var failures = 0
            // Une panne reste dite, même si l'autre langue de la page réussit ou boucle ensuite.
            func note(_ page: Int, _ outcome: LoopOutcome) {
                if case .failed = outcomes[page] { return }
                outcomes[page] = outcome
            }
            func fail(_ page: Int, _ error: Error, reread: Set<String>? = nil) {
                // Texte coupé par la limite de longueur : refusé comme une boucle, ce n'est pas une panne.
                if error is TruncatedOutput { note(page, reread.map(LoopOutcome.needsTranslation) ?? .stillLooping); return }
                failures += 1
                Diagnostics.failure("boucles_relance_page", zone: .analyse, error: error, documentId: id)
                outcomes[page] = reread.map(LoopOutcome.needsTranslation) ?? .failed(error.localizedDescription)
            }
            defer {
                ActivityCenter.shared.endDiagnostic(cpuID)
                UIApplication.shared.isIdleTimerDisabled = TextTranslator.shared.busy
                let counts = [DiagnosticCount("demandees", loops.count), DiagnosticCount("corrigees", outcomes.values.filter { $0 == .fixed }.count),
                              DiagnosticCount("en_boucle", outcomes.values.filter { $0 == .stillLooping }.count), DiagnosticCount("erreurs", failures)]
                if Task.isCancelled { _ = journey.cancel("boucles_relance", counts: counts) }
                else if failures > 0 { _ = journey.fail("boucles_relance", cause: .inconnue, counts: counts) }
                else { _ = journey.succeed("boucles_relance", counts: counts) }
                if !outcomes.isEmpty {
                    let fixed = outcomes.values.filter { $0 == .fixed }.count
                    self?.update(id) { $0.recordLoops(.init(date: Date(), kind: .retry, pages: outcomes.count, fixed: fixed)) }
                }
                self?.revision += 1
                self?.progress = nil
                self?.task = nil
                self?.taskDocumentId = nil
            }
            // 1. Lectures : `reread` retient les langues que la page avait avant que sa nouvelle lecture les efface.
            var base: [Int: OCRPage] = [:], reread: [Int: Set<String>] = [:]
            for (k, p) in pages.enumerated() {
                guard !Task.isCancelled else { break }
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: p, total: document.pageCount, stage: .aiReading))
                do {
                    // La liste peut dater : ne relire que ce qui boucle encore, et que l'utilisateur n'a pas corrigé (DEC-04).
                    let old = try DocumentAITextStore.rawRead(documentId: id, reader: ovis, page: p)
                    guard Self.loops(old), !DocumentAITextStore.hasCorrection(documentId: id, page: p) else {
                        self?.step(done: k + 1)
                        continue
                    }
                    let ocr = try await service.startingPage(documentId: id, url: url, pageIndex: p, usesPDFText: usesPDFText)
                    guard !Task.isCancelled else { break }
                    // Deux fois la longueur habituelle : une page vraiment longue ne doit pas passer pour coupée.
                    let text = try await Self.read(ovis, url: url, page: p, maxTokens: min(4096, Self.tokenBudget(ocr) * 2),
                                                   service: service, documentId: id, kit: kit, antiLoop: true)
                    guard !Task.isCancelled else { break }
                    let languages = DocumentAITextStore.translations(documentId: id, page: p)
                    // Corrigée à la main ou relue ailleurs entre-temps : ce texte-là passe avant le nôtre.
                    if try DocumentAITextStore.hasCorrection(documentId: id, page: p)
                        || DocumentAITextStore.rawRead(documentId: id, reader: ovis, page: p) != old {
                        // Rien à écrire ni à dire : la liste est refaite à la fin.
                    } else if try DocumentAITextStore.replaceLoop(text, documentId: id, reader: ovis, page: p) {
                        base[p] = ocr
                        reread[p] = languages
                        outcomes[p] = languages.isEmpty ? .fixed : .needsTranslation(languages)
                    } else {
                        outcomes[p] = .stillLooping
                    }
                } catch {
                    guard !Task.isCancelled else { break }
                    fail(p, error)
                }
                self?.step(done: k + 1)
            }
            if !pages.isEmpty { await Self.unload(ovis) }
            // 2. Vote des pages relues, même après un arrêt : l'ancien vote jugeait l'ancienne lecture. Livre jamais analysé :
            // aucun vote à refaire, et un rapport d'une seule page passerait pour l'analyse du livre. Son rapport peut exister
            // sans vote (résultat des boucles, ou votes effacés) : seuls les votes comptent (revue Codex, passage 2, B1).
            for p in reread.keys.sorted() where self?.report(for: id)?.pages.isEmpty == false {
                await self?.vote(p, documentId: id, base: base[p], error: nil, dictionary: dictionary, voters: Self.voters)
            }
            // 3. Traductions. Une page à la lecture refusée garde aussi les siennes.
            let todo = LoopRetry.translations(looping: looping, reread: reread, kept: Set(pages).subtracting(reread.keys))
            guard !Task.isCancelled, !todo.isEmpty else { return }
            self?.phase(String(localized: "Traduction"), total: todo.count)
            var missing: Set<Int> = [], written = Set(reread.keys)
            for (k, item) in todo.enumerated() {
                guard !Task.isCancelled, let language = TranslationLanguage(rawValue: item.language) else { break }
                let p = item.page, wasReread = reread[p] != nil
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: p, total: document.pageCount, stage: .translation))
                do {
                    // Même garde que pour la lecture : seulement une traduction qui boucle encore, ou celle que la relecture a effacée.
                    let old = try DocumentAITextStore.rawRead(documentId: id, reader: item.language, page: p)
                    var refused = false
                    if wasReread ? old != nil : !Self.loops(old) {
                        // Refaite ou supprimée ailleurs depuis la recherche.
                    } else if let source = try DocumentAITextStore.sourceForTranslation(documentId: id, page: p) {
                        guard let translator else { throw OCRError.modelMissing(ModelSpec.hymt3.title) }
                        let text = try await translator.translate(markdown: source, into: language,
                                                                  glossary: DomainLexicon.shared.glossary(for: document, into: language), antiLoop: true)
                        guard !Task.isCancelled else { break }
                        // Texte japonais changé pendant la traduction (elle ne lui correspond plus), ou traduction refaite ailleurs.
                        let current = try DocumentAITextStore.sourceForTranslation(documentId: id, page: p) == source
                            && DocumentAITextStore.rawRead(documentId: id, reader: item.language, page: p) == old
                        refused = try !current || !DocumentAITextStore.replaceLoop(text, documentId: id, reader: item.language, page: p)
                        if !refused { written.insert(p) }
                    } else {
                        refused = true
                    }
                    if refused {
                        missing.insert(p)
                        note(p, reread[p].map(LoopOutcome.needsTranslation) ?? .stillLooping)
                    }
                } catch {
                    guard !Task.isCancelled else { break }
                    missing.insert(p)
                    fail(p, error, reread: reread[p])
                }
                // Dernière langue de la page : corrigée si toutes ont réussi, et si quelque chose a bien été refait.
                if written.contains(p), !missing.contains(p), !todo[(k + 1)...].contains(where: { $0.page == p }) { outcomes[p] = .fixed }
                self?.step(done: k + 1)
            }
            await translator?.unload()
        }
    }

    /// Traduit (traducteur choisi, hors ligne) dans `language` toutes les pages déjà lues par l'IA et pas encore
    /// traduites dans cette langue ; même écran de progression que l'analyse (reprise possible).
    func translateAll(_ document: LibraryDocument, into language: TranslationLanguage = .french) {
        guard progress == nil, let translator = PageTranslator.current else { return }
        guard !PageShift.isBusy(document.id), !LibraryBackupService.inProgress else {
            setError(String(localized: "Une sauvegarde ou une modification des pages est en cours : réessaie après sa fin."), for: document.id)
            return
        }
        let id = document.id
        let pages = (0..<document.pageCount).filter {
            FileManager.default.fileExists(atPath: Self.rawURL(id, ModelSpec.ovisocr2.id, $0).path)
                && !FileManager.default.fileExists(atPath: Self.rawURL(id, language.rawValue, $0).path)
        }
        guard !pages.isEmpty else { return }
        lastError = nil
        progress = Progress(documentId: id, phase: String(localized: "Traduction"), done: 0, total: pages.count, phaseStarted: Date())
        UIApplication.shared.isIdleTimerDisabled = true
        // Toute tâche créée est marquée de son document avant la création : c'est la clé qui borne
        // l'attente de `cancelAndFinish` au bon document (revue DeepSeek constat n°1).
        taskDocumentId = id
        task = Task { [weak self] in
            let cpuID = ActivityCenter.shared.beginDiagnostic(.analysis, progress: .init(total: document.pageCount, stage: .translation))
            defer { ActivityCenter.shared.endDiagnostic(cpuID) }
            defer {
                UIApplication.shared.isIdleTimerDisabled = TextTranslator.shared.busy
                self?.progress = nil
                // Tâche finie (normalement ou annulée) : plus rien à attendre ensuite.
                self?.task = nil
                self?.taskDocumentId = nil
            }
            for (k, p) in pages.enumerated() {
                guard !Task.isCancelled else { break }
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: p, total: document.pageCount, stage: .translation))
                guard let md = DocumentAITextStore.read(documentId: id, reader: ModelSpec.ovisocr2.id, page: p) else { continue }
                do {
                    let glossary = DomainLexicon.shared.glossary(for: document, into: language)
                    let translated = try await Diagnostics.measure("traduction (\(language.rawValue)) p. \(p)", "traduction") {
                        try await translator.translate(markdown: md, into: language, glossary: glossary)
                    }
                    // BUG-001 : traduction arrêtée = texte partiel, jamais gardé (la page serait comptée traduite).
                    guard !Task.isCancelled else { break }
                    try ActivityCenter.shared.measure(activity: cpuID) {
                        try DocumentAITextStore.writeTranslation(translated, of: md, documentId: id, language: language.rawValue, page: p)
                    }
                } catch {
                    // Arrêtée : la page n'est ni gardée ni en erreur.
                    guard !Task.isCancelled else { break }
                    Diagnostics.failure("traduction_page", zone: .traduction, error: error, documentId: id)
                    self?.lastError = String(localized: "Traduction page \(p + 1) : \(error.localizedDescription)")
                }
                self?.step(done: k + 1)
            }
            await translator.unload()
        }
    }

    /// Pages traduites / pages mises en page par OvisOCR2.
    static func translationCount(_ document: LibraryDocument, in language: TranslationLanguage = .french) -> (done: Int, total: Int) {
        let laid = (0..<document.pageCount).filter { FileManager.default.fileExists(atPath: rawURL(document.id, ModelSpec.ovisocr2.id, $0).path) }
        return (laid.filter { FileManager.default.fileExists(atPath: rawURL(document.id, language.rawValue, $0).path) }.count, laid.count)
    }

    /// Arrête après la lecture en cours (le modèle n'est libéré qu'une fois la lecture vraiment finie).
    func cancel() {
        guard let task else { return }
        progress?.cancelling = true
        task.cancel()
        Task {
            await task.value
            for reader in [ModelSpec.ovisocr2.id, OCREngineID.glmocr] { await Self.unload(reader) }
            for model in PageTranslator.models { await PageTranslator(model: model).unload() }
        }
    }

    /// Suppression d'un document (revue R2, P2 n°3) : arrête la tâche (analyse ou traduction) **si elle porte
    /// sur lui**, sans rien faire pour les autres documents. Appelé avant l'effacement de ses fichiers.
    func cancel(documentId: String) {
        guard progress?.documentId == documentId else { return }
        cancel()
    }

    /// Même arrêt, puis attente de la fin de la tâche **qui porte sur ce document** : l'appelant peut
    /// ensuite `forget` sans qu'une dernière écriture (une lecture qui se termine entre-temps) recrée
    /// `Analysis/<id>.json` ni `Analysis/<id>/`.
    ///
    /// L'attente est bornée au document effacé (`taskDocumentId`), jamais à la dernière tâche créée
    /// (revue DeepSeek constat n°1) : supprimer A pendant l'analyse d'un document B ne doit ni arrêter
    /// ni attendre l'analyse de B, sinon `forget(A)` est repoussé de toute la durée de l'analyse de B
    /// (des dizaines de minutes, jamais si l'app est quittée avant). Le `defer` de la tâche a déjà
    /// remis `task` et `taskDocumentId` à `nil` quand l'attente se termine.
    func cancelAndFinish(documentId: String) async {
        guard taskDocumentId == documentId, let task else { return }
        cancel(documentId: documentId)
        await task.value
    }

    func step(done: Int) { progress?.done = done }

    func phase(_ name: String, total: Int) {
        progress?.phase = name
        progress?.done = 0
        progress?.total = total
        progress?.phaseStarted = Date()
    }

    nonisolated static func name(_ engine: String) -> String {
        switch engine {
        case ModelSpec.ovisocr2.id: return String(localized: "Lecture IA")
        case OCREngineID.glmocr: return "GLM-OCR"
        case ModelSpec.ovisocr3.id: return "OvisOCR3"
        case RetiredModel.id: return String(localized: "Ancienne IA")  // modèle retiré de l'app
        case exchangeReader: return "OvisOCR3 + PaddleOCR-VL"
        case "ocr": return "OCR"
        default: return OCREngineID.displayName(engine)
        }
    }

    /// Lecture d'une page par un modèle → texte (Markdown pour un kit, lignes pour GLM-OCR).
    /// Longueur maximale d'une lecture : ≈ deux fois le texte que l'OCR a trouvé (Markdown compris). Évite qu'un
    /// modèle qui boucle remplisse la mémoire jusqu'à 4096 jetons.
    static func tokenBudget(_ page: OCRPage) -> Int {
        let chars = page.lines.reduce(0) { $0 + $1.text.count }
        return min(4096, max(384, chars * 2 + 256))
    }

    private static func read(_ reader: String, url: URL, page: Int, maxTokens: Int, service: OCRService, documentId: String,
                             kit: ReadingKit = .ovis2, antiLoop: Bool = false, replacing: Bool = false) async throws -> String {
        let rotation = await service.additionalRotation(documentId: documentId, pageIndex: page)
        switch reader {
        case ModelSpec.ovisocr2.id:
            // `antiLoop` : relance d'une page en boucle, l'ancienne lecture existe donc toujours.
            return try await kit.read(.pdfPage(url: url, index: page, additionalRotation: rotation), language: OCRTargetLanguage.forDocument(documentId),
                                      maxTokens: maxTokens, antiLoop: antiLoop, replacing: antiLoop || replacing)
        default:
            let glm = try await service.page(documentId: documentId, url: url, pageIndex: page, engine: OCREngineID.glmocr)
            return glm.lines.map(\.text).joined(separator: "\n")
        }
    }

    private static func unload(_ reader: String) async {
        switch reader {
        case ModelSpec.ovisocr2.id: for kit in [ReadingKit.auto, .ovis2] { await kit.unload() }
        default: await GLMOCREngine.unload()
        }
    }

    /// Égalité : le texte avec le moins de caractères hors dictionnaire ; `nil` si personne ne se détache.
    static func preferred(_ candidates: [String], dictionary: DictionaryModel) async -> String? {
        guard await dictionary.hasTermDictionaries else { return nil }
        var scored: [(String, Int)] = []
        let terms = DomainLexicon.terms
        for text in candidates {
            // Termes du lexique du domaine comptés comme connus.
            let segments = OCRProofreader.addingTerms(terms, to: await dictionary.segment(text).map { (length: $0.text.count, known: $0.term != nil) }, in: text)
            scored.append((text, OCRProofreader.unknown(Array(text), segments).count))
        }
        let best = scored.map(\.1).min() ?? 0
        let winners = scored.filter { $0.1 == best }
        return winners.count == 1 ? winners[0].0 : nil
    }

    /// Accepte les différences déjà lues par Ovis sur tout le livre, sans lancer de nouvelle IA.
    /// Les corrections manuelles et les lignes mathématiques restent intactes.
    func applyOvisToDocument(_ document: LibraryDocument, model: AppModel) {
        guard document.capabilities.study else { return }
        guard progress == nil else { return }
        guard !PageShift.isBusy(document.id), !LibraryBackupService.inProgress else {
            setError(String(localized: "Une sauvegarde ou une modification des pages est en cours : réessaie après sa fin."), for: document.id)
            return
        }
        let id = document.id
        let url = model.storage.url(for: id)
        let usesPDFText = model.settings(for: document).usesPDFText
        let ocr = model.ocr
        correctionsDone = nil
        lastError = nil
        progress = Progress(documentId: id, phase: String(localized: "Corrections IA"), done: 0,
                            total: document.pageCount, phaseStarted: Date())
        Diagnostics.log("Corrections de la lecture IA : début de \(document.pageCount) pages", "analyse")
        // Toute tâche créée est marquée de son document avant la création : c'est la clé qui borne
        // l'attente de `cancelAndFinish` au bon document (revue DeepSeek constat n°1).
        taskDocumentId = id
        task = Task { [weak self] in
            let cpuID = ActivityCenter.shared.beginDiagnostic(.analysis, progress: .init(total: document.pageCount, stage: .corrections))
            defer { ActivityCenter.shared.endDiagnostic(cpuID) }
            defer {
                self?.progress = nil
                // Tâche finie (normalement ou annulée) : plus rien à attendre ensuite.
                self?.task = nil
                self?.taskDocumentId = nil
            }
            var total = 0
            for source in 0..<document.pageCount {
                guard !Task.isCancelled, let self else { return }
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: source, total: document.pageCount, stage: .corrections))
                defer { self.step(done: source + 1) }
                guard let reference = DocumentAITextStore.read(documentId: id, reader: ModelSpec.ovisocr2.id, page: source),
                      !reference.isEmpty else { continue }
                // Celle que la page affiche : marquer une autre lecture « corrigée » la ferait passer devant une retouche.
                guard var page = await ocr.retained(documentId: id, url: url, pageIndex: source, usesPDFText: usesPDFText) else { continue }
                let snapshot = page
                let suggestions = await Task.detached(priority: .userInitiated) {
                    ActivityCenter.shared.measure(activity: cpuID) {
                        OCRReferenceDiff.suggestions(snapshot, reference: reference)
                    }
                }.value
                // Arrêt demandé, ou page corrigée à la main pendant ce calcul : la copie lue avant ne l'écrase pas.
                guard !Task.isCancelled else { return }
                guard await ocr.retained(documentId: id, url: url, pageIndex: source, usesPDFText: usesPDFText) == snapshot else { continue }
                var changed = 0
                for suggestion in suggestions where page.lines.indices.contains(suggestion.line) {
                    let line = page.lines[suggestion.line]
                    guard line.edited != true,
                          !Self.looksMathematical(line.text), !Self.looksMathematical(suggestion.proposed) else { continue }
                    page.lines[suggestion.line] = ReaderController.corrected(line, text: suggestion.proposed)
                    changed += 1
                }
                guard changed > 0 else { continue }
                do {
                    try await ocr.store(page, documentId: id, pageIndex: source)
                    total += changed
                    self.invalidatePage(source, documentId: id)
                } catch {
                    self.lastError = String(localized: "Page \(document.pageLabel(source)) : \(error.localizedDescription)")
                    Diagnostics.error("corrections de la lecture IA p. \(source + 1) : \(Diagnostics.describe(error))", "analyse")
                }
            }
            self?.correctionsDone = total
            Diagnostics.log("Corrections de la lecture IA : \(total) lignes enregistrées", "analyse")
        }
    }

    private static func looksMathematical(_ text: String) -> Bool {
        text.contains(where: { "=∝√∑∫±≤≥≈^_{}\\".contains($0) })
            || text.contains("\\frac") || text.contains("\\sqrt")
    }

}
