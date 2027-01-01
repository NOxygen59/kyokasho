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

    @ViewBuilder func text(_ value: String) -> some View {
        if value.contains(where: Furigana.isKanji) {
            StudyRubyText(value).appContextMenu { Button { UIPasteboard.general.string = value } label: { Label("Copier", systemImage: "doc.on.doc") } }
        } else {
            Text(verbatim: value).font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Le titre d'une fiche. `reading` : celle du manuel, s'il la donne.
    func headline(_ title: String, _ reading: String = "", size: CGFloat = 32) -> some View {
        StudyRubyText(title, reading: reading, size: size, font: .custom("HiraMinProN-W6", size: size))
    }

    func note(_ value: String) -> some View {
        Text(verbatim: value).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
    }

    /// « Ｖ~~ます~~＋たい » : ます est barré, il tombe devant たい.
    func tag(_ value: String) -> some View {
        StudyRubyText(value, size: 15).padding(.horizontal, 12).padding(.vertical, 6)
            .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
    }

    func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Une autre fiche, en pilule. `reading` : `nil` pour un kanji seul, qui a plusieurs lectures ; vide quand l'app la cherche.
    func chip(_ title: String, _ detail: String = "", reading: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                if let reading { StudyRubyText(title, reading: reading, size: 16, font: Atelier.font(16, weight: .semibold)) } else {
                    Text(verbatim: title).font(Atelier.font(16, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                }
                if !detail.isEmpty { Text(verbatim: detail).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1) }
            }
            .padding(.horizontal, 14).frame(minHeight: 44).background(Atelier.surfaceHigh, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Une part de 0 à 1. Le nombre est toujours écrit à côté.
struct StudyBar: View {
    let share: Double
    /// À la suite, plus pâle : ce qui est commencé.
    var started = 0.0
    var tint = Atelier.Tint.japanese

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Atelier.surfaceHigh).overlay(alignment: .leading) {
                HStack(spacing: 0) {
                    Rectangle().fill(tint).frame(width: width(share, in: geo))
                    Rectangle().fill(tint.opacity(0.4)).frame(width: width(started, in: geo))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 8).accessibilityHidden(true)
    }

    /// Le premier mot d'une longue liste se voit déjà.
    private func width(_ part: Double, in geo: GeometryProxy) -> CGFloat { part > 0 ? max(4, geo.size.width * CGFloat(min(1, part))) : 0 }
}

/// Un titre, une construction ou une explication, avec la lecture au-dessus de ses kanjis. Passe à la ligne entre deux mots.
struct StudyRubyText: View {
    let text: String
    /// Lecture donnée par le manuel ou le dictionnaire, plus sûre que celle de l'app.
    var reading: String
    /// Lectures déjà posées ; vide : aucune à montrer.
    var given: [ReadingCheck.Ruby]?
    let size: CGFloat, font: Font
    /// L'analyseur se charge au lancement : ses lectures remplacent alors celles du système.
    @ObservedObject private var morphology = MorphologyService.shared

    init(_ text: String, reading: String = "", given: [ReadingCheck.Ruby]? = nil, size: CGFloat = 17, font: Font? = nil) {
        (self.text, self.reading, self.given, self.size, self.font) = (text, reading, given, size, font ?? Atelier.font(size))
    }

    private var rubies: [(range: Range<Int>, reading: String)] {
        let chars = Array(text)
        guard chars.contains(where: Furigana.isKanji) else { return [] }
        if let given { return given.map { ($0.range, $0.reading) } }
        if !reading.isEmpty, let given = ReadingCheck.rubies(text, reading: reading) {
            let kept = given.filter { chars[$0.range].contains(where: Furigana.isKanji) }.map { (range: $0.range, reading: $0.reading) }
            if chars.indices.allSatisfy({ index in !Furigana.isKanji(chars[index]) || kept.contains { $0.range.contains(index) } }) { return kept }
        }
        return Furigana.labelRubies(text).map { ($0.range, $0.reading) }
    }

    var body: some View {
        RubyLines {
            ForEach(Array(Furigana.words(text, rubies).enumerated()), id: \.offset) { _, word in
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    ForEach(Array(word.enumerated()), id: \.offset) { _, piece in
                        VStack(spacing: 0) {
                            if !piece.reading.isEmpty {
                                Text(verbatim: piece.reading).font(.custom("HiraginoSans-W3", fixedSize: max(9, Atelier.scaled(size) * 0.5))).foregroundStyle(Atelier.textTertiary)
                            }
                            Text(verbatim: piece.text).strikethrough(piece.isStruck).font(font).foregroundStyle(Atelier.textPrimary)
                        }
                    }
                }
                .lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: text.replacingOccurrences(of: "~~", with: "")))
    }
}

/// Des mots à la suite, sur une même ligne d'écriture ; une ligne sans lecture garde sa hauteur normale.
struct RubyLines: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { lines(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, lines(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    /// Un texte posé à côté s'aligne sur l'écriture, pas sur le bas des lectures.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        let baselines = lines(bounds.width, subviews).baselines
        return (guide == .firstTextBaseline ? baselines.first : guide == .lastTextBaseline ? baselines.last : nil).map { bounds.minY + $0 }
    }

    private func lines(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], baselines: [CGFloat], size: CGSize) {
        let sizes = subviews.map { $0.dimensions(in: .unspecified) }
        var points: [CGPoint] = [], baselines: [CGFloat] = [], line: [Int] = [], x: CGFloat = 0, y: CGFloat = 0, widest: CGFloat = 0
        func close() {
            let rise = line.map { sizes[$0][.lastTextBaseline] }.max() ?? 0
            baselines.append(y + rise)
            for index in line { points[index].y = y + rise - sizes[index][.lastTextBaseline] }
            y += rise + (line.map { sizes[$0].height - sizes[$0][.lastTextBaseline] }.max() ?? 0)
            (line, x) = ([], 0)
        }
        for index in sizes.indices {
            // Demi-point : la largeur rendue par le premier calcul revient arrondie.
            if x > 0, x + sizes[index].width > width + 0.5 { close() }
            points.append(CGPoint(x: x, y: 0))
            line.append(index)
            x += sizes[index].width
            widest = max(widest, x)
        }
        close()
        return (points, baselines, CGSize(width: widest, height: y))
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
                         formatted: false, fontSize: size, marked: mark, readings: readings.map { [$0] }) { event in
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

/// « Traduire » d'une réponse, comme dans la fiche d'un mot : replié, et l'ouvrir ne lance rien (demande de NOxygen59, 01/01/2027). À ne poser
/// qu'avec une réponse montrée. `texts` : plusieurs morceaux se lisent l'un sous l'autre, chacun avec son français.
struct AnswerTranslation: StudyPage {
    let texts: [String]
    @ObservedObject private var grammar = GrammarModel.shared
    @State private var isOpen = false

    private var missing: [String] { texts.filter { grammar.translations[$0] == nil } }
    private var isBusy: Bool { grammar.translating.map(texts.contains) ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "character.bubble")
                    Text("Traduire")
                    Spacer(minLength: 0)
                    if !isOpen, isBusy { ProgressView().controlSize(.small) }
                    Image(systemName: "chevron.down").font(Atelier.font(13, weight: .semibold)).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.ai).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(isOpen ? Text("Ouvert") : Text("Replié"))
            if isOpen { opened.padding(.bottom, 10) }
        }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Atelier.Tint.ai.opacity(0.08), in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
    }

    private var opened: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(texts.enumerated()), id: \.offset) { _, value in
                if let french = grammar.translations[value] {
                    VStack(alignment: .leading, spacing: 4) {
                        // Un seul morceau : son japonais est juste au-dessus.
                        if texts.count > 1 { Text(verbatim: value).font(.custom("HiraMinProN-W3", size: 16)).foregroundStyle(Atelier.textSecondary) }
                        Text(verbatim: french).font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary).textSelection(.enabled)
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let failure = grammar.translationNote, texts.contains(failure.sentence) { Text(verbatim: failure.text).menuNote() }
            HStack(spacing: 10) {
                if isBusy {
                    ProgressView().controlSize(.small)
                    Button { grammar.stopTranslation() } label: { MenuPill { Text("Arrêter") } }
                } else if missing.isEmpty {
                    Button { grammar.translate(texts) } label: { MenuPill { Image(systemName: "arrow.clockwise").accessibilityLabel("Refaire") } }
                    Text("Traduit par l'IA de l'iPad : elle peut se tromper.").menuNote()
                } else {
                    Button { grammar.translate(missing) } label: { MenuPill { missing.count == texts.count ? Text("Traduire") : Text("Continuer") } }
                }
            }
            .buttonStyle(.plain)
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
            .onAppear { session.start(text) }
            .task(id: session.currentTerms.map(\.id).joined(separator: ";")) { review.loadKeys(session.currentTerms.map(\.id)) }
    }
}

struct StudyListPill: View {
    let title: String, isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title).font(Atelier.font(15, weight: .semibold)).padding(.horizontal, 16).frame(minHeight: 44)
                .foregroundStyle(isOn ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                .background(isOn ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Met un mot dans les révisions, ou dit qu'il y est.
struct StudyAddButton: View {
    let isAdded: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isAdded ? "checkmark" : "plus").font(Atelier.font(17, weight: .semibold)).frame(width: 44, height: 44)
                .foregroundStyle(isAdded ? Atelier.onAccentInk.opacity(0.85) : Atelier.Tint.japanese)
                .background(isAdded ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Circle()).contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(isAdded ? String(localized: "Déjà en révision") : String(localized: "Ajouter aux révisions"))
    }
}
