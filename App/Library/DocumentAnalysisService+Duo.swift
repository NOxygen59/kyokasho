// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import OCRKit
import ReaderCore

/// Lecture à deux IA dans l'analyse du document entier (LECTURE-DUO-001) : `DeepChain` enchaîne, `DuoReader` lit, et la
/// page finie prend la place d'une lecture OvisOCR2. Toute l'app (mise en page, recherche, chat, traduction) s'en sert donc
/// sans rien changer ; les corrections à la main restent prioritaires.
extension DocumentAnalysisService {
    static let useDuoKey = "analysis.useDuo"
    /// Ce que les deux IA se transmettent, une page par fichier. La forme `<lecteur>-<page>.md` fait suivre les pages
    /// déplacées, tournées, sauvegardées ou effacées comme toute autre lecture.
    nonisolated static let exchangeReader = "duo"

    /// Choisie par l'utilisateur, et les deux modèles sont installés.
    static var usesDuo: Bool { UserDefaults.standard.bool(forKey: useDuoKey) && DuoReader().isAvailable }

    /// Lit les pages pas encore lues (toutes si `reread`). - Returns: les pages en erreur, avec leur message.
    func readWithDuo(_ pages: [Int], of document: LibraryDocument, url: URL, reread: Bool, service: OCRService, cpuID: UUID?) async -> [Int: String] {
        let id = document.id, ovis = ModelSpec.ovisocr2.id, reader = DuoReader()
        // Pages commencées et pas finies, relecture arrêtée comprise : elles reprennent à la bonne IA.
        var started: [Int: DeepReading.Exchange] = [:]
        for page in pages { started[page] = Self.unfinished(id, page) }
        let todo = pages.filter { reread || started[$0] != nil || !FileManager.default.fileExists(atPath: Self.rawURL(id, ovis, $0).path) }
        let journey = DiagnosticJourney(.analyse, "lecture_duo", ref: DiagnosticCenter.shared.ref(id))
        phase(String(localized: "Lecture à deux IA"), total: todo.count)
        var errors: [Int: String] = [:], finished = 0, doubts = 0, done: [DeepChain.Stage: Int] = [:]
        func fail(_ page: Int, _ error: Error) {
            Diagnostics.failure("lecture_duo_page", zone: .analyse, error: error, documentId: id)
            errors[page] = String(localized: "Lecture à deux IA") + " : " + error.localizedDescription
        }
        func save(_ exchange: DeepReading.Exchange, _ page: Int) throws {
            try DocumentAITextStore.write(String(decoding: JSONEncoder().encode(exchange), as: UTF8.self), documentId: id, reader: Self.exchangeReader, page: page)
            started[page] = exchange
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
            load: { started[$0] },
            save: save,
            finish: { result, page in
                try DocumentAITextStore.write(result.markdown, documentId: id, reader: ovis, page: page)
                if var exchange = started[page] {
                    exchange.published = true
                    // Raté : la page est bonne, seule une reprise inutile est possible. Signalé, sans la mettre en erreur.
                    do { try save(exchange, page) } catch { Diagnostics.failure("lecture_duo_cloture", zone: .analyse, error: error, documentId: id) }
                }
                started[page] = nil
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

    /// Échange d'une page commencée et pas finie. Une lecture plus récente, faite autrement, l'emporte : `nil`.
    private static func unfinished(_ id: String, _ page: Int) -> DeepReading.Exchange? {
        func written(_ reader: String) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: rawURL(id, reader, page).path))?[.modificationDate] as? Date
        }
        do {
            let exchange = try JSONDecoder().decode(DeepReading.Exchange.self, from: Data(contentsOf: rawURL(id, exchangeReader, page)))
            guard !exchange.published, exchange.isUsable else { return nil }
            if let final = written(ModelSpec.ovisocr2.id), let started = written(exchangeReader), final > started { return nil }
            return exchange
        } catch {
            // Absent : page jamais commencée. Abîmé : signalé, et la page est relue.
            if !DiagnosticFileError.isMissing(error) { Diagnostics.failure("lecture_duo_reprise", zone: .analyse, error: error, documentId: id) }
            return nil
        }
    }
}
