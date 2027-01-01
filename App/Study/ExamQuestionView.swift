// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import StudyKit
import SwiftUI

extension ExamPart {
    var french: String {
        switch self {
        case .reading: return String(localized: "lire les kanjis")
        case .writing: return String(localized: "écrire en kanjis")
        case .word: return String(localized: "le bon mot")
        case .form: return String(localized: "la bonne tournure")
        case .order: return String(localized: "remettre dans l'ordre")
        }
    }
    /// Consigne du vrai examen.
    var instruction: String {
        switch self {
        case .reading: return "＿＿の言葉の読み方として最もよいものを選びなさい。"
        case .writing: return "＿＿の言葉を漢字で書くとき、最もよいものを選びなさい。"
        case .word, .form: return "（　　）に入れるのに最もよいものを選びなさい。"
        case .order: return "＿★＿に入る最もよいものを選びなさい。"
        }
    }
}

extension ExamQuestion {
    /// La phrase telle qu'elle est posée : jamais de furigana, ce serait la réponse.
    var asked: Text {
        let gap: Text
        switch part {
        case .reading: gap = Text(verbatim: right).underline()
        case .writing: gap = Text(verbatim: kana ?? choices[answer]).underline()
        case .word, .form: gap = Text(verbatim: "（　　　）")
        case .order: gap = Text(verbatim: " " + order.indices.map { $0 == Self.star ? "＿★＿" : "＿＿＿" }.joined(separator: " ") + " ")
        }
        return Text(verbatim: before) + gap + Text(verbatim: after)
    }

    /// La phrase d'origine, la partie demandée en couleur.
    func solved(_ tint: Color) -> Text {
        Text(verbatim: before) + Text(verbatim: right).foregroundColor(tint) + Text(verbatim: after)
    }

    private var letters: [Character] { Array(sentence.ja) }
    private var before: String { String(letters[..<zone.lowerBound]) }
    private var right: String { String(letters[zone]) }
    private var after: String { String(letters[zone.upperBound...]) }
}

/// Une question et ses quatre réponses. `isRevealed` : montre la bonne, et la traduction du manuel.
struct ExamQuestionView: StudyPage {
    let question: ExamQuestion
    let chosen: Int?
    var isRevealed = false
    let onChoose: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text(verbatim: question.part.japanese).font(.custom("HiraMinProN-W6", size: 19)).foregroundColor(Atelier.textPrimary)
                + Text(verbatim: "  " + question.part.french).font(Atelier.font(14)).foregroundColor(Atelier.textSecondary))
            Text(verbatim: question.part.instruction).font(.custom("HiraMinProN-W3", size: 16)).foregroundStyle(Atelier.textSecondary).padding(.top, 4)
            question.asked.font(.custom("HiraMinProN-W6", size: 27)).lineSpacing(12).foregroundStyle(Atelier.textPrimary)
                .fixedSize(horizontal: false, vertical: true).padding(.vertical, 26)
            // Sans elle, plusieurs réponses iraient souvent : « mon pays est le… », ou « il fait froid, on dirait » et « je me demande ».
            if question.isTranslated { note(question.sentence.translation).padding(.top, -20).padding(.bottom, 24) }
            VStack(spacing: 10) { ForEach(question.choices.indices, id: \.self, content: choice) }
            if isRevealed {
                question.solved(Atelier.Tint.japanese).font(.custom("HiraMinProN-W6", size: 20)).lineSpacing(8).foregroundStyle(Atelier.textPrimary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 20)
                if !question.isTranslated, !question.sentence.translation.isEmpty { note(question.sentence.translation) }
                note("\(question.sentence.title) · \(question.sentence.meaning)")
                AnswerTranslation(texts: [question.sentence.ja]).padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choice(_ index: Int) -> some View {
        let isWrong = isRevealed && index == chosen && index != question.answer
        return StudyChoice(index: index, answer: question.answer, chosen: chosen, isRevealed: isRevealed) { onChoose(index) } label: {
            Text(verbatim: question.choices[index]).font(.custom("HiraMinProN-W6", size: 21)).strikethrough(isWrong)
                .foregroundStyle(isRevealed && index != question.answer ? Atelier.textSecondary : Atelier.textPrimary).multilineTextAlignment(.leading)
        }
        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
    }
}

/// Une réponse à toucher, corrigée une fois `isRevealed`.
struct StudyChoice<Label: View>: View {
    let index: Int, answer: Int, chosen: Int?, isRevealed: Bool
    let onChoose: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        let isRight = isRevealed && index == answer, isWrong = isRevealed && index == chosen && !isRight
        // L'encre pour la bonne, la couleur pour l'erreur : dans un thème rouge, deux teintes du thème se confondraient.
        let tint = isRight ? Atelier.textPrimary : Atelier.Tint.japanese, isMarked = isRight || index == chosen
        Button { if !isRevealed { onChoose() } } label: {
            HStack(spacing: 14) {
                Text(verbatim: "\(index + 1)").font(Atelier.font(15, weight: .bold)).foregroundStyle(Atelier.textSecondary).frame(width: 20)
                label
                Spacer(minLength: 0)
                if isRight { Image(systemName: "checkmark").foregroundStyle(tint).accessibilityLabel("Bonne réponse") }
                if isWrong { Image(systemName: "xmark").foregroundStyle(tint).accessibilityLabel("Ta réponse") }
            }
            .font(Atelier.font(17, weight: .bold)).padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 58)
            .background(isMarked ? tint.opacity(isRight ? 0.08 : 0.18) : Atelier.surfaceHigh, in: shape)
            .overlay { if isMarked { shape.strokeBorder(tint, lineWidth: Atelier.border(isRight ? 2.5 : 1.5)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(index == chosen ? .isSelected : [])
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous) }
}

/// Des questions corrigées une par une : S'entraîner, Entraînement et Mes erreurs.
struct DrillView: View {
    let questions: [ExamQuestion]
    let onFinish: ([Int?]) -> Void
    @State private var index = 0
    @State private var answers: [Int?] = []

    var body: some View {
        let chosen = answers.indices.contains(index) ? answers[index] : nil, isRevealed = answers.count > index
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 6) {
                ForEach(questions.indices, id: \.self) { place in
                    Capsule().fill(color(place)).frame(height: 5)
                }
            }
            .accessibilityElement().accessibilityLabel("Question \(index + 1) sur \(questions.count)")
            if questions.indices.contains(index) {
                ExamQuestionView(question: questions[index], chosen: chosen, isRevealed: isRevealed) { answers.append($0) }.id(index)
                HStack {
                    if !isRevealed { Button("Je ne sais pas") { answers.append(nil) }.buttonStyle(.plain).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(minHeight: 44) }
                    Spacer()
                    Button(index + 1 == questions.count ? String(localized: "Voir le résultat") : String(localized: "Suivante")) {
                        if index + 1 == questions.count { onFinish(answers) } else { index += 1 }
                    }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).keyboardShortcut(.space, modifiers: [])
                    .disabled(!isRevealed).opacity(isRevealed ? 1 : 0)
                }
            }
        }
    }

    private func color(_ place: Int) -> Color {
        guard answers.indices.contains(place) else { return place == index ? Atelier.textTertiary : Atelier.surfaceHigh }
        return answers[place] == questions[place].answer ? Atelier.textPrimary : Atelier.Tint.japanese
    }
}
