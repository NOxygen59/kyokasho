// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GLMOCRKit
import OCRKit
import SwiftUI
import UIKit

/// Le traducteur hors ligne (maquette validée le 26/12/2026) : texte à gauche, traduction à droite, langues du modèle dessous.
/// Un texte japonais montre toujours ses furigana, et chaque mot ouvre sa fiche.
struct TranslatorView: View {
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var translator = TextTranslator.shared
    @ObservedObject private var speech = ChatSpeech.shared
    @StateObject private var session: LookupSession
    @State private var showEntry = false
    @State private var showSaved = false
    @State private var copied = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    var onAddCard: ((TermResult) -> String?)?
    var shelf: BookShelf?

    init(dictionary: DictionaryModel, shelf: BookShelf? = nil, onAddCard: ((TermResult) -> String?)? = nil) {
        _session = StateObject(wrappedValue: LookupSession(dictionary: dictionary))
        self.onAddCard = onAddCard
        self.shelf = shelf
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            HStack(spacing: 8) {
                sourceBox
                NewLayoutIconButton(icon: "arrow.left.arrow.right", label: String(localized: "Inverser les langues"), filled: true) { translator.swap() }
                resultBox
            }
            // Pendant la frappe, la place va au texte.
            if !typing { languages.frame(maxHeight: 280) }
        }
        .padding(Atelier.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { GridBackground() }
        .onChange(of: translator.text) { if $0.count > TextTranslation.maxLength { translator.text = String($0.prefix(TextTranslation.maxLength)) } }
        // iPadOS coupe l'app si le processeur graphique travaille en arrière-plan.
        .onChange(of: scenePhase) { if $0 == .background { translator.stop() } }
        .onDisappear { translator.stop() }
        .task(id: session.currentTerms.map(\.id).joined(separator: ";")) { review.loadKeys(session.currentTerms.map(\.id)) }
        .sheet(isPresented: $showEntry, onDismiss: { session.clear() }) {
            LookupPopup(session: session, added: review.keys, onAddCard: onAddCard, shelf: shelf, close: { showEntry = false })
                .padding(Atelier.gap)
                .environmentObject(dictionary).environmentObject(review)
                .preferredColorScheme(Theme.current.colorScheme)
                .atelierSheet()
        }
        .sheet(isPresented: $showSaved) { SavedTranslationsView().preferredColorScheme(Theme.current.colorScheme) }
    }

    private var header: some View {
        HStack(spacing: Atelier.gap) {
            NewLayoutRoundButton(icon: "books.vertical", label: String(localized: "Bibliothèque")) { dismiss() }
            HStack(spacing: 7) {
                ForEach(PageTranslator.models, id: \.id) { spec in
                    let on = spec.id == translator.model.id
                    Button { translator.choose(spec) } label: {
                        Text(verbatim: spec.id == ModelSpec.hymt3.id ? "Hy-MT3" : "Qwen").font(Atelier.font(15, weight: .semibold))
                            .padding(.horizontal, 18).frame(minHeight: 44)
                            .foregroundStyle(on ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                            .background(on ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text("Hors ligne, rien n'est envoyé").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
            NewLayoutPillButton(icon: "star", title: String(localized: "Gardées"), selectable: false) { showSaved = true }
        }
    }

    // MARK: - Les deux cadres

    private var sourceBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                languageMenu(translator.from, label: String(localized: "Langue du texte")) { translator.chooseSource($0) }
                Spacer()
                if !translator.text.isEmpty {
                    icon("xmark", String(localized: "Effacer")) { translator.clear() }
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $translator.text)
                    .scrollContentBackground(.hidden).focused($typing)
                    .font(translator.from.id == "ja" ? Atelier.jpFont(scale: 1.2) : Atelier.font(20)).foregroundStyle(Atelier.textPrimary)
                    .environment(\.layoutDirection, translator.from.direction)
                if translator.text.isEmpty {
                    Text("Écris ou colle ton texte ici").font(Atelier.font(20)).foregroundStyle(Atelier.textTertiary)
                        .padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                }
            }
            // Le champ de saisie ne sait pas montrer de furigana : hors frappe, le texte revient dessous, avec ses mots à toucher.
            if translator.from.id == "ja", !empty, !typing {
                Rectangle().fill(Atelier.hairline).frame(height: 1)
                ScrollView { japanese(translator.text) }
            }
            HStack {
                Text(verbatim: "\(translator.text.count) / \(TextTranslation.maxLength)").font(Atelier.font(12).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                Spacer()
                Button {
                    typing = false
                    if translator.busy { translator.stop() } else { translator.translate() }
                } label: {
                    if translator.busy { Text("Arrêter") } else { Text("Traduire") }
                }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
                .keyboardShortcut(.return, modifiers: .command)
                // Texte effacé pendant le calcul : « Arrêter » répond encore.
                .disabled(empty && !translator.busy).opacity(empty && !translator.busy ? 0.5 : 1)
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).atelierPanel()
    }

    private var empty: Bool { translator.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var resultBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                languageMenu(translator.to, label: String(localized: "Langue de la traduction")) { translator.chooseTarget($0) }
                Spacer()
                if finished {
                    icon(translator.isSaved ? "star.fill" : "star", String(localized: "Garder la traduction"), on: translator.isSaved) { translator.toggleSaved() }
                }
            }
            // Hors du défilement : sous un long texte, « Traduction incomplète » ne se verrait pas.
            if let note = translator.note { Text(verbatim: note).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if translator.to.id == "ja", finished {
                        japanese(translator.result)
                    } else if !translator.result.isEmpty {
                        Text(verbatim: translator.result).font(Atelier.font(20)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .environment(\.layoutDirection, translator.to.direction)
                    }
                    if translator.busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Traduction…").font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                        }
                    }
                }
                .padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
            if finished {
                HStack(spacing: 4) {
                    if translator.to.id == "ja" { Text("Touche un mot pour ouvrir sa fiche").font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary) }
                    Spacer()
                    icon(speech.speakingKey == Self.speechKey ? "stop.fill" : "speaker.wave.2", String(localized: "Écouter")) {
                        speech.toggle(translator.result, key: Self.speechKey, language: translator.to.voice)
                    }
                    icon(copied ? "checkmark" : "doc.on.doc", String(localized: "Copier la traduction")) {
                        UIPasteboard.general.string = translator.result
                        copied = true
                    }
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copied = false
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).atelierPanel()
    }

    private static let speechKey = "translator"
    private var finished: Bool { translator.isComplete }

    private func japanese(_ text: String) -> some View {
        FuriganaTextView(page: OCRPage(engine: "", lines: text.split(whereSeparator: \.isNewline).map {
            OCRLine(text: String($0), box: NormBox(x: 0, y: 0, w: 1, h: 1), charBoxes: [], measuredCharBoxes: false, vertical: false, confidence: 1)
        }, durationMs: 0), formatted: false, fontSize: 22) { event in
            guard case .open(let word, _, false) = event else { return }
            session.start(word)
            showEntry = true
        }
    }

    private func icon(_ name: String, _ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(Atelier.font(17, weight: .medium)).foregroundStyle(on ? Atelier.Tint.japanese : Atelier.textSecondary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScale()).accessibilityLabel(label)
    }

    // MARK: - Langues

    private func languageMenu(_ current: SpokenLanguage, label: String, choose: @escaping (SpokenLanguage) -> Void) -> some View {
        Menu {
            ForEach(translator.languages) { language in
                Button { choose(language) } label: {
                    let title = "\(language.title) · ≈ \(language.level(translator.model.id) ?? 0) %"
                    if language == current { Label(title, systemImage: "checkmark") } else { Text(verbatim: title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: current.title).font(Atelier.font(17, weight: .semibold))
                Image(systemName: "chevron.down").font(Atelier.font(12, weight: .semibold))
            }
            .foregroundStyle(Atelier.textPrimary).frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("\(label), \(current.title)")
    }

    private var languages: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Langues de ce modèle. Niveau approximatif, mesuré sur dix phrases par langue. Touche une langue pour traduire vers elle.")
                .font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 18)], spacing: 0) {
                    ForEach(translator.languages) { language in
                        let on = language == translator.to
                        Button { translator.chooseTarget(language) } label: {
                            HStack {
                                Text(verbatim: language.title).font(Atelier.font(15, weight: on ? .semibold : .regular))
                                    .foregroundStyle(on ? Atelier.Tint.japanese : Atelier.textPrimary).lineLimit(1)
                                Spacer()
                                Text(verbatim: "≈ \(language.level(translator.model.id) ?? 0) %").font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                            .overlay(alignment: .top) { Rectangle().fill(Atelier.hairline).frame(height: 1) }
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .padding(16).atelierPanel()
    }
}

/// Traductions gardées d'une étoile : toucher en rouvre une, glisser l'efface.
private struct SavedTranslationsView: View {
    @ObservedObject private var translator = TextTranslator.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ThemedList {
                if translator.saved.isEmpty {
                    Text("Touche l'étoile d'une traduction pour la garder ici.").foregroundStyle(Atelier.textSecondary)
                }
                ForEach(translator.saved) { item in
                    Button {
                        translator.show(item)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.text).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary).lineLimit(2)
                            Text(verbatim: item.result).font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Supprimer", role: .destructive) { translator.remove(item) }.tint(.red) }
                }
            }
            .navigationTitle("Traductions gardées").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}

private extension SpokenLanguage {
    var direction: LayoutDirection { NSLocale.characterDirection(forLanguage: id) == .rightToLeft ? .rightToLeft : .leftToRight }
    /// Voix d'iPadOS : elle attend une région pour quelques langues.
    var voice: String { ["fr": "fr-FR", "ja": "ja-JP", "en": "en-US", "zh-Hans": "zh-CN", "zh-Hant": "zh-TW", "yue": "zh-HK"][id] ?? id }
}
