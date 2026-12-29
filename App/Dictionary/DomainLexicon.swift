// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI

/// Lexique du domaine (design d'intérieur), modifiable : termes que les dictionnaires généraux ne connaissent pas
/// (野縁, 吊り木…), avec leur lecture et leur sens. Sert à la relecture de l'OCR (terme = mot connu), au choix des
/// lectures dans l'analyse, au glossaire des traductions et aux aides du chat. Prérempli par le glossaire de départ ;
/// gardé dans `Application Support/Kyokasho/lexique.json`.
@MainActor
final class DomainLexicon: ObservableObject {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var term: String
        var reading: String
        var meaning: String
    }

    static let shared = DomainLexicon()

    @Published private(set) var entries: [Entry] = []

    /// Copie lisible depuis n'importe quel fil (relecture OCR hors du fil principal).
    nonisolated static var terms: [String] { lock.withLock { snapshot.map(\.term) } }
    nonisolated private static let lock = NSLock()
    nonisolated(unsafe) private static var snapshot: [Entry] = []

    private let file = KeptJSONFile<[Entry]>(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kyokasho/lexique.json"))
    /// Lecture ou écriture ratée, à montrer.
    @Published private(set) var failure: String?

    private init() {
        do {
            entries = try file.load() ?? Self.starter
        } catch {
            Diagnostics.failure("lexique_lecture", zone: .dictionnaire, error: error, documentId: nil)
            entries = Self.starter
            failure = String(localized: "Ton lexique n'a pas pu être lu : voici les termes de départ. Ton fichier est gardé.")
        }
        Self.lock.withLock { Self.snapshot = entries }
    }

    /// Glossaire de départ (lectures ajoutées pour les termes qui en ont besoin le plus souvent).
    static var starter: [Entry] {
        PageTranslator.defaultGlossary.map { Entry(term: $0.0, reading: "", meaning: $0.1) }
    }

    /// Terme → sens (traduction, chat).
    var glossary: [(String, String)] { entries.filter { !$0.meaning.isEmpty }.map { ($0.term, $0.meaning) } }
    /// Sens imposés à une traduction : en français seulement (ils sont en français), et jamais à un manga, dont les mots
    /// courants n'ont pas leur sens de métier.
    func glossary(for document: LibraryDocument, into language: TranslationLanguage) -> [(String, String)] {
        language == .french && !document.isInMangaSpace ? glossary : []
    }
    /// Terme → lecture, quand elle est renseignée (chat).
    var readings: [String: String] {
        Dictionary(entries.filter { !$0.reading.isEmpty }.map { ($0.term, $0.reading) }, uniquingKeysWith: { a, _ in a })
    }

    /// Faux : rien n'est changé, `failure` dit pourquoi.
    @discardableResult
    func save(_ entry: Entry) -> Bool {
        var e = entry
        e.term = e.term.trimmingCharacters(in: .whitespacesAndNewlines)
        e.reading = e.reading.trimmingCharacters(in: .whitespacesAndNewlines)
        e.meaning = e.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.term.isEmpty else { return false }
        return change { if let i = $0.firstIndex(where: { $0.id == e.id }) { $0[i] = e } else { $0.append(e) } }
    }

    func delete(_ ids: [UUID]) {
        change { $0.removeAll { ids.contains($0.id) } }
    }

    /// Termes de départ manquants remis (les termes modifiés ou ajoutés restent).
    func restoreStarter() {
        change { list in
            for e in Self.starter where !list.contains(where: { $0.term == e.term }) { list.append(e) }
        }
    }

    /// Le fichier d'abord : la liste affichée ne montre que ce qui est enregistré.
    @discardableResult
    private func change(_ edit: (inout [Entry]) -> Void) -> Bool {
        var list = entries
        edit(&list)
        list.sort { $0.term < $1.term }
        do { try file.save(list) } catch {
            Diagnostics.failure("lexique_ecriture", zone: .dictionnaire, error: error, documentId: nil)
            failure = String(localized: "Lexique non enregistré : \(error.localizedDescription)")
            return false
        }
        failure = nil
        entries = list
        Self.lock.withLock { Self.snapshot = list }
        return true
    }
}

/// Réglages → Japonais et révision → « Lexique personnel ».
struct DomainLexiconView: View {
    @ObservedObject private var lexicon = DomainLexicon.shared
    @State private var search = ""
    @State private var editing: DomainLexicon.Entry?
    @State private var showHarvest = false

    private var shown: [DomainLexicon.Entry] {
        guard !search.isEmpty else { return lexicon.entries }
        return lexicon.entries.filter { $0.term.contains(search) || $0.reading.contains(search) || $0.meaning.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ThemedList {
            Section {
                // Lexique du design d'intérieur (#50, D4) : termes relevés dans les manuels ou importés, à valider.
                Button { showHarvest = true } label: { Label("Enrichir : relever dans mes manuels, importer un glossaire", systemImage: "sparkles") }
                if let failure = lexicon.failure { Text(failure).foregroundStyle(.red) }
                Button("Remettre les termes de départ manquants") { lexicon.restoreStarter() }
            }
            Section {
                ForEach(shown) { e in
                    Button { editing = e } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(e.term).font(.custom("HiraginoSans-W3", size: 17)).foregroundStyle(.primary)
                                if !e.reading.isEmpty { Text(e.reading).font(.caption).foregroundStyle(.secondary) }
                            }
                            if !e.meaning.isEmpty { Text(e.meaning).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                }
                .onDelete { offsets in lexicon.delete(offsets.map { shown[$0].id }) }
            } footer: {
                Text("\(lexicon.entries.count) termes. Un terme du lexique compte comme un mot connu pour la relecture de l'OCR (moins de faux « caractères douteux ») et l'analyse ; son sens est imposé aux traductions ; lecture et sens aident le chat.")
            }
        }
        .searchable(text: $search, prompt: String(localized: "Chercher un terme"))
        .navigationTitle("Lexique personnel")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = DomainLexicon.Entry(term: "", reading: "", meaning: "") } label: { Label("Ajouter", systemImage: "plus") }
            }
        }
        .appSheet(item: $editing) { entry in LexiconEntryEditor(entry: entry) }
        .appSheet(isPresented: $showHarvest) { LexiconHarvestView() }
    }
}

private struct LexiconEntryEditor: View {
    @State var entry: DomainLexicon.Entry
    @ObservedObject private var lexicon = DomainLexicon.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ThemedForm {
                if let failure = lexicon.failure { Text(failure).foregroundStyle(.red) }
                TextField("Terme (ex. 野縁)", text: $entry.term)
                TextField("Lecture en kana (ex. のぶち)", text: $entry.reading)
                TextField("Sens en français (ex. tasseau de plafond)", text: $entry.meaning, axis: .vertical)
            }
            .navigationTitle(entry.term.isEmpty ? String(localized: "Nouveau terme") : entry.term)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { if lexicon.save(entry) { dismiss() } }
                        .disabled(entry.term.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
