// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import OCRKit
import ReaderCore

/// Lecture par un kit (`ReadingKit` Auto ou Rapide) dans l'analyse du document entier (LECTURE-DUO-001) : `DeepChain` enchaîne, `DuoReader` lit, et la
/// page finie prend la place d'une lecture OvisOCR2. Toute l'app (mise en page, recherche, chat, traduction) s'en sert donc
/// sans rien changer ; les corrections à la main restent prioritaires.
extension DocumentAnalysisService {
    /// Ce que les deux IA se transmettent, une page par fichier. La forme `<lecteur>-<page>.md` fait suivre les pages
    /// déplacées, tournées, sauvegardées ou effacées comme toute autre lecture.
    nonisolated static let exchangeReader = "duo"

    /// Ce qui est noté dans l'historique des analyses pour une lecture par ce kit.
    static func reader(_ kit: ReadingKit) -> String {
        switch kit {
        case .auto: return exchangeReader
        case .fast: return ModelSpec.ovisocr3.id
        case .ovis2: return ModelSpec.ovisocr2.id
        }
    }

    /// Lit les pages pas encore lues (toutes si `reread`). - Returns: les pages en erreur, avec leur message.
    func readWithKit(_ kit: ReadingKit, _ pages: [Int], of document: LibraryDocument, url: URL, reread: Bool, service: OCRService, cpuID: UUID?) async -> [Int: String] {
        let id = document.id, ovis = ModelSpec.ovisocr2.id, reader = DuoReader(alone: kit == .fast)
        let journey = DiagnosticJourney(.analyse, "lecture_duo", ref: DiagnosticCenter.shared.ref(id))
        // Pages commencées et pas finies, relecture arrêtée comprise : elles reprennent à la bonne IA.
        // Lu hors du fil principal : un livre entier fait des centaines de petits fichiers.
        var started = await Self.unfinished(id, pages)
        guard !Task.isCancelled else {
            _ = journey.cancel("lecture_duo", counts: [DiagnosticCount("demandees", pages.count)])
            return [:]
        }
        let todo = pages.filter { reread || started[$0] != nil || !FileManager.default.fileExists(atPath: Self.rawURL(id, ovis, $0).path) }
        phase(String(localized: "Lecture IA"), total: todo.count)
        var errors: [Int: String] = [:], finished = 0, doubts = 0, done: [DeepChain.Stage: Int] = [:]
        func fail(_ page: Int, _ error: Error) {
            Diagnostics.failure("lecture_duo_page", zone: .analyse, error: error, documentId: id)
            errors[page] = String(localized: "Lecture IA") + " : " + error.localizedDescription
        }
        @discardableResult func save(_ made: DeepReading.Exchange, _ page: Int) throws -> DeepReading.Exchange {
            var exchange = made
            if started[page] == nil { exchange.base = try Self.fingerprint(id, page) }
            try Task.checkCancellation()
            try DocumentAITextStore.write(String(decoding: JSONEncoder().encode(exchange), as: UTF8.self), documentId: id, reader: Self.exchangeReader, page: page)
            started[page] = exchange
            return exchange
        }
        func input(_ page: Int) async -> OCRInput {
            .pdfPage(url: url, index: page, additionalRotation: await service.additionalRotation(documentId: id, pageIndex: page))
        }
        await DeepChain.run(pages: todo, effects: .init(
            first: { page in
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: page, total: document.pageCount, stage: .aiReading))
                return try await reader.first(await input(page))
            },
            second: { page, exchange in
                ActivityCenter.shared.updateDiagnostic(cpuID, progress: .init(page: page, total: document.pageCount, stage: .aiReading))
                return try await reader.second(await input(page), exchange)
            },
            release: { await reader.release($0) },
            load: { page in
                // Page commencée avec le kit Auto, reprise en Rapide : Paddle n'est peut-être plus là.
                if kit == .fast { started[page]?.wanted = [] }
                return started[page]
            },
            save: save,
            finish: { result, page in
                // Seule porte vers la page finale : il manque du texte et la page en avait déjà, l'ancienne reste.
                let kept = try result.incomplete && DocumentAITextStore.rawRead(documentId: id, reader: ovis, page: page)?.isEmpty == false
                defer { started[page] = nil }
                try Task.checkCancellation()
                if !kept { try DocumentAITextStore.write(result.markdown, documentId: id, reader: ovis, page: page) }
                if var exchange = started[page] {
                    exchange.published = true
                    // Raté : la page est bonne, seule une reprise inutile est possible. Signalé, sans la mettre en erreur.
                    do { try save(exchange, page) } catch where Task.isCancelled {} catch { Diagnostics.failure("lecture_duo_cloture", zone: .analyse, error: error, documentId: id) }
                }
                if kept { throw OCRError.engineFailed(String(localized: "Nouvelle lecture incomplète : l'ancienne est gardée.")) }
                finished += 1
                doubts += result.doubts
            },
            failed: fail,
            progress: { [weak self] stage, count in
                done[stage] = count
                // Chaque page passe deux fois : l'avancement est la moyenne des deux IA.
                self?.step(done: ((done[.first] ?? 0) + (done[.second] ?? 0)) / 2)
            }))
        let counts = [DiagnosticCount("demandees", todo.count), DiagnosticCount("lues", finished), DiagnosticCount("doutes", doubts), DiagnosticCount("erreurs", errors.count)]
        if Task.isCancelled { _ = journey.cancel("lecture_duo", counts: counts) }
        else if !errors.isEmpty { _ = journey.fail("lecture_duo", cause: .inconnue, counts: counts) }
        else { _ = journey.succeed("lecture_duo", counts: counts) }
        return errors
    }

    /// Empreinte de la page finale ; `nil` si elle n'existe pas.
    nonisolated private static func fingerprint(_ id: String, _ page: Int) throws -> String? {
        do { return try ModelStore.sha256(of: rawURL(id, ModelSpec.ovisocr2.id, page)) } catch where DiagnosticFileError.isMissing(error) { return nil }
    }

    /// `nonisolated async` : hors du fil principal, et l'arrêt de l'analyse coupe aussi ce parcours.
    nonisolated private static func unfinished(_ id: String, _ pages: [Int]) async -> [Int: DeepReading.Exchange] {
        var started: [Int: DeepReading.Exchange] = [:]
        for page in pages {
            if Task.isCancelled { break }
            started[page] = unfinished(id, page)
        }
        return started
    }

    /// Échange d'une page commencée et pas finie ; `nil` si la page finale a changé depuis (lue autrement, ou déjà écrite).
    /// L'empreinte et non la date : une restauration ne garde pas l'ordre des dates.
    nonisolated private static func unfinished(_ id: String, _ page: Int) -> DeepReading.Exchange? {
        do {
            let exchange = try JSONDecoder().decode(DeepReading.Exchange.self, from: Data(contentsOf: rawURL(id, exchangeReader, page)))
            guard !exchange.published, exchange.isUsable, try exchange.base == fingerprint(id, page) else { return nil }
            return exchange
        } catch {
            // Absent : page jamais commencée. Abîmé : signalé, et la page est relue.
            if !DiagnosticFileError.isMissing(error) { Diagnostics.failure("lecture_duo_reprise", zone: .analyse, error: error, documentId: id) }
            return nil
        }
    }
}
