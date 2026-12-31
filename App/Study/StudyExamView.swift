// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GrammarKit
import ReviewKit
import StudyKit
import SwiftUI

/// L'examen : le préparer, le passer, lire son résultat. Aucune phrase n'est inventée : tout vient des manuels et des fiches.
struct StudyExamView: View {
    @Binding var level: String
    let onOpenPage: (_ book: String, _ page: Int) -> Void
    @EnvironmentObject private var dictionary: DictionaryModel
    @ObservedObject private var library = StudyLibrary.shared
    /// Entraînement ou reprise d'erreurs, corrigés question par question.
    @State private var drill: ExamAttempt?

    var body: some View {
        if let drill {
            StudyDrillScreen(attempt: drill) { self.drill = nil }
        } else if let shown = library.shownAttempt, let attempt = library.attempts.first(where: { $0.id == shown }) {
            ExamResultView(attempt: attempt, onOpenPage: onOpenPage) { questions in drill = ExamAttempt(level: attempt.level, mode: .mistakes, limit: nil, questions: questions) }
        } else if let draft = library.draft {
            ExamRunView(attempt: draft).id(draft.id)
        } else {
            ExamSetupView(level: $level) { drill = $0 }
        }
    }
}

private extension ExamAttempt.Mode {
    var name: String {
        switch self {
        case .exam: return String(localized: "Examen blanc")
        case .training: return String(localized: "Entraînement")
        case .mistakes: return String(localized: "Mes erreurs")
        }
    }
}

// MARK: - Préparer

private struct ExamSetupView: StudyPage {
    @Binding var level: String
    let onDrill: (ExamAttempt) -> Void

    @EnvironmentObject private var dictionary: DictionaryModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var grammar = GrammarModel.shared
    @AppStorage("exam.mode") private var mode = ExamAttempt.Mode.exam
    /// Parties retirées, séparées par des espaces.
    @AppStorage("exam.skipped") private var skipped = ""
    @AppStorage("exam.timed") private var isTimed = true
    @AppStorage("exam.cards") private var usesCards = true
    /// Phrases de chaque niveau ; `id` change quand elles sont relues.
    @State private var sentences: [String: (known: [ExamSentence], reserved: [ExamSentence], id: UUID)] = [:]
    @State private var capacity: [ExamPart: Int]?
    /// Questions en préparation ; arrêtée si l'écran est quitté.
    @State private var making: Task<Void, Never>?
    @State private var message: String?

    private var busy: Bool { making != nil }
    private static let trainingMix: [ExamPart: Int] = [.reading: 2, .writing: 1, .word: 2, .form: 3, .order: 2]
    private var parts: [ExamPart] { ExamPart.allCases.filter { !skipped.split(separator: " ").contains(Substring($0.rawValue)) } }
    private var pool: (known: [ExamSentence], reserved: [ExamSentence]) { sentences[level].map { ($0.known, $0.reserved) } ?? ([], []) }
    private var mistakes: [ExamQuestion] { library.balance(level).missed }
    /// Questions prévues par partie ; moins si la base n'a pas de quoi.
    private var planned: [ExamPart: Int] { Dictionary(uniqueKeysWithValues: parts.map { ($0, min($0.count, capacity?[$0] ?? $0.count)) }) }
    private var total: Int {
        switch mode {
        case .exam: return min(planned.values.reduce(0, +), pool.reserved.count)
        case .training: return min(10, trainingPool.count)
        case .mistakes: return min(20, mistakes.count)
        }
    }
    private var minutes: Int { max(1, Int((Double(total) * 0.75).rounded())) }
    /// Leçons déjà ouvertes ; aucune : tout le cours du niveau.
    private var trainingPool: [ExamSentence] {
        let seen = pool.known.filter { sentence in library.progress.lessons[sentence.book.map { StudyIndex.key(book: $0, lesson: sentence.lesson) } ?? "fiche/\(sentence.lesson)"]?.opened != nil }
        return seen.count >= 10 ? seen : pool.known
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                NewLayoutRoundButton(icon: "chevron.left", label: String(localized: "Revenir à Étudier")) { library.screen = .study }
                Text("Préparer un examen").font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary)
            }
            HStack(alignment: .top, spacing: 26) {
                ScrollView { settings.padding(.trailing, 6).padding(.bottom, 20).disabled(busy) }.frame(maxWidth: 640)
                ScrollView {
                    VStack(spacing: 20) { ticket; balance }.padding(1).padding(.bottom, 20)
                }
                .frame(maxWidth: 460)
            }
        }
        // MeCab arrivé, manuel ajouté ou option changée : les nombres se refont.
        .task(id: "\(usesCards)|\(MorphologyService.shared.state == .ready)|\(library.shelf.revision)") {
            // Le temps de relire, la convocation attend : pas de question tirée d'une phrase corrigée ou écartée depuis.
            sentences = [:]
            for level in [level] + GrammarBook.levels.filter({ $0 != level }) {
                let found = await library.examSentences(level, cards: usesCards)
                if Task.isCancelled { return }
                sentences[level] = (found.known, found.reserved, UUID())
            }
        }
        .onDisappear { making?.cancel() }
        .task(id: "\(level)|\(sentences[level]?.id.uuidString ?? "")|\(StudyWords.key(dictionary))") {
            capacity = nil
            let pool = pool, lookups = await StudyWords.shared.examLookups(dictionary)
            let found = await Task.detached(priority: .userInitiated) { ExamBuilder(known: pool.known, lookups: lookups).capacity(of: pool.reserved) }.value
            if !Task.isCancelled { capacity = found }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            section(String(localized: "Niveau")) {
                HStack(spacing: 8) {
                    ForEach(GrammarBook.levels, id: \.self) { value in
                        card(value, sentences[value].map { String(localized: "\($0.reserved.count) phrases") } ?? "…", isOn: value == level) { level = value; message = nil }
                    }
                }
            }
            section(String(localized: "Façon de faire")) {
                HStack(spacing: 8) {
                    card(ExamAttempt.Mode.exam.name, String(localized: "corrigé à la fin"), isOn: mode == .exam) { mode = .exam; message = nil }
                    card(ExamAttempt.Mode.training.name, String(localized: "10 questions, corrigées tout de suite"), isOn: mode == .training) { mode = .training; message = nil }
                    card(ExamAttempt.Mode.mistakes.name, mistakes.isEmpty ? String(localized: "aucune à refaire") : mistakes.count == 1 ? String(localized: "1 question ratée à refaire") : String(localized: "\(mistakes.count) questions ratées à refaire"), isOn: mode == .mistakes) { mode = .mistakes; message = nil }
                }
            }
            if mode == .exam {
                section(String(localized: "Parties")) {
                    ForEach(ExamPart.allCases, id: \.self) { part in
                        Toggle(isOn: Binding(get: { parts.contains(part) }, set: { on in skipped = ExamPart.allCases.filter { $0 == part ? !on : !parts.contains($0) }.map(\.rawValue).joined(separator: " ") })) {
                            Text(verbatim: part.japanese).font(.custom("HiraMinProN-W6", size: 18)).foregroundColor(Atelier.textPrimary) + Text(verbatim: "  " + part.french).font(Atelier.font(14)).foregroundColor(Atelier.textSecondary)
                        }
                        .tint(Atelier.Tint.japanese).frame(minHeight: 44)
                    }
                }
            }
            section(String(localized: "Options")) {
                if mode == .exam { Toggle(isOn: $isTimed) { Text("Minuteur").font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary) }.tint(Atelier.Tint.japanese).frame(minHeight: 44) }
                Toggle(isOn: $usesCards) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ajouter les phrases des fiches de l'app").font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary)
                        Text("en plus de tes manuels").font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                    }
                }
                .tint(Atelier.Tint.japanese).frame(minHeight: 50)
            }
            let past = library.attempts.prefix(8)
            if !past.isEmpty {
                section(String(localized: "Derniers résultats")) {
                    ForEach(past) { attempt in
                        Button { library.shownAttempt = attempt.id } label: {
                            HStack {
                                Text(verbatim: "\(attempt.level) · \(attempt.mode.name)").font(Atelier.font(16, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                                Text(verbatim: (attempt.finished ?? attempt.started).formatted(date: .abbreviated, time: .omitted)).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                                Spacer()
                                Text(verbatim: "\(attempt.right) / \(attempt.questions.count)").font(Atelier.font(16, weight: .semibold).monospacedDigit()).foregroundStyle(Atelier.textPrimary)
                                Image(systemName: "chevron.right").font(Atelier.font(12)).foregroundStyle(Atelier.textTertiary)
                            }
                            .frame(minHeight: 46).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func card(_ title: String, _ detail: String, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(Atelier.font(17, weight: .bold)).foregroundStyle(Atelier.textPrimary)
                Text(verbatim: detail).font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.leading)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(isOn ? Atelier.Tint.japanese.opacity(0.18) : Atelier.surfaceHigh, in: shape)
            .overlay { if isOn { shape.strokeBorder(Atelier.Tint.japanese, lineWidth: Atelier.border(1.5)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous) }

    // MARK: - Convocation

    /// La convocation du candidat : elle suit les choix de gauche.
    private var ticket: some View {
        let isReady = sentences[level] != nil && (mode != .exam || capacity != nil)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "受験票").font(.custom("HiraMinProN-W6", size: 34)).foregroundStyle(Atelier.textPrimary)
                    Text(verbatim: String(localized: "Convocation") + " · Kyōkasho").font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                }
                Spacer()
                Text(verbatim: level).font(Atelier.font(64, weight: .bold)).foregroundStyle(Atelier.Tint.japanese)
            }
            VStack(spacing: 0) {
                if mode == .exam {
                    ForEach(parts, id: \.self) { line($0.japanese, "\(planned[$0] ?? 0)", isJapanese: true) }
                } else { line(mode == .training ? String(localized: "Mélange, d'après tes leçons vues") : String(localized: "Tes questions ratées"), "\(total)") }
                line(String(localized: "Total"), total == 1 ? String(localized: "1 question") : String(localized: "\(total) questions"), isStrong: true)
                line(String(localized: "Durée"), mode == .exam && isTimed ? String(localized: "\(minutes) min") : String(localized: "libre"), isStrong: true)
            }
            .padding(.vertical, 14)
            if mode == .exam, isReady {
                if total == 0 { note(String(localized: "Pas assez de phrases pour ce choix : il faut un manuel \(level) analysé.")) } else {
                    let fresh = ExamBuilder.fresh(planned, capacity: capacity ?? [:], sentences: pool.reserved.count)
                    note(fresh > 1 ? String(localized: "Phrases gardées pour l'examen : \(pool.reserved.count), soit jusqu'à \(fresh) examens sans revoir la même.")
                         : String(localized: "Phrases gardées pour l'examen : \(pool.reserved.count), soit un seul examen sans revoir la même."))
                }
                if capacity?[.reading] == 0, parts.contains(.reading) || parts.contains(.writing) { note(String(localized: "Les questions de kanjis demandent un dictionnaire de kanji et l'analyseur japonais (Réglages).")) }
                note(String(localized: "Absents pour l'instant : l'écoute, la lecture de textes et l'emploi des mots. Ta base ne les contient pas."))
            } else if mode == .training { note(String(localized: "Ces phrases viennent du cours : celles gardées pour l'examen n'y sont pas.")) }
            note(String(localized: "N'est pas une note officielle du JLPT."))
            HStack(spacing: 14) {
                Button("Commencer") { start() }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy || !isReady || total == 0).opacity(total == 0 ? 0.5 : 1)
                if busy || !isReady { ProgressView().controlSize(.small) }
            }
            .padding(.top, 18)
            if let message { note(message) }
        }
        .padding(24)
        .background { TicketShape().fill(Atelier.surface) }
        .overlay { TicketShape().stroke(Atelier.hairline, lineWidth: Atelier.border(1)) }
    }

    private func line(_ title: String, _ value: String, isStrong: Bool = false, isJapanese: Bool = false) -> some View {
        HStack {
            Text(verbatim: title).font(isJapanese ? .custom("HiraMinProN-W6", size: 17) : Atelier.font(16, weight: isStrong ? .bold : .regular))
            Spacer()
            Text(verbatim: value).font(Atelier.font(16, weight: isStrong ? .bold : .regular).monospacedDigit())
        }
        .foregroundStyle(Atelier.textPrimary).frame(minHeight: 38)
        .overlay(alignment: .bottom) { Rectangle().fill(Atelier.hairline).frame(height: 1) }
    }

    // MARK: - Bilan

    /// Ses points faibles au niveau choisi (maquette validée par NOxygen59, 30/12/2026, choix A).
    private var balance: some View {
        let balance = library.balance(level), lessons = balance.lessons.compactMap { lesson in place(lesson).map { (lesson: lesson, place: $0) } }.prefix(6)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Tes points faibles · \(level)").font(Atelier.display(20)).foregroundStyle(Atelier.textPrimary)
            if balance.answered == 0 { note(String(localized: "Aucune réponse à ce niveau pour l'instant : passe un examen ou fais un entraînement.")) } else {
                note(balance.answered == 1 ? String(localized: "d'après ta seule réponse") : String(localized: "d'après tes \(balance.answered) dernières réponses"))
                VStack(spacing: 0) {
                    ForEach(Array(balance.parts.enumerated()), id: \.element.part) { place, part in
                        // La plus faible ressort, sauf si tout est juste.
                        row(part, isWeak: part.share.map { $0 < 0.6 || place == 0 && $0 < 1 } ?? false)
                    }
                }
                .padding(.top, 8)
            }
            if !lessons.isEmpty {
                section(String(localized: "Leçons à revoir")) {
                    FlowLayout {
                        ForEach(lessons, id: \.place) { lesson, place in
                            chip(lesson.title, lesson.missed == 1 ? String(localized: "1 ratée") : String(localized: "\(lesson.missed) ratées"), reading: "") { library.go(to: place, fresh: true) }
                        }
                    }
                }
            }
            // Même après une copie toute blanche : ses questions restent à refaire.
            if !balance.missed.isEmpty {
                Button(balance.missed.count == 1 ? String(localized: "Refaire la question ratée") : String(localized: "Refaire \(min(20, balance.missed.count)) questions ratées")) { redo() }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy).padding(.top, 18)
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).atelierPanel()
    }

    private func row(_ part: ExamBalance.Part, isWeak: Bool) -> some View {
        HStack(spacing: 12) {
            (Text(verbatim: part.part.japanese).font(.custom("HiraMinProN-W6", size: 16)).foregroundColor(Atelier.textPrimary) + Text(verbatim: "  " + part.part.french).font(Atelier.font(13)).foregroundColor(Atelier.textSecondary))
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if let share = part.share {
                StudyBar(share: share, tint: isWeak ? Atelier.Tint.japanese : Atelier.Tint.read).frame(width: 110)
                Text(verbatim: share.formatted(.percent.precision(.fractionLength(0)))).font(Atelier.font(15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isWeak ? Atelier.Tint.japanese : Atelier.textPrimary).frame(width: 52, alignment: .trailing)
            } else {
                Text("pas encore assez de réponses").font(Atelier.font(13)).foregroundStyle(Atelier.textTertiary).multilineTextAlignment(.trailing).frame(width: 174, alignment: .trailing)
            }
        }
        .frame(minHeight: 38).accessibilityElement(children: .combine)
    }

    /// Sa ligne dans la liste : l'ouvrir la marque « Commencée ». Une fiche expliquée par un manuel n'en a pas. `nil` : son livre n'est plus là.
    private func place(_ lesson: ExamBalance.Lesson) -> StudyPlace? {
        if let item = library.item(lesson.book.map { StudyIndex.key(book: $0, lesson: lesson.id) } ?? "fiche/\(lesson.id)") { return .item(item.id) }
        return lesson.book == nil ? .point(lesson.id) : nil
    }

    private func redo() { onDrill(ExamAttempt(level: level, mode: .mistakes, limit: nil, questions: Array(mistakes.prefix(20)))) }

    private func start() {
        message = nil
        if mode == .mistakes { return redo() }
        // Figés au toucher : l'examen est celui de la convocation.
        let level = level, mode = mode, isTimed = isTimed, isExam = mode == .exam, wanted = isExam ? planned.filter { $0.value > 0 } : Self.trainingMix
        let source = StudyExams.Pool(known: pool.known, asked: isExam ? pool.reserved : trainingPool), revision = library.shelf.revision
        making = Task {
            defer { making = nil }
            let made = await StudyExams.questions(wanted, isFilled: !isExam, from: source, dictionary)
            guard !Task.isCancelled else { return }
            // Une phrase corrigée ou écartée pendant ce temps est peut-être dans ces questions.
            guard library.shelf.revision == revision else { message = String(localized: "Ta base vient de changer : relance l'examen."); return }
            guard !made.isEmpty else { message = String(localized: "Aucune question sûre n'a pu être faite avec ces phrases."); return }
            let attempt = ExamAttempt(level: level, mode: mode, limit: isExam && isTimed ? max(60, made.count * 45) : nil, questions: made)
            if isExam { library.keep(attempt) } else { onDrill(attempt) }
        }
    }
}

/// Bord gauche dentelé, comme un billet détaché.
private struct TicketShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius: CGFloat = 5, step: CGFloat = 18, count = max(1, Int(rect.height / step)), gap = rect.height / CGFloat(count)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        for index in (0..<count).reversed() {
            path.addArc(center: CGPoint(x: rect.minX, y: rect.minY + (CGFloat(index) + 0.5) * gap), radius: radius, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Entraînement

private struct StudyDrillScreen: View {
    let attempt: ExamAttempt
    let onClose: () -> Void
    @ObservedObject private var library = StudyLibrary.shared
    @State private var leaving = false
    @State private var unsaved: ExamAttempt?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                NewLayoutRoundButton(icon: "xmark", label: String(localized: "Quitter")) { leaving = true }
                Text(verbatim: "\(attempt.level) · \(attempt.mode.name)").font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary)
            }
            ScrollView {
                DrillView(questions: attempt.questions) { answers in
                    var done = attempt
                    done.answers = answers
                    done.finished = Date()
                    finish(done)
                }
                .padding(24).frame(maxWidth: 820)
            }
            .frame(maxWidth: .infinity).atelierPanel()
        }
        .appAlert("Quitter cet entraînement ?", isPresented: $leaving) {
            Button("Continuer", role: .cancel) {}
            Button("Quitter", role: .destructive, action: onClose)
        } message: { Text("Ses réponses ne seront pas gardées.") }
        .appAlert("Résultat non enregistré", isPresented: Binding(get: { unsaved != nil }, set: { if !$0 { unsaved = nil } }), presenting: unsaved) { done in
            Button("Réessayer") { finish(done) }
            Button("Fermer", role: .cancel, action: onClose)
        } message: { _ in Text("Libère un peu de place sur l'iPad, puis réessaie.") }
    }

    private func finish(_ done: ExamAttempt) {
        guard library.save(done) else {
            // Une alerte qui se ferme ne peut pas se rouvrir dans le même geste.
            DispatchQueue.main.async { unsaved = done }
            return
        }
        library.shownAttempt = done.id
        onClose()
    }
}
