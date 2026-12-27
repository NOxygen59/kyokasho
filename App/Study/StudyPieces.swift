// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import GrammarKit
import OCRKit
import ReaderCore
import ReviewKit
import StudyKit
import SwiftUI

/// Une fiche d'« Étudier » : mêmes titres, mêmes textes, mêmes liens pour une leçon, une tournure, un mot ou un kanji.
@MainActor
protocol StudyPage: View {}

extension StudyPage {
    func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
            content()
        }
        .padding(.top, 18).frame(maxWidth: .infinity, alignment: .leading)
    }

    func text(_ value: String) -> some View {
        Text(verbatim: value).font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    func note(_ value: String) -> some View {
        Text(verbatim: value).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
    }

    /// « Ｖ~~ます~~＋たい » : ます est barré, il tombe devant たい.
    func tag(_ value: String) -> some View {
        value.components(separatedBy: "~~").enumerated().reduce(Text(verbatim: "")) { $0 + Text(verbatim: $1.element).strikethrough($1.offset % 2 == 1) }
            .font(Atelier.font(15)).foregroundStyle(Atelier.textPrimary).padding(.horizontal, 12).padding(.vertical, 6)
            .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
    }

    func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Une autre fiche, en pilule.
    func chip(_ title: String, _ detail: String = "", _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(verbatim: title).font(Atelier.font(16, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                if !detail.isEmpty { Text(verbatim: detail).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1) }
            }
            .padding(.horizontal, 14).frame(minHeight: 44).background(Atelier.surfaceHigh, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Une phrase japonaise avec ses furigana ; toucher un mot ouvre sa fiche. `readings` : lectures imprimées dans le manuel, plus sûres que
/// celles de l'app.
struct StudySentenceText: View {
    let text: String
    var mark: Range<Int>?
    var readings: [ReadingCheck.Ruby]?
    var size = 20
    let onWord: (String) -> Void

    var body: some View {
        FuriganaTextView(page: OCRPage(engine: "", lines: [OCRLine(text: text, box: NormBox(x: 0, y: 0, w: 1, h: 1), charBoxes: [], measuredCharBoxes: false,
                                                                   vertical: false, confidence: 1)], durationMs: 0),
                         formatted: false, fontSize: size, marked: mark, readings: readings) { event in
            if case .open(let word, _, false) = event { onWord(word) }
        }
    }
}

/// Traduction à la demande par l'IA de l'iPad : le résultat, l'attente, ou le bouton et la raison d'un refus.
struct OnDeviceTranslation: StudyPage {
    let source: String
    var from = "ja"
    var label = String(localized: "Traduire")
    @ObservedObject private var grammar = GrammarModel.shared

    var body: some View {
        if let translation = grammar.translations[source] {
            Text("\(translation) (traduction de l'IA)").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        } else if grammar.translating == source {
            HStack(spacing: 8) { ProgressView().controlSize(.small); link(String(localized: "Arrêter")) { grammar.stopTranslation() } }
        } else {
            if let failure = grammar.translationNote, failure.sentence == source { note(failure.text) }
            link(label) { grammar.translate(source, from: from) }
        }
    }
}

/// La fiche d'un mot touché dans une phrase.
struct StudyLookup: View {
    struct Word: Identifiable {
        let id = UUID()
        let text: String
    }

    @StateObject private var session: LookupSession
    @EnvironmentObject private var review: ReviewModel
    @Environment(\.dismiss) private var dismiss
    let text: String
    var onAddCard: ((TermResult) -> String?)?
    let shelf: BookShelf?

    init(text: String, dictionary: DictionaryModel, onAddCard: ((TermResult) -> String?)?, shelf: BookShelf?) {
        self.shelf = shelf
        _session = StateObject(wrappedValue: LookupSession(dictionary: dictionary))
        self.text = text
        self.onAddCard = onAddCard
    }

    var body: some View {
        LookupPopup(session: session, added: review.keys, onAddCard: onAddCard, shelf: shelf, close: { dismiss() })
            .padding(Atelier.gap)
            .onAppear { session.start(text) }
            .task(id: session.currentTerms.map(\.id).joined(separator: ";")) { review.loadKeys(session.currentTerms.map(\.id)) }
    }
}
