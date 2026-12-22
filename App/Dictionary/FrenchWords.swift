// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import DictionaryKit
import Foundation
import GLMOCRKit
import ReaderCore
import SwiftUI

#if os(iOS) && !targetEnvironment(macCatalyst)
/// Traductions françaises que NOxygen59 a choisies ou écrites, un sens à la fois (AV-UX-C-17). Gardées dans
/// `Application Support/Kyokasho/mots-francais.json`, dossier déjà pris par la sauvegarde complète.
@MainActor
final class FrenchWords: ObservableObject {
    static let shared = FrenchWords()

    @Published private(set) var words: [KeptWord.Sense: KeptWord] = [:]
    private let file = KeptJSONFile<[KeptWord]>(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Kyokasho/mots-francais.json"))

    private init() {
        do {
            words = Dictionary(try file.load()?.map { ($0.sense, $0) } ?? [], uniquingKeysWith: { _, last in last })
        } catch {
            // Fichier gardé : `KeptJSONFile` le copie avant la prochaine écriture.
            Diagnostics.failure("mot_fr_lecture", zone: .traduction, error: error, documentId: nil)
        }
    }

    /// Le fichier d'abord : la fiche ne montre comme gardé que ce qui est enregistré. `nil` retire le mot.
    func set(_ word: KeptWord?, for sense: KeptWord.Sense) throws {
        var next = words
        next[sense] = word
        do {
            try file.save(next.values.sorted { ($0.sense.expression, $0.sense.text) < ($1.sense.expression, $1.sense.text) })
        } catch {
            Diagnostics.failure("mot_fr_garde", zone: .traduction, error: error, documentId: nil)
            throw error
        }
        words = next
    }

    /// Mots gardés pour les sens de ce résultat, dans l'ordre de la fiche : en tête de sa carte.
    func french(for term: TermResult) -> [String] {
        // Mot gardé sans lecture (fiche alors vide) : 人気 vaut にんき ou ひとけ, il reste une proposition.
        let whole = KeptWord.Sense(expression: term.expression, reading: term.reading)
        return (EnglishSenses.places(in: [term]).map(\.sense) + [whole]).compactMap { words[$0]?.text }
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// Ligne « FR » hors de la page web : mot sans dictionnaire, sans résultat ou sans sens anglais, et kanji.
struct FrenchWordLine: View {
    let row: FrenchRow
    /// Mêmes gestes que dans la page (`FrenchRow.script`).
    let act: (_ action: String, _ text: String) -> Void
    @State private var writing = false
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: "FR").font(Atelier.font(11, weight: .bold)).foregroundStyle(Atelier.Tint.ai)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Atelier.Tint.ai.opacity(0.16), in: RoundedRectangle(cornerRadius: Atelier.corner(6)))
                if writing {
                    TextField("Ta traduction", text: $draft).textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never).onSubmit(write)
                    Button("OK", action: write)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { choices } }
                }
            }
            if case .choices(_, _, let note?) = row { Text(verbatim: note).font(.footnote).foregroundStyle(Atelier.textSecondary) }
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Atelier.Tint.ai)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: row) { _ in writing = false }
    }

    @ViewBuilder
    private var choices: some View {
        switch row {
        case .ask(let old):
            ForEach(old, id: \.self) { chip($0, "✓") }
            ask
        case .busy:
            ProgressView().controlSize(.small)
            Text("Traduction…").foregroundStyle(Atelier.textSecondary)
            Button { act("stop", "") } label: { Image(systemName: "xmark") }.accessibilityLabel("Annuler")
        case .choices(let list, let selected, _):
            if let selected, !list.contains(where: { $0.text == selected }) { chip(selected, "✎", selected: true) }
            ForEach(list, id: \.self) { chip($0.text, FrenchRow.source($0), selected: $0.text == selected) }
            if list.isEmpty { ask }
            Button { draft = ""; writing = true; act("pen", "") } label: { Image(systemName: "pencil") }.accessibilityLabel("Écrire ma traduction")
        case .kept(let text, let lookup):
            Button { act("open", "") } label: { Label(text, systemImage: "checkmark").font(.headline) }
            if lookup {
                Button { act("book", "") } label: { Image(systemName: "book.closed") }
                    .accessibilityLabel("Consulter le dictionnaire français")
            }
        }
    }

    private var ask: some View { Button("Traduire") { act("go", "") } }

    @ViewBuilder
    private func chip(_ text: String, _ source: String, selected: Bool = false) -> some View {
        let label = HStack(spacing: 5) { Text(verbatim: text); Text(verbatim: source).font(.caption2).foregroundStyle(Atelier.textSecondary) }
        if selected { Button { act("pick", text) } label: { label }.buttonStyle(.borderedProminent) } else { Button { act("pick", text) } label: { label } }
    }

    private func write() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        writing = false
        act(text.isEmpty ? "unpen" : "write", text)
    }
}
#endif
