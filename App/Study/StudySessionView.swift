// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import ReaderCore
import StudyKit
import SwiftUI

/// Une séance, seule à l'écran : découvrir, retrouver le sens, retrouver le japonais, puis le bilan. Rien n'entre dans les révisions sans
/// « Ajouter à mes révisions ».
struct StudySessionView: View {
    let session: StudySession
    let onClose: () -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @EnvironmentObject private var review: ReviewModel
    @State private var drill: StudyDrill
    @State private var isShown = false
    /// Neuve à chaque carte : une feuille ne garde pas les traits de la précédente.
    @State private var pad = WritingPad()
    @State private var busy = false
    @State private var error: String?

    init(session: StudySession, onClose: @escaping () -> Void) {
        (self.session, self.onClose) = (session, onClose)
        _drill = State(initialValue: StudyDrill(session.entries.map(\.id), from: session.isFree ? .meaning : .discover))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                StudyBackButton(title: String(localized: "Arrêter"), action: onClose).fixedSize().opacity(drill.step == nil ? 0 : 1).disabled(drill.step == nil)
                Spacer(minLength: 0)
                steps
                Spacer(minLength: 0)
                Text("Reste \(drill.queue.count)").font(Atelier.font(15).monospacedDigit()).foregroundStyle(Atelier.textSecondary).fixedSize().opacity(drill.step == nil ? 0 : 1)
            }
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 18) {
                        if let step = drill.step, let entry = session.entries.first(where: { $0.id == drill.current }) { card(entry, step, geo.size) } else { summary }
                    }
                    .padding(28).frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
            .atelierPanel()
        }
        .frame(maxWidth: 980).frame(maxWidth: .infinity)
    }

    private var steps: some View {
        HStack(spacing: 8) {
            ForEach(StudyDrill.Step.allCases, id: \.self) { step in
                let isOn = step == drill.step
                Text(verbatim: name(step)).font(Atelier.font(14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 12).frame(minHeight: 36)
                    .foregroundStyle(isOn ? Atelier.onAccentInk.opacity(0.85) : Atelier.textSecondary)
                    .background(isOn ? Atelier.Tint.japanese : Atelier.surfaceHigh, in: Capsule()).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func name(_ step: StudyDrill.Step) -> String {
        switch step {
        case .discover: return String(localized: "Découvrir")
        case .meaning: return String(localized: "Retrouver le sens")
        case .japanese: return String(localized: "Retrouver le japonais")
        }
    }

    // MARK: - Une carte

    /// Une tournure ou une phrase ne tient pas dans des cases.
    private func isWritten(_ entry: StudyCatalogue.Entry) -> Bool { session.course.door != .grammar && entry.word.count <= 6 }

    @ViewBuilder private func card(_ entry: StudyCatalogue.Entry, _ step: StudyDrill.Step, _ size: CGSize) -> some View {
        switch step {
        case .discover:
            answer(entry, size)
            if isWritten(entry) {
                writing(entry, size)
                Text("Tu peux l'écrire au Pencil pour mieux le retenir.").font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
            }
            main(String(localized: "Suivant")) { go { $0.pass() } }
        case .meaning:
            if isShown { answer(entry, size); verdict } else {
                japanese(entry, size, reading: "")
                hint(entry.isKanji || !entry.word.contains(where: Furigana.isKanji) || session.course.door == .grammar
                     ? String(localized: "Qu'est-ce que ça veut dire ?") : String(localized: "Comment ça se lit, et qu'est-ce que ça veut dire ?"))
                main(String(localized: "Montrer la réponse")) { isShown = true }
            }
        case .japanese:
            if isShown { answer(entry, size) } else {
                meaning(entry, 30)
                hint(isWritten(entry) ? String(localized: "Dis-le ou écris-le en japonais.") : String(localized: "Dis-le en japonais."))
            }
            // Ce qu'il a écrit reste sous la réponse, pour comparer.
            if isWritten(entry) { writing(entry, size) }
            if isShown { verdict } else { main(String(localized: "Montrer la réponse")) { isShown = true } }
        }
    }

    @ViewBuilder private func answer(_ entry: StudyCatalogue.Entry, _ size: CGSize) -> some View {
        japanese(entry, size, reading: entry.reading)
        meaning(entry, 24)
    }

    private func japanese(_ entry: StudyCatalogue.Entry, _ size: CGSize, reading: String) -> some View {
        VStack(spacing: 8) {
            let side: CGFloat = entry.word.count > 8 ? 34 : entry.word.count > 4 ? 48 : 68
            if !entry.isKanji, !reading.isEmpty, entry.word.contains(where: Furigana.isKanji) { FuriganaWord(entry.word, reading, size: side, within: max(200, size.width - 80), dictionary) } else {
                Text(verbatim: entry.word).font(.custom("HiraginoSans-W6", size: side)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center)
            }
            if entry.isKanji, !reading.isEmpty { Text(verbatim: reading).font(.custom("HiraginoSans-W3", size: 18)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center) }
        }
    }

    private func meaning(_ entry: StudyCatalogue.Entry, _ size: CGFloat) -> some View {
        VStack(spacing: 4) {
            if entry.french.isEmpty { Text("en anglais").font(Atelier.font(13)).foregroundStyle(Atelier.textTertiary) }
            Text(verbatim: entry.meaning).font(Atelier.font(size)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func writing(_ entry: StudyCatalogue.Entry, _ size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 12) {
            WritingSheet(pad: pad, page: nil, boxes: max(1, entry.word.count), fingerDraws: app.drawWithFinger).id(pad.id)
            WritingEraser(pad: pad)
        }
        .frame(maxHeight: min(200, size.height * 0.34))
    }

    private func hint(_ text: String) -> some View { Text(verbatim: text).font(Atelier.font(17)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center) }

    private func main(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(verbatim: title).frame(minWidth: 220, minHeight: 36) }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy)
    }

    private func second(_ title: String, _ action: @escaping () -> Void) -> some View {
        NewLayoutPillButton(icon: nil, title: title, large: true, selectable: false, action: action).background(Atelier.surfaceHigh, in: Capsule()).disabled(busy)
    }

    private var verdict: some View {
        HStack(spacing: 14) {
            second(String(localized: "À refaire")) { go { $0.miss() } }
            main(String(localized: "J'avais trouvé")) { go { $0.pass() } }
        }
    }

    private func go(_ change: (inout StudyDrill) -> Void) {
        change(&drill)
        isShown = false
        pad = WritingPad()
    }

    // MARK: - Bilan

    @ViewBuilder private var summary: some View {
        let asked = session.entries.filter { drill.ids.contains($0.id) }
        Text("\(asked.count - drill.missed.count) sur \(asked.count) du premier coup").font(Atelier.display(28)).foregroundStyle(Atelier.textPrimary)
        VStack(spacing: 0) {
            ForEach(asked) { entry in
                let isMissed = drill.missed.contains(entry.id)
                HStack(spacing: 14) {
                    FuriganaWord(entry.word, entry.isKanji ? "" : entry.reading, size: 20, within: 220, dictionary)
                    Text(verbatim: entry.meaning).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Text(isMissed ? "À retravailler" : "Retrouvé").font(Atelier.font(14, weight: isMissed ? .bold : .regular)).foregroundStyle(isMissed ? Atelier.Tint.japanese : Atelier.textSecondary)
                }
                .frame(minHeight: 56)
                Rectangle().fill(Atelier.hairline).frame(height: 1)
            }
        }
        .frame(maxWidth: 680)
        hint(session.isFree ? String(localized: "Entraînement libre : tes révisions ne changent pas.") : String(localized: "Ajoutés à tes révisions, ils te seront redemandés au bon moment."))
        if let error { Text(verbatim: error).font(Atelier.font(14)).foregroundStyle(.red) }
        HStack(spacing: 14) {
            if !drill.missed.isEmpty {
                second(String(localized: "Reprendre mes erreurs")) { go { drill in drill = StudyDrill(drill.ids.filter(drill.missed.contains), from: .meaning) } }
            }
            if session.isFree { main(String(localized: "Terminer"), onClose) } else {
                second(String(localized: "Plus tard"), onClose)
                main(String(localized: "Ajouter à mes révisions"), add)
            }
        }
    }

    private func add() {
        busy = true
        error = nil
        Task {
            do {
                try await StudyCourses.shared.add(session.entries, of: session.course, app, review)
                onClose()
            } catch { self.error = String(localized: "Ajout impossible : \(error.localizedDescription)") }
            busy = false
        }
    }
}
