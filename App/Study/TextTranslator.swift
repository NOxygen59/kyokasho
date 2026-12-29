// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation
import GLMOCRKit
import OCRKit
import ReaderCore
import UIKit

/// Traduction gardée d'une étoile.
struct SavedTranslation: Codable, Identifiable, Equatable {
    var id = UUID()
    let from, to, text, result: String
}

/// Le traducteur : texte tapé, langues, modèle local et résultat. Partagé pour que le texte reste en quittant l'écran ; rien
/// n'est enregistré sans l'étoile, et rien ne sort de l'iPad.
@MainActor
final class TextTranslator: ObservableObject {
    static let shared = TextTranslator()

    @Published var text = ""
    @Published private(set) var model: ModelSpec
    @Published private(set) var from: SpokenLanguage
    @Published private(set) var to: SpokenLanguage
    /// Traduction affichée, partielle tant que `busy`.
    @Published private(set) var result = ""
    /// Texte dont `result` est la traduction : celui de gauche a pu changer depuis.
    @Published private(set) var translated = ""
    @Published private(set) var busy = false {
        // Un long texte prend plusieurs minutes : l'écran éteint l'arrêterait. Une analyse de livre garde son propre réglage.
        didSet { if busy != oldValue, DocumentAnalysisService.shared.progress == nil { UIApplication.shared.isIdleTimerDisabled = busy } }
    }
    @Published private(set) var note: String?
    @Published private(set) var saved: [SavedTranslation] = []

    private var task: Task<Void, Never>?
    private let file = KeptJSONFile<[SavedTranslation]>(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kyokasho/traductions.json"))
    private static let modelKey = "translator.model", fromKey = "translator.from", toKey = "translator.to"

    private init() {
        let kept = UserDefaults.standard
        let model = PageTranslator.models.first { $0.id == kept.string(forKey: Self.modelKey) } ?? PageTranslator.current?.model ?? PageTranslator.models[0]
        let languages = SpokenLanguage.spoken(by: model.id)
        func language(_ key: String, _ start: String) -> SpokenLanguage {
            languages.first { $0.id == kept.string(forKey: key) } ?? languages.first { $0.id == start } ?? languages[0]
        }
        self.model = model
        from = language(Self.fromKey, "fr")
        to = language(Self.toKey, "ja")
        do {
            saved = try file.load() ?? []
        } catch {
            // Fichier gardé : `KeptJSONFile` le copie avant la prochaine écriture.
            Diagnostics.failure("traducteur_lecture", zone: .traduction, error: error, documentId: nil)
        }
    }

    var languages: [SpokenLanguage] { SpokenLanguage.spoken(by: model.id) }
    var installed: Bool { ModelStore.shared.isInstalled(model) }
    /// Une traduction finie, et non le début d'une demande arrêtée.
    var isComplete: Bool { !busy && !result.isEmpty && !translated.isEmpty }
    var isSaved: Bool { saved.contains { same($0) } }

    private func same(_ item: SavedTranslation) -> Bool {
        item.text == translated && item.result == result && item.from == from.id && item.to == to.id
    }

    // MARK: - Choix

    /// Une langue que le nouveau modèle ne parle pas laisse la place au français ou au japonais.
    func choose(_ spec: ModelSpec) {
        guard spec.id != model.id else { return }
        clearResult()
        model = spec
        let spoken = languages
        if !spoken.contains(from) { from = spoken.first { $0.id == (to.id == "fr" ? "ja" : "fr") } ?? spoken[0] }
        if !spoken.contains(to) { to = spoken.first { $0.id == (from.id == "ja" ? "fr" : "ja") } ?? spoken[0] }
        keepChoices()
    }

    /// Choisir à gauche la langue de droite (ou l'inverse) les échange.
    func chooseSource(_ language: SpokenLanguage) {
        guard language != from else { return }
        if language == to { swap(); return }
        clearResult()
        from = language
        keepChoices()
    }

    func chooseTarget(_ language: SpokenLanguage) {
        guard language != to else { return }
        if language == from { swap(); return }
        clearResult()
        to = language
        keepChoices()
    }

    /// Comme dans DeepL, la traduction devient le texte à traduire ; un texte modifié depuis reste, il serait perdu.
    func swap() {
        if isComplete, text.trimmingCharacters(in: .whitespacesAndNewlines) == translated {
            // Le champ couperait la fin sans le dire, et l'original serait déjà effacé.
            guard result.count <= TextTranslation.maxLength else {
                note = String(localized: "La traduction est trop longue pour devenir le texte à traduire.")
                return
            }
            text = result
        }
        clearResult()
        (from, to) = (to, from)
        keepChoices()
    }

    func clear() {
        text = ""
        clearResult()
    }

    private func clearResult() {
        stop()
        result = ""
        translated = ""
        note = nil
    }

    private func keepChoices() {
        let kept = UserDefaults.standard
        kept.set(model.id, forKey: Self.modelKey)
        kept.set(from.id, forKey: Self.fromKey)
        kept.set(to.id, forKey: Self.toKey)
    }

    // MARK: - Traduction

    /// Arrête la demande. Ce qui est déjà traduit reste affiché, avec une note : ni étoile ni inversion ne le prennent pour entier.
    func stop() {
        guard busy else { return }
        task?.cancel()
        endIncomplete(nil)
    }

    private func endIncomplete(_ reason: String?) {
        busy = false
        translated = ""
        note = [reason, result.isEmpty ? nil : String(localized: "Traduction incomplète : seul le début est traduit.")].compactMap { $0 }.joined(separator: " ")
        if note?.isEmpty == true { note = nil }
    }

    func translate() {
        // Le champ coupe déjà le texte ; redit ici, pour que l'étoile garde exactement ce qui a été traduit.
        let source = String(text.prefix(TextTranslation.maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        // Une étoile rouvre des langues que l'IA choisie depuis ne parle pas ; son résultat reste affiché.
        guard languages.contains(from), languages.contains(to) else {
            note = String(localized: "\(model.title) ne parle pas l'une de ces deux langues. Change de langue ou d'IA.")
            return
        }
        clearResult()
        let journey = DiagnosticJourney(.traduction, "texte_libre")
        #if targetEnvironment(simulator)
        _ = journey.refuse("texte_libre_simulateur")
        note = String(localized: "Le simulateur ne peut pas exécuter l’IA locale. Essaie sur un appareil compatible.")
        #else
        guard installed else {
            _ = journey.refuse("texte_libre_modele", cause: .introuvable)
            note = String(localized: "\(model.title) n'est pas installé. Tu peux le télécharger dans Réglages → IA et texte des pages.")
            return
        }
        busy = true
        translated = source
        let previous = task, translator = PageTranslator(model: model), from = from, to = to
        task = Task { [weak self] in
            // Le modèle encore pris par la demande arrêtée passerait pour occupé.
            await previous?.value
            let activity = ActivityCenter.shared.begin(.translation)
            defer { ActivityCenter.shared.end(activity) }
            do {
                let answer = try await translator.translate(source, from: from, into: to) { partial in
                    await MainActor.run { if !Task.isCancelled { self?.result = partial } }
                }
                try Task.checkCancellation()
                guard let self else { return }
                if let answer {
                    busy = false
                    result = answer
                    _ = journey.succeed("texte_libre")
                } else {
                    endIncomplete(result.isEmpty ? String(localized: "L’IA n’a pas su traduire ce texte.") : String(localized: "L’IA n’a pas su traduire la suite."))
                    _ = journey.refuse("texte_libre_vide", cause: .donneesInvalides)
                }
            } catch {
                guard let self, !Task.isCancelled else { _ = journey.cancel("texte_libre_arret"); return }
                endIncomplete(error.localizedDescription)
                _ = journey.fail("texte_libre", error)
            }
        }
        #endif
    }

    // MARK: - Étoiles

    func toggleSaved() {
        guard isComplete else { return }
        keep(isSaved ? saved.filter { !same($0) } : [SavedTranslation(from: from.id, to: to.id, text: translated, result: result)] + saved)
    }

    func remove(_ item: SavedTranslation) { keep(saved.filter { $0.id != item.id }) }

    /// Le fichier d'abord : l'étoile ne s'allume que si la traduction est vraiment gardée.
    private func keep(_ next: [SavedTranslation]) {
        do {
            try file.save(next)
            saved = next
        } catch {
            Diagnostics.failure("traducteur_ecriture", zone: .traduction, error: error, documentId: nil)
            note = String(localized: "Traduction non gardée : \(error.localizedDescription)")
        }
    }

    /// Rouvre une traduction gardée. Une langue que le modèle choisi ne parle pas reste affichée ; `translate` la refuse.
    func show(_ item: SavedTranslation) {
        guard let source = SpokenLanguage.find(item.from), let target = SpokenLanguage.find(item.to) else { return }
        clearResult()
        (from, to, text, translated, result) = (source, target, item.text, item.text, item.result)
    }
}
