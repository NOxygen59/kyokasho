// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import ReviewKit
import SwiftUI

/// Séance de révision plein écran : la carte au centre, les réponses dessous.
/// Clavier : Espace = montrer / Bien, 1–4 = réponses, ⌘Z = annuler, Échap = fermer.
struct ReviewScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var review: ReviewModel
    @Environment(\.dismiss) private var dismiss

    struct Undo { let before: StudyCard; let logId: Int64; let grade: Grade }

    @State private var current: StudyCard?
    @State private var showAnswer = false
    @State private var later: Date?
    @State private var shownAt = Date()
    @State private var undoStack: [Undo] = []
    @State private var reviewed = 0
    /// Cartes de la séance, celle à l'écran comprise.
    @State private var remaining = 0
    @State private var again = 0
    @State private var error: String?
    @State private var showBrowser = false
    /// « Plus » : la carte entière.
    @State private var showWhole = false
    /// Une feuille par question.
    @State private var pad = WritingPad()
    static let writingKey = "review.writing"
    @AppStorage(ReviewScreen.writingKey) private var writing = WritingPlace.folded
    /// Les cartes de grammaire seulement.
    var grammarOnly = false
    /// Séance ouverte depuis « Étudier » : elle y ramène.
    var isFromStudy = false

    var body: some View {
        GeometryReader { geo in
            let width = CardFace.width(in: geo.size.width - Atelier.gap * 2)
            VStack(spacing: Atelier.gap) {
                header
                cardArea
                if let card = current {
                    VStack(spacing: 6) {
                        // Leur place est gardée devant : la carte ne bouge pas en se retournant.
                        links(card).opacity(showAnswer ? 1 : 0).disabled(!showAnswer).accessibilityHidden(!showAnswer)
                        answers(card, width: width).frame(height: 64)
                    }
                    .frame(width: width).padding(.bottom, Atelier.gap)
                }
            }
            .padding(Atelier.gap)
        }
        .background(Atelier.canvas.ignoresSafeArea())
        .overlay {
            GeometryReader { geo in
                if writing == .window, offersWriting(in: geo.size.width - Atelier.gap * 2) {
                    WritingWindow(place: $writing, pad: pad, isOnCard: true, fingerDraws: model.drawWithFinger, area: geo.size)
                }
            }
        }
        .onAppear { if !resumeSession() { advance(excluding: nil) } }
        .task(id: later) {
            // Une carte en apprentissage revient : on l'affiche dès qu'elle est due.
            guard let later else { return }
            let wait = later.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            if !Task.isCancelled { advance(excluding: nil) }
        }
        // Écran de fin laissé ouvert : au retour dans l'app ou à minuit, les cartes du nouveau jour arrivent.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification))) { _ in
            if current == nil, !showBrowser { advance(excluding: nil) }
        }
        .appSheet(isPresented: $showBrowser, onDismiss: { dropGoneAnswers(); advance(excluding: nil) }) {
            CardBrowserView().environmentObject(review).preferredColorScheme(Theme.current.colorScheme)
        }
        .appSheet(isPresented: $showWhole) { wholeCard.preferredColorScheme(Theme.current.colorScheme) }
        .appAlert("Erreur", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    // MARK: En-tête

    private var header: some View {
        // Petite fenêtre (Slide Over) : sans titre, et les nombres seuls, dans leur couleur ; tout y était écrasé.
        ViewThatFits(in: .horizontal) {
            header(full: true)
            header(full: false)
        }
    }

    private func header(full: Bool) -> some View {
        HStack(spacing: 12) {
            CapsuleButton(icon: "xmark", label: String(localized: "Fermer")) { leave() }
                .keyboardShortcut(.escape, modifiers: [])
            if full { AtelierLabel(String(localized: "Révisions"), tint: Atelier.Tint.japanese) }
            Spacer()
            if remaining > 0 {
                Text(!full ? "\(remaining)" : remaining == 1 ? String(localized: "encore 1 carte") : String(localized: "encore \(remaining) cartes"))
                    .font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
            }
            CapsuleButton(icon: "arrow.uturn.backward", label: String(localized: "Annuler")) { undo() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(undoStack.isEmpty)
                .opacity(undoStack.isEmpty ? 0.4 : 1)
            CapsuleButton(icon: "rectangle.stack", label: String(localized: "Cartes")) { showBrowser = true }
        }
    }

    // MARK: Carte

    @ViewBuilder
    private var cardArea: some View {
        if let card = current, let template = template(for: card) {
            Group {
                if template.isOriginal {
                    CardFace(card: card, writes: review.settings.asksWriting, remaining: remaining, showAnswer: showAnswer, pad: pad, reveal: reveal)
                } else {
                    // Modèle modifié par son propriétaire : la carte telle qu'il l'a dessinée.
                    let sides = sides(of: card, template), frontSounds = CardHTML.sounds(in: sides.front)
                    GeometryReader { geo in
                        let fits = geo.size.width >= WritingCorner.minimumCard
                        CardWebView(html: CardHTML.page(css: template.css, body: showAnswer ? sides.back : sides.front), mediaRoot: review.store.mediaRoot,
                                    autoplay: showAnswer ? CardHTML.sounds(in: sides.back).filter { !frontSounds.contains($0) } : frontSounds,
                                    onTap: { if !showAnswer { reveal() } })
                            // Sa page prend la place que « Écrire » lui laisse : rien n'est caché dessous.
                            .padding(.leading, fits && writing == .corner ? WritingCorner.margin : 0)
                            .padding(.bottom, fits && writing == .folded ? WritingCorner.foldedMargin : 0)
                            .atelierPanel()
                            .overlay(alignment: .bottomLeading) {
                                if fits { WritingCorner(place: $writing, pad: pad, page: nil, isOnCard: true, fingerDraws: model.drawWithFinger).padding(18) }
                            }
                    }
                }
            }
            // Une question, une carte neuve : ni son dos ni son écriture ne passent à la suivante, et une correction se voit.
            .id(pad.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            finished.frame(maxWidth: .infinity, maxHeight: .infinity).atelierPanel()
        }
    }

    /// À l'étape 書, la carte a déjà ses cases ; trop étroite, elle n'a pas la place. Même règle que le coin, qui ouvre la fenêtre.
    private func offersWriting(in width: CGFloat) -> Bool {
        guard let card = current, let template = template(for: card) else { return false }
        guard template.isOriginal else { return width >= WritingCorner.minimumCard }
        return CardFace.width(in: width) >= WritingCorner.minimumCard && CardStep.of(card, writes: review.settings.asksWriting) != .write
    }

    private func sides(of card: StudyCard, _ template: NoteTemplate) -> (front: String, back: String) {
        GrammarCard.isGrammar(card) ? template.render(GrammarCard.shown(card)) : template.render(card.fields, voiced: showAnswer ? model.dictionary.voicedWord(card.fields) : nil)
    }

    private var wholeCard: some View {
        NavigationStack {
            Group {
                if let card = current, let template = template(for: card) {
                    CardWebView(html: CardHTML.page(css: template.css + (template.isOriginal ? CardHTML.themed : ""), body: sides(of: card, template).back), mediaRoot: review.store.mediaRoot)
                }
            }
            .navigationTitle("Toute la carte").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { showWhole = false } } }
        }
    }

    private func links(_ card: StudyCard) -> some View {
        HStack {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if !GrammarCard.isGrammar(card) || GrammarCard.shown(card)["Source"] != "", let source = CardTrip.source(of: card, in: model) {
                Button { visit(card, source.document.id, source.page) } label: {
                    Label("Voir dans le livre · p. \(source.document.pageLabel(source.page))", systemImage: "book").frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            #endif
            Spacer(minLength: 12)
            if template(for: card)?.isOriginal == true { Button { showWhole = true } label: { Text("Plus").frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle()) } }
        }
        .buttonStyle(.plain).font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese)
    }

    private var finished: some View {
        VStack(spacing: 14) {
            Text(later == nil ? "終" : "待").font(.custom("HiraMinProN-W6", size: 64))
                .foregroundStyle(Atelier.Tint.japanese.opacity(0.85))
            if let later {
                Text("Reviens à \(later.formatted(date: .omitted, time: .shortened))")
                    .font(Atelier.display(26)).foregroundStyle(Atelier.textPrimary)
                Text("Une carte en apprentissage revient bientôt. Tu peux laisser cet écran ouvert.")
                    .foregroundStyle(Atelier.textSecondary)
            } else {
                Text(reviewed == 0 ? String(localized: "Rien à réviser pour l'instant") : String(localized: "Séance finie"))
                    .font(Atelier.display(26)).foregroundStyle(Atelier.textPrimary)
                if reviewed == 0 {
                    Text("Ajoute des cartes avec ＋ dans le popup du dictionnaire.").foregroundStyle(Atelier.textSecondary)
                }
            }
            if reviewed > 0 {
                Text("\(reviewed) réponse\(reviewed > 1 ? "s" : "") · \(Int((Double(reviewed - again) / Double(reviewed) * 100).rounded())) % retenues")
                    .font(Atelier.mono).foregroundStyle(Atelier.textSecondary)
            }
            Button { leave() } label: {
                if isFromStudy { Label("Revenir à Étudier", systemImage: "graduationcap") } else { Label("Retour à la bibliothèque", systemImage: "books.vertical") }
            }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
                .padding(.top, 8)
        }
        .padding(30)
    }

    // MARK: Réponses

    @ViewBuilder
    private func answers(_ card: StudyCard, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous)
        if showAnswer {
            let preview = ReviewScheduler(settings: review.settings).preview(card), now = Date(), share = max(0, width - 30) / 4.7
            HStack(spacing: 10) {
                ForEach(Grade.allCases) { grade in
                    // « Bien » : la réponse la plus fréquente, la seule pleine.
                    let isMain = grade == .good
                    Button { answer(grade) } label: {
                        VStack(spacing: 2) {
                            Text(grade.label).font(Atelier.font(17, weight: .semibold))
                            Text(preview[grade].map { ReviewScheduler.intervalLabel(from: now, to: $0) } ?? "—").font(Atelier.font(13)).opacity(0.75)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6)
                        .frame(width: share * (isMain ? 1.7 : 1)).frame(maxHeight: .infinity)
                        .foregroundStyle(isMain ? Atelier.onAccentInk.opacity(0.85) : Atelier.textPrimary)
                        .background(isMain ? tint(grade) : Atelier.surface, in: shape)
                        .overlay(shape.strokeBorder(tint(grade), lineWidth: Atelier.border(isMain ? 0 : 1.5)))
                        .contentShape(shape)
                    }
                    .buttonStyle(PressScale())
                    .keyboardShortcut(KeyEquivalent(Character(String(grade.rawValue))), modifiers: [])
                }
            }
            // Espace = Bien.
            .background { Button("") { answer(.good) }.keyboardShortcut(.space, modifiers: []).opacity(0).accessibilityHidden(true) }
        } else {
            Button { reveal() } label: {
                Text("Montrer la réponse").font(Atelier.font(17, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Atelier.surface, in: shape).overlay(shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1.5))).contentShape(shape)
            }
            .buttonStyle(PressScale())
            .keyboardShortcut(.space, modifiers: [])
        }
    }

    private func tint(_ grade: Grade) -> Color {
        switch grade {
        case .again: return Atelier.Tint.japanese
        case .hard: return Atelier.Tint.annotate
        case .good: return Atelier.Tint.read
        case .easy: return Atelier.Tint.cloud
        }
    }

    // MARK: Logique

    /// Séance quittée pour voir une page : même carte, mêmes compteurs. Aucune réponse n'est enregistrée ici.
    /// Faux si rien n'est à reprendre, ou si la carte n'est plus à montrer (supprimée, suspendue).
    private func resumeSession() -> Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard let session = CardTrip.shared.session else { return false }
        CardTrip.shared.session = nil
        // Séance d'un autre choix de cartes, abandonnée en route : on repart de zéro.
        guard session.grammarOnly == grammarOnly, session.isFromStudy == isFromStudy else { return false }
        let journey = DiagnosticJourney(.revision, "revision_reprise")
        reviewed = session.reviewed
        again = session.again
        undoStack = session.undoStack
        guard let id = session.card.id else { journey.refuse("revision_reprise_carte"); return false }
        do {
            undoStack = try undoable(session.undoStack)
            guard let card = try review.store.card(id: id), !card.suspended, card.reps == session.card.reps else {
                journey.refuse("revision_reprise_carte")
                return false
            }
            refreshCounts()
            current = card
            later = nil
            // Texte modifié depuis : la question d'abord.
            if card.fields == session.card.fields { (showAnswer, pad) = (session.showAnswer, session.pad) }
            shownAt = Date()
            journey.succeed("revision_reprise")
            return true
        } catch {
            journey.fail("revision_reprise", error)
            return false
        }
        #else
        return false
        #endif
    }

    private func leave() {
        guard !isCovered else { return }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        CardTrip.shared.reopensStudy = isFromStudy
        #endif
        dismiss()
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    /// L'accueil ouvre le livre une fois cet écran fermé.
    private func visit(_ card: StudyCard, _ documentId: String, _ page: Int) {
        CardTrip.shared.session = ReviewSession(card: card, showAnswer: showAnswer, undoStack: undoStack, reviewed: reviewed, again: again, grammarOnly: grammarOnly, isFromStudy: isFromStudy, pad: pad)
        CardTrip.shared.start(documentId: documentId, page: page, from: .review)
        dismiss()
    }
    #endif

    private func template(for card: StudyCard) -> NoteTemplate? {
        review.templates.first { $0.id == card.templateId } ?? review.defaultTemplate
    }

    /// Le clavier reste actif derrière une fenêtre ouverte.
    private var isCovered: Bool { showWhole || showBrowser }

    private func reveal() { if !isCovered { showAnswer = true } }

    private func refreshCounts() {
        review.refresh()
        let counts = grammarOnly ? (try? review.store.counts(grammarOnly: true, settings: review.settings)) ?? review.counts : review.counts
        remaining = counts.new + counts.learning + counts.review
    }

    // FDR-6.4 : accès base sur le fil principal → tâche de fond (aussi `answer`). Voir § 6 étape 6.
    private func advance(excluding: Int64?) {
        let before = current
        refreshCounts()
        do {
            switch try review.store.next(grammarOnly: grammarOnly, settings: review.settings, now: Date(), excluding: excluding) {
            case .card(let card):
                current = card
                later = nil
            case .later(let date):
                current = nil
                later = date
            case .done:
                current = nil
                later = nil
            }
        } catch {
            Diagnostics.failure("revision_carte_suivante", zone: .revision, error: error, documentId: nil)
            self.error = error.localizedDescription
            current = nil
        }
        shownAt = Date()
        // Retour de « Cartes » sur la même question : son dos et ce qui est écrit restent.
        if excluding == nil, let before, let current, before.id == current.id, before.fields == current.fields,
           before.templateId == current.templateId, before.reps == current.reps { return }
        showAnswer = false
        pad = WritingPad()
    }

    private func answer(_ grade: Grade) {
        guard let card = current, showAnswer, !isCovered else { return }
        let now = Date()
        // Durée plafonnée à 60 s (une pause ne fausse pas les stats), comme Anki.
        let duration = min(60, now.timeIntervalSince(shownAt))
        do {
            // E4 L5 (ReviewKit) : même calcul et même enregistrement, dans un parcours.
            let saved = try ReviewJourney.answer(card, grade: grade, settings: review.settings, store: review.store, now: now,
                                                 duration: duration)
            if let id = saved.id { undoStack.append(Undo(before: card, logId: id, grade: grade)) }
            reviewed += 1
            ReadingTimeTracker.shared.studied(at: now)
            if grade == .again { again += 1 }
            advance(excluding: card.id)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Carte supprimée ou suspendue entre-temps : sa réponse ne s'annule plus, et ne bloque pas les autres.
    private func undoable(_ stack: [Undo]) throws -> [Undo] {
        try stack.filter { entry in
            guard let id = entry.before.id, let card = try review.store.card(id: id) else { return false }
            return !card.suspended
        }
    }

    /// Retour de la fenêtre « Cartes ». Lecture ratée : la pile reste telle quelle.
    private func dropGoneAnswers() {
        do { undoStack = try undoable(undoStack) }
        catch { Diagnostics.failure("revision_annulables", zone: .revision, error: error, documentId: nil) }
    }

    private func undo() {
        guard !isCovered, let last = undoStack.last else { return }
        do {
            // Son texte a pu être modifié depuis la réponse : c'est la carte de maintenant qui revient.
            current = try ReviewJourney.undo(restoring: last.before, logId: last.logId, store: review.store)
            undoStack.removeLast()
            reviewed = max(0, reviewed - 1)
            if last.grade == .again { again = max(0, again - 1) }
            refreshCounts()
            later = nil
            showAnswer = false
            pad = WritingPad()
            shownAt = Date()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
