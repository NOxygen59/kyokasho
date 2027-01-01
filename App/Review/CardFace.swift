// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import ReaderCore
import ReviewKit
import SwiftUI
import YomitanKit

/// La carte « qui grandit » (choix de NOxygen59, 31/12/2026) : une carte à anneau aux couleurs du thème, une seule question, et au dos le mot, un
/// sens et une phrase. Le reste de la carte est sous « Plus ».
struct CardFace: View {
    let card: StudyCard
    /// Les champs à montrer : une carte de grammaire change de phrase à chaque révision.
    private let fields: [String: String]
    private let isGrammar: Bool, steps: [CardStep], step: CardStep, sentence: CardSentence, rubies: [CardSentence.Ruby]
    let remaining: Int
    let showAnswer: Bool
    /// Ce qu'il écrit pour cette question.
    let pad: WritingPad
    let reveal: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var review: ReviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Repliée, dépliée ou en fenêtre : gardé d'une séance à l'autre.
    @AppStorage(ReviewScreen.writingKey) private var writing = WritingPlace.folded
    @State private var meaning: String?
    @State private var written: UIImage?
    @State private var sound = CardSound()

    init(card: StudyCard, writes: Bool, remaining: Int, showAnswer: Bool, pad: WritingPad, reveal: @escaping () -> Void) {
        (self.card, self.remaining, self.showAnswer, self.pad, self.reveal) = (card, remaining, showAnswer, pad, reveal)
        fields = GrammarCard.shown(card)
        isGrammar = GrammarCard.isGrammar(card)
        steps = CardStep.steps(of: card, writes: writes)
        step = CardStep.of(card, writes: writes)
        let word = fields["Mot"] ?? ""
        // Une carte du lexique n'a pas de gras quand sa phrase conjugue le mot.
        sentence = CardSentence(fields["Phrase"] ?? "", furigana: isGrammar) { WordExamples.canBeFound(word) ? WordExamples.place(of: word, in: $0) : nil }
        let chars = Array(sentence.text)
        rubies = isGrammar ? sentence.rubies : ReaderCore.Furigana.rubies(for: sentence.text).filter { chars[$0.range].contains(where: ReaderCore.Furigana.isKanji) }
            .map { .init(range: $0.range, reading: $0.reading) }
    }

    /// La carte et ses boutons ont la même largeur.
    static func width(in available: CGFloat) -> CGFloat { min(max(0, available - 72), 820) }

    private var word: String { fields["Mot"] ?? "" }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: Self.width(in: geo.size.width), height: min(max(0, geo.size.height - 24), 560)), inner = max(0, size.width - 56 - leading(size.width))
            Flip(angle: showAnswer ? 180 : 0, front: side(fits: step == .write, leading: leading(size.width), bottom: bottom(size.width)) { question(inner, size.height) },
                 back: side(fits: false, leading: leading(size.width), bottom: bottom(size.width)) { answer(inner) })
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: showAnswer)
                .frame(width: size.width, height: size.height)
                .background { pile }
                .overlay(alignment: .leading) { ring }
                .contentShape(Rectangle())
                .onTapGesture { if !showAnswer, step != .write { reveal() } }
                // Hors de la carte qui se retourne : ce qui est écrit reste à côté de la réponse. À l'étape 書, la carte a déjà ses cases.
                .overlay(alignment: .bottomLeading) {
                    if offersCorner(size.width) { WritingCorner(place: $writing, pad: pad, page: nil, isOnCard: true, fingerDraws: model.drawWithFinger).padding(18) }
                }
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .onAppear { if showAnswer { showWriting() } }
        .task { meaning = await foundMeaning() }
        .onChange(of: showAnswer) { shown in
            guard shown else { return }
            showWriting()
            if let name = CardHTML.sounds(in: fields["Audio"] ?? "").first { sound.play(name, in: review.store.mediaRoot) }
        }
        // PencilKit livre parfois le dernier trait après « Montrer la réponse ».
        .onReceive(pad.changed) { if showAnswer { showWriting() } }
        .onDisappear { sound.stop() }
    }

    private func offersCorner(_ width: CGFloat) -> Bool { step != .write && width >= WritingCorner.minimumCard }

    /// Marge à gauche du texte : le coin déplié ne cache rien.
    private func leading(_ width: CGFloat) -> CGFloat { offersCorner(width) && writing == .corner ? WritingCorner.margin : 56 }

    /// Marge en bas : un long texte s'arrête au-dessus du bouton « Écrire ».
    private func bottom(_ width: CGFloat) -> CGFloat { offersCorner(width) && writing == .folded ? WritingCorner.foldedMargin : 28 }

    private func showWriting() { if step == .write { written = pad.picture(boxes: word.count) } }

    // MARK: - Devant

    @ViewBuilder private func question(_ width: CGFloat, _ height: CGFloat) -> some View {
        switch step {
        case .recognize:
            if isGrammar {
                hint(String(localized: "Que veut dire la partie en couleur ?"))
                phrase(34, hidesMark: false)
            } else {
                hint(String(localized: "Que veut dire ce mot ?"))
                bareWord(width)
            }
        case .read:
            if sentence.asksReading(of: word, fields["Lecture"] ?? "", rubies: rubies) {
                hint(String(localized: "Comment se lit la partie en couleur ?"))
                phrase(34, hidesMark: true)
            } else {
                hint(String(localized: "Comment se lit ce mot ?"))
                bareWord(width)
            }
        case .write:
            hint(String(localized: "Écris-le à la main."))
            // La lecture est donnée : sans elle, plusieurs mots conviendraient au même sens.
            Text(verbatim: fields["Lecture"] ?? "").font(.custom("HiraMinProN-W6", fixedSize: 26)).foregroundStyle(Atelier.textPrimary)
            sense(20)
            HStack(alignment: .top, spacing: 12) {
                WritingSheet(pad: pad, page: nil, boxes: word.count, fingerDraws: model.drawWithFinger)
                WritingEraser(pad: pad)
            }
            .frame(maxHeight: min(210, height * 0.42))
        }
    }

    // MARK: - Dos

    @ViewBuilder private func answer(_ width: CGFloat) -> some View {
        if isGrammar {
            phrase(30, hidesMark: false)
            if let translation = text("Traduction") { Text(verbatim: translation).font(Atelier.font(17)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center) }
            Text(verbatim: text("Tournure") ?? "").font(Atelier.font(26, weight: .bold)).foregroundStyle(Atelier.Tint.japanese).multilineTextAlignment(.center)
            Text(verbatim: text("Sens") ?? "").font(Atelier.font(22, weight: .semibold)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center)
        } else {
            voiced(width)
            sense(28)
            if step == .write { comparison(width) }
            if !sentence.text.isEmpty {
                // Le mot vient d'être montré avec sa lecture ; un kanji seul en a plusieurs, la phrase dit laquelle.
                phrase(26, hidesMark: sentence.mark?.count != 1)
            }
            if let translation = text("Traduction") { Text(verbatim: translation).font(Atelier.font(16)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center) } else if !sentence.text.isEmpty { AnswerTranslation(texts: [sentence.text]) }
        }
    }

    /// Le mot, sa lecture et son accent : ceux de la carte d'abord, elle a pu être corrigée à la main.
    private func voiced(_ width: CGFloat) -> some View {
        let reading = fields["Lecture"] ?? "", field = fields["Furigana"] ?? "", own = ReviewKit.Furigana.parse(field, for: word, reading)
        let segments = own?.map { JapaneseText.FuriganaSegment($0.0, $0.1) } ?? JapaneseText.distributeFurigana(word, reading)
        // Des furigana d'avant une correction : l'accent de la carte est aussi celui d'avant.
        let known = own == nil && !field.isEmpty ? [] : PitchLine.numbers(fields["Accent"] ?? "")
        let accent = model.dictionary.profile.display.showPitch ? known.flatMap { $0.first ?? model.dictionary.downsteps(word, reading).first } : nil
        return FuriganaWord(expression: word, segments: segments, size: FuriganaWord.fitting(68, segments, within: width), font: "HiraMinProN-W6", accent: accent)
    }

    private func comparison(_ width: CGFloat) -> some View {
        // Côte à côte tant que les cases restent lisibles, sinon l'une sous l'autre : les deux tiennent sur la carte.
        let count = word.count, ratio = WritingBoxes.ratio(count), half = (width - 28) / 2 / ratio, isWide = half >= 84, side = min(isWide ? half : width / ratio, isWide ? 130 : 68)
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 14))
        let mine = VStack(spacing: 6) {
            hint(String(localized: "Ton écriture"))
            WritingBoxes(count: count).overlay { if let written { Image(uiImage: written).resizable() } }.frame(width: side * ratio, height: side)
        }
        let model = VStack(spacing: 6) {
            hint(String(localized: "Le modèle"))
            WritingBoxes(count: count, model: word).frame(width: side * ratio, height: side)
        }
        return layout {
            if written != nil { mine }
            model
        }
    }

    // MARK: - Morceaux

    private func hint(_ text: String) -> some View {
        Text(verbatim: text).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
    }

    private func bareWord(_ width: CGFloat) -> some View {
        Text(verbatim: word).font(.custom("HiraMinProN-W6", fixedSize: min(88, width / CGFloat(max(1, word.count))))).foregroundStyle(Atelier.textPrimary).lineLimit(1)
    }

    private func sense(_ size: CGFloat) -> some View {
        Text(verbatim: meaning ?? " ").font(Atelier.font(size, weight: .bold)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center).lineLimit(3)
    }

    private func phrase(_ size: CGFloat, hidesMark: Bool) -> some View {
        let shown = hidesMark ? sentence.withoutAnswer(rubies) : rubies
        return RubyLines {
            ForEach(Array(sentence.units(shown).enumerated()), id: \.offset) { _, unit in
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    ForEach(Array(unit.enumerated()), id: \.offset) { _, piece in
                        VStack(spacing: 0) {
                            if !piece.reading.isEmpty { Text(verbatim: piece.reading).font(.custom("HiraginoSans-W3", fixedSize: size * 0.42)).foregroundStyle(Atelier.textTertiary) }
                            Text(verbatim: piece.text).font(.custom("HiraMinProN-W6", fixedSize: size)).foregroundStyle(piece.isMarked ? Atelier.Tint.japanese : Atelier.textPrimary)
                        }
                    }
                }
                .lineLimit(1).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: sentence.text))
    }

    /// Un champ, qui est du HTML, en texte simple.
    private func text(_ field: String) -> String? {
        let text = CardTemplate.oneLine(fields[field] ?? "")
        return text.isEmpty ? nil : text
    }

    // MARK: - La carte

    /// `fits` : la zone d'écriture prend la place qui reste ; ailleurs, un contenu trop long défile.
    private func side<Content: View>(fits: Bool, leading: CGFloat, bottom: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous)
        let inner = VStack(spacing: 18, content: content).padding(.leading, leading).padding(.trailing, 56).padding(.top, steps.count > 1 ? 64 : 28).padding(.bottom, bottom).frame(maxWidth: .infinity)
        return Group {
            if fits { inner } else { ViewThatFits(in: .vertical) { inner; ScrollView { inner } } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) { if steps.count > 1 { seals.padding(18) } }
        .overlay(alignment: .leading) { Circle().fill(Atelier.canvas).overlay(Circle().strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1))).frame(width: 24, height: 24).padding(.leading, 20) }
        .background(LinearGradient(colors: [Atelier.surfaceHigh, Atelier.surface], startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
        .overlay(shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)).allowsHitTesting(false))
        .clipShape(shape)
    }

    /// 見 voir, 読 lire, 書 écrire : un sceau rouge par étape passée, l'étape d'aujourd'hui en couleur.
    private var seals: some View {
        HStack(spacing: 8) {
            ForEach(steps, id: \.self) { item in
                let isPassed = item.rawValue < step.rawValue, shape = RoundedRectangle(cornerRadius: Atelier.corner(7), style: .continuous)
                Text(verbatim: item == .recognize ? "見" : item == .read ? "読" : "書").font(.custom("HiraMinProN-W6", fixedSize: 20))
                    .foregroundStyle(isPassed ? Color.white : item == step ? Atelier.Tint.japanese : Atelier.textTertiary)
                    .frame(width: 34, height: 34)
                    .background { if isPassed { shape.fill(Color(red: 0.79, green: 0.22, blue: 0.17)) } }
                    .overlay { if !isPassed { shape.strokeBorder(item == step ? Atelier.Tint.japanese : Atelier.hairline, lineWidth: Atelier.border(1.5)) } }
                    .rotationEffect(.degrees(isPassed ? -5 : 0))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Étape \(step.rawValue + 1) sur \(steps.count)"))
    }

    private var ring: some View {
        Circle().trim(from: 0.02, to: 0.94)
            .stroke(AngularGradient(colors: [Atelier.textPrimary, Atelier.Tint.read, Atelier.Tint.japanese, Atelier.textPrimary], center: .center), style: StrokeStyle(lineWidth: Atelier.border(6), lineCap: .round))
            .frame(width: 66, height: 66).offset(x: -34).allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Les cartes qui attendent : deux au plus se voient.
    private var pile: some View {
        ForEach(Array((1..<max(1, min(3, remaining))).reversed()), id: \.self) { index in
            let shape = RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous)
            shape.fill(Atelier.surface).overlay(shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1))).offset(x: CGFloat(index) * 8, y: CGFloat(index) * 8)
        }
    }

    // MARK: - Le sens

    /// Un seul sens, en français si possible : celui qu'il a gardé, celui de la carte s'il est seul, puis celui des dictionnaires.
    private func foundMeaning() async -> String {
        guard !isGrammar else { return "" }
        let word = word, reading = fields["Lecture"] ?? "", kept = FrenchWords.shared.words
        if let whole = kept[KeptWord.Sense(expression: word, reading: reading)] { return whole.text }
        let own = fields["Sens"] ?? ""
        let mine = kept.values.filter { $0.sense.expression == word && $0.sense.reading == reading }.sorted { $0.sense.text < $1.sense.text }
        if let one = CardMeaning.kept(mine.map { (source: $0.sense.text, french: $0.text) }, for: own) { return one }
        let alone = CardMeaning.alone(own), found = await entry(word, reading), french = found?.summary(.french)
        // Un sens recopié d'un dictionnaire anglais laisse la place au français ; écrit à la main, il reste.
        if let alone, french == nil || found?.senses.contains(where: { $0.language == .english && $0.full.contains(alone) }) != true { return alone }
        return french ?? found?.summary(.english) ?? CardMeaning.first(own) ?? ""
    }

    private func entry(_ word: String, _ reading: String) async -> LexiconWord? {
        guard let database = model.dictionary.database else { return nil }
        let ids = model.dictionary.activeTermDictionaryIds
        do {
            let found = try await Task.detached(priority: .userInitiated) { try database.lexiconWords(dictionaryIds: ids, expressions: [(expression: word, readingHint: reading)])[word] }.value
            // Une carte de kanji (« ヤク・つづ ») n'est pas le mot qui s'écrit pareil.
            return found?.sortReading == (reading.isEmpty ? word : reading) ? found : nil
        } catch {
            Diagnostics.failure("revision_sens", zone: .revision, error: error, documentId: nil, once: true)
            return nil
        }
    }
}

/// Une carte qu'on retourne : la face change quand elle est de profil.
private struct Flip<Front: View, Back: View>: View, Animatable {
    var angle: Double
    let front: Front, back: Back
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let isFront = angle < 90
        ZStack {
            front.opacity(isFront ? 1 : 0).allowsHitTesting(isFront).accessibilityHidden(!isFront)
            back.rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0)).opacity(isFront ? 0 : 1).allowsHitTesting(!isFront).accessibilityHidden(isFront)
        }
        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}
