// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import Foundation
import ReaderCore
import SwiftUI

/// Traductions françaises des définitions anglaises (DeepL), gardées sur l'appareil avec ton avis :
/// 👍 validée, 👎 à revoir, ✏️ corrigée à la main (la correction remplace la traduction, pour toujours).
@MainActor
final class DefinitionTranslations: ObservableObject {
    static let shared = DefinitionTranslations()
    static let autoKey = "dictionary.autoTranslateFR"
    /// Réglage « DeepL dans la fiche », actif par défaut.
    static let shownKey = "dictionary.deeplInCard"

    /// Avis sur la traduction : 👍 validée, 👎 à revoir, ✏️ corrigée à la main (la correction remplace la traduction,
    /// pour toujours). Défini dans `DictionaryKit` (`TranslationReview`) : la règle de conservation d'un avis lors d'une
    /// nouvelle traduction automatique y est testée.
    typealias Status = TranslationReview

    struct Entry: Codable, Equatable {
        var text: String
        var status: Status
        /// Définitions traduites (C1.2, audit du 09/11/2026) : une mise à jour du dictionnaire qui change la définition
        /// rend la traduction automatique périmée. Absent des traductions enregistrées avant ce champ.
        var source: String? = nil
    }

    /// Traduction à afficher pour ce mot, ou `nil` si elle ne correspond plus à la définition actuelle
    /// (une correction à la main reste toujours ; règle dans `TranslationFreshness`).
    func entry(for term: TermResult) -> Entry? {
        guard let entry = entries[Self.key(term)] ?? correction(for: term) else { return nil }
        return TranslationFreshness.isCurrent(edited: entry.status == .edited, storedSource: entry.source,
                                              currentSource: Self.source(term)) ? entry : nil
    }

    /// Correction faite avec une autre édition datée du même dictionnaire : une mise à jour ne la cache pas.
    private func correction(for term: TermResult) -> Entry? {
        TranslationFreshness.editedElsewhere(expression: term.expression, reading: term.reading,
                                             dictionary: term.definitions.first?.dictionaryTitle ?? "",
                                             in: entries.lazy.filter { $0.value.status == .edited }.map(\.key)).flatMap { entries[$0] }
    }

    @Published private(set) var entries: [String: Entry] = [:]
    /// Dernière écriture ratée, montrée sur la ligne DeepL du menu « Traduire » ; effacée dès qu'une écriture réussit.
    @Published private(set) var failure: String?
    private let file = KeptJSONFile<[String: Entry]>(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("definition-translations.json"))

    private init() {
        do {
            entries = try file.load() ?? [:]
        } catch {
            // Fichier gardé : `KeptJSONFile` le copie avant la prochaine écriture (tes corrections restent récupérables).
            Diagnostics.failure("traductions_def_lecture", zone: .traduction, error: error, documentId: nil)
        }
    }

    static func key(_ term: TermResult) -> String {
        TranslationFreshness.key(expression: term.expression, reading: term.reading, dictionary: term.definitions.first?.dictionaryTitle ?? "")
    }

    /// Définitions en texte simple (celles du premier dictionnaire du mot).
    static func source(_ term: TermResult) -> String {
        guard let title = term.definitions.first?.dictionaryTitle else { return "" }
        return term.definitions.filter { $0.dictionaryTitle == title }
            .map { GlossaryText.plain($0.glossaryJSON, limit: 200) }
            .filter { !$0.isEmpty }
            .prefix(4)
            .joined(separator: " ; ")
    }

    func translate(_ term: TermResult) async throws {
        let source = Self.source(term)
        guard !source.isEmpty else { return }
        let text = try await DeepLService.shared.translate(source, target: "FR")
        // Revue DeepSeek #3 (C1.2) : la définition a changé, la traduction d'avant ne s'affiche donc plus — mais l'avis
        // 👍/👎 donné par l'utilisateur ne doit pas disparaître en silence quand la traduction automatique est refaite.
        // Il passe sur la nouvelle traduction (le texte, lui, est bien remplacé : il ne correspond plus à la définition).
        // Une correction ✏️ n'arrive jamais ici : `entry(for:)` la garde toujours courante, donc aucun écran ne propose
        // de la retraduire.
        // Corrigée à la main pendant l'attente (la même demande partie de deux fiches) : la correction reste (relecture Codex).
        guard entry(for: term)?.status != .edited else { return }
        let key = Self.key(term)
        let review = entries[key]?.status.keptWhenRetranslated ?? .machine
        set(key, Entry(text: text, status: review, source: source))
    }

    func set(_ key: String, _ entry: Entry?) {
        entries[key] = entry
        do {
            try file.save(entries)
            failure = nil
        } catch {
            // Gardée en mémoire : elle part avec la prochaine écriture réussie.
            Diagnostics.failure("traductions_def_ecriture", zone: .traduction, error: error, documentId: nil)
            failure = String(localized: "Tes dernières traductions ne sont pas enregistrées : \(error.localizedDescription)")
        }
    }
}

/// DeepL dans le menu « Traduire » : les définitions anglaises du premier mot, avec ton avis une fois traduites.
struct DefinitionTranslationLine: View {
    let term: TermResult
    let busy: Bool
    let error: String?
    @Binding var correcting: Bool
    let translate: () -> Void
    @ObservedObject private var translations = DefinitionTranslations.shared
    @ObservedObject private var deepl = DeepLService.shared

    var body: some View {
        let key = DefinitionTranslations.key(term), entry = translations.entry(for: term)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: "DeepL").font(Atelier.font(12, weight: .bold)).foregroundStyle(Atelier.Tint.ai)
                if let entry {
                    Text(verbatim: entry.text).font(Atelier.font(14)).foregroundStyle(Atelier.textPrimary)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 0) {
                        icon("hand.thumbsup", "Bonne traduction", on: entry.status == .liked || entry.status == .edited) {
                            translations.set(key, .init(text: entry.text, status: entry.status == .liked ? .machine : .liked, source: entry.source))
                        }
                        icon("hand.thumbsdown", "Mauvaise : corriger", on: entry.status == .disliked) {
                            translations.set(key, .init(text: entry.text, status: .disliked, source: entry.source))
                            correcting = true
                        }
                        icon("pencil", "Modifier") { correcting.toggle() }
                    }
                } else if busy {
                    ProgressView().controlSize(.small)
                    Text("Traduction…").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                } else {
                    Button(action: translate) { MenuPill { Text("Traduire les définitions").font(Atelier.font(13, weight: .semibold)) } }
                        .disabled(!deepl.online).opacity(deepl.online ? 1 : 0.6)
                    if !deepl.online { Text("Hors ligne").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary) }
                }
            }
            .frame(minHeight: 44)
            if correcting, let entry {
                TranslationField(text: entry.text) { text in
                    correcting = false
                    if !text.isEmpty { translations.set(key, .init(text: text, status: .edited)) }
                }
            }
            ForEach([error, translations.failure].compactMap { $0 }, id: \.self) { Text(verbatim: $0).menuNote() }
        }
        .buttonStyle(PressScale())
    }

    private func icon(_ name: String, _ label: LocalizedStringKey, on: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: name).symbolVariant(on ? .fill : .none).font(Atelier.font(16))
                .foregroundStyle(on ? Atelier.Tint.ai : Atelier.textSecondary)
                .frame(width: 40, height: 44)
                .background(on ? Atelier.Tint.ai.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(10)))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
