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

/// Un sens dans le menu « Traduire » : demander, choisir une des propositions ou écrire la sienne.
struct FrenchWordLine: View {
    let title: String
    /// Le sens anglais ; vide pour le mot lui-même.
    var gloss = ""
    let row: FrenchRow
    let kept: KeptWord?
    /// `false` : aucun traducteur installé, seul le crayon reste.
    let canAsk: Bool
    /// `go`, `stop`, `pick`, `pen`, `unpen`, `write` (`LookupSession.act`) et `book`, à la fiche.
    let act: (_ action: String, _ text: String) -> Void
    @State private var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                SourceLabel(title: title, text: gloss)
                if row == .busy {
                    WaitingLabel()
                    Button { act("stop", "") } label: { MenuPill { Image(systemName: "xmark") } }.accessibilityLabel("Annuler")
                } else if choices.isEmpty {
                    if canAsk {
                        Button { act("go", "") } label: { MenuPill { note == nil ? Text("Traduire") : Text("Réessayer") } }
                    }
                    tools
                }
            }
            .frame(minHeight: 44)
            if !choices.isEmpty || !old.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(old, id: \.self) { pill($0, String(localized: "déjà choisi")) }
                    ForEach(choices, id: \.self) { pill($0.text, FrenchRow.source($0)) }
                    if !choices.isEmpty { tools }
                }
                .padding(.bottom, 6)
            }
            if let note { Text(verbatim: note).menuNote() }
            if let kept, !kept.isFromAI || !choices.contains(where: { $0.text == kept.text }) {
                ((kept.isFromAI ? Text("Traduction de l'IA :") : Text("Ta traduction :")) + Text(verbatim: " \(kept.text)").bold().foregroundColor(Atelier.textPrimary)).menuNote()
            }
            if writing {
                TranslationField(text: kept?.text ?? "") { text in
                    writing = false
                    act("write", text)
                }
            }
        }
        .buttonStyle(PressScale())
        .onChange(of: row) { _ in writing = false }
    }

    private var choices: [KeptWord.Choice] { if case .choices(let list, _) = row { return list } else { return [] } }
    private var note: String? { if case .choices(_, let note) = row { return note } else { return nil } }
    private var old: [String] { if case .ask(let old) = row { return old } else { return [] } }

    private var tools: some View {
        HStack(spacing: 8) {
            Button {
                writing.toggle()
                act(writing ? "pen" : "unpen", "")
            } label: { MenuPill { Image(systemName: "pencil") } }
                .accessibilityLabel("Écrire ma traduction")
            if canAsk, !choices.isEmpty {
                Button { act("go", "") } label: { MenuPill { Image(systemName: "arrow.clockwise") } }.accessibilityLabel("Refaire")
            }
            if let kept, FrenchRow.isSingleWord(kept.text) {
                Button { act("book", "") } label: { MenuPill { Image(systemName: "book.closed") } }
                    .accessibilityLabel("Consulter le dictionnaire français")
            }
        }
    }

    /// Proposition et, dessous, la question qui l'a donnée.
    private func pill(_ text: String, _ source: String) -> some View {
        let selected = text == kept?.text && kept?.isFromAI == true // tapé par lui, le même mot de l'IA n'est pas choisi
        return Button { writing = false; act("pick", text) } label: {
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Text(verbatim: text).fontWeight(selected ? .semibold : .regular)
                    if selected { Image(systemName: "checkmark").font(Atelier.font(13, weight: .bold)) }
                }
                // La bulle laisse 332 points au menu : une longue expression se coupe au lieu d'en sortir.
                .font(Atelier.font(15)).foregroundStyle(Atelier.textPrimary).lineLimit(1).frame(maxWidth: 290)
                .padding(.horizontal, 14).padding(.vertical, 4).frame(minHeight: 34)
                .background(selected ? Atelier.Tint.ai.opacity(0.28) : Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(17)))
                .overlay(RoundedRectangle(cornerRadius: Atelier.corner(17)).strokeBorder(Atelier.Tint.ai.opacity(selected ? 1 : 0.45), lineWidth: Atelier.border(1)))
                Text(verbatim: source).font(Atelier.font(11)).foregroundStyle(Atelier.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif

/// Explication japonaise dans le menu « Traduire » : le texte à traduire ; sa traduction se pose dans la page.
struct FrenchTextLine: View {
    let title: String
    let text: String
    let state: FrenchText?
    let canAsk: Bool
    /// Demande la traduction, ou l'arrête.
    let translate: () -> Void

    private var note: String? {
        switch state {
        case .failed(let note): return note
        case .done(_, let note): return note
        default: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                SourceLabel(title: title, text: text)
                if state == .busy {
                    WaitingLabel()
                    Button(action: translate) { MenuPill { Image(systemName: "xmark") } }.accessibilityLabel("Annuler")
                } else if canAsk {
                    Button(action: translate) {
                        MenuPill {
                            switch state {
                            case .done: Image(systemName: "arrow.clockwise").accessibilityLabel("Refaire")
                            case .failed: Text("Réessayer")
                            default: Text("Traduire")
                            }
                        }
                    }
                }
            }
            // Le texte est dans la page, sous le dictionnaire, où ses mots se touchent.
            if case .done = state { Text("Traduite sous le dictionnaire.").menuNote() }
            if let note { Text(verbatim: note).menuNote() }
        }
        .buttonStyle(PressScale())
    }
}

/// Ce qui sera traduit, sur une ligne ; la flèche déroule le texte entier.
private struct SourceLabel: View {
    let title: String
    let text: String
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                (Text(verbatim: title).bold().foregroundColor(Atelier.textPrimary)
                    + Text(verbatim: text.isEmpty ? "" : " · \(open ? text : text.replacingOccurrences(of: "\n", with: " "))"))
                    .font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.leading)
                    .lineLimit(open ? nil : 1).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !text.isEmpty {
                    Image(systemName: "chevron.down").font(Atelier.font(11, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
            }
            .padding(.vertical, 12).contentShape(Rectangle())
        }
        .allowsHitTesting(!text.isEmpty)
    }
}

private struct WaitingLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Traduction…").font(Atelier.font(13)).foregroundStyle(Atelier.Tint.ai)
        }
        .frame(minHeight: 44)
    }
}

/// Petit bouton du menu « Traduire » : 34 points dessinés, 44 à toucher.
struct MenuPill<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content.font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.ai)
            .padding(.horizontal, 14).frame(minHeight: 34)
            .background(Atelier.Tint.ai.opacity(0.15), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// Saisie d'une traduction, clavier ouvert tout de suite.
struct TranslationField: View {
    @State var text: String
    let done: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Ta traduction", text: $text)
                .textInputAutocapitalization(.never).focused($focused).onSubmit(finish)
                .font(Atelier.font(16)).foregroundStyle(Atelier.textPrimary)
                .padding(.horizontal, 10).frame(minHeight: 44)
                .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(10)))
                .overlay(RoundedRectangle(cornerRadius: Atelier.corner(10)).strokeBorder(Atelier.Tint.ai, lineWidth: Atelier.border(1.5)))
            Button(action: finish) { MenuPill { Text("OK") } }
        }
        .padding(.bottom, 4)
        .onAppear { focused = true }
    }

    private func finish() { done(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
}

extension Text {
    /// Phrase du menu « Traduire » : raison, rappel ou erreur.
    func menuNote() -> some View {
        font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
    }
}
