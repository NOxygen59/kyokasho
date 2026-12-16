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
    static let exchangeReader = "duo"

    /// Choisie par l'utilisateur, et les deux modèles sont installés.
    static var usesDuo: Bool { UserDefaults.standard.bool(forKey: useDuoKey) && DuoReader().isAvailable }

    /// Lit les pages pas encore lues (toutes si `reread`). - Returns: les pages en erreur, avec leur message.
    func readWithDuo(_ pages: [Int], of document: LibraryDocument, url: URL, reread: Bool, service: OCRService, cpuID: UUID?) async -> [Int: String] {
        let id = document.id, ovis = ModelSpec.ovisocr2.id, reader = DuoReader()
        let todo = pages.filter { reread || !FileManager.default.fileExists(atPath: Self.rawURL(id, ovis, $0).path) }
        let journey = DiagnosticJourney(.analyse, "lecture_duo", ref: DiagnosticCenter.shared.ref(id))
        phase(String(localized: "Lecture à deux IA"), total: todo.count)
        var errors: [Int: String] = [:], finished = 0, doubts = 0, done: [DeepChain.Stage: Int] = [:]
        func fail(_ page: Int, _ error: Error) {
            Diagnostics.failure("lecture_duo_page", zone: .analyse, error: error, documentId: id)
            errors[page] = String(localized: "Lecture à deux IA") + " : " + error.localizedDescription
        }
        var ready = todo
        if reread {
            // Relecture demandée : ce que les IA s'étaient transmis avant ne doit pas resservir.
            ready = todo.filter { page in
                do { try FileManager.default.removeItem(at: Self.rawURL(id, Self.exchangeReader, page)) } catch where DiagnosticFileError.isMissing(error) {} catch {
                    fail(page, error)
                    return false
                }
                return true
            }
        }
        func input(_ page: Int) async -> OCRInput {
            .pdfPage(url: url, index: page, additionalRotation: await service.additionalRotation(documentId: id, pageIndex: page))
        }
        await DeepChain.run(pages: ready, effects: .init(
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
                do {
                    let data = try Data(contentsOf: Self.rawURL(id, Self.exchangeReader, page))
                    let exchange = try JSONDecoder().decode(DeepReading.Exchange.self, from: data)
                    return exchange.version == DeepReading.Exchange.currentVersion ? exchange : nil
                } catch {
                    // Absent : page jamais commencée. Abîmé : signalé, et la page est relue.
                    if !DiagnosticFileError.isMissing(error) { Diagnostics.failure("lecture_duo_reprise", zone: .analyse, error: error, documentId: id) }
                    return nil
                }
            },
            save: { exchange, page in
                try DocumentAITextStore.write(String(decoding: JSONEncoder().encode(exchange), as: UTF8.self), documentId: id, reader: Self.exchangeReader, page: page)
            },
            finish: { result, page in
                try DocumentAITextStore.write(result.markdown, documentId: id, reader: ovis, page: page)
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
}
