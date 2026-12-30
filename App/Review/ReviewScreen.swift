// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import ReviewKit
import SwiftUI

/// Séance de révision plein écran. Paysage : carte au centre, réponses à droite.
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
    @State private var again = 0
    @State private var error: String?
    @State private var showBrowser = false
    /// Les cartes de grammaire seulement.
    var grammarOnly = false
    /// Séance ouverte depuis « Étudier » : elle y ramène.
    var isFromStudy = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            VStack(spacing: Atelier.gap) {
                header
                if landscape {
                    HStack(spacing: Atelier.gap) {
                        cardArea
                        answerColumn.frame(width: 250)
                    }
                } else {
                    cardArea
                    answerColumn.frame(height: current == nil ? 0 : 150)
                }
            }
            .padding(Atelier.gap)
        }
        .background(Atelier.canvas.ignoresSafeArea())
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
            countsView(labels: full)
            CapsuleButton(icon: "arrow.uturn.backward", label: String(localized: "Annuler")) { undo() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(undoStack.isEmpty)
                .opacity(undoStack.isEmpty ? 0.4 : 1)
            CapsuleButton(icon: "rectangle.stack", label: String(localized: "Cartes")) { showBrowser = true }
        }
    }

    private func countsView(labels: Bool) -> some View {
        let counts = grammarOnly ? (try? review.store.counts(grammarOnly: true, settings: review.settings)) ?? review.counts : review.counts
        return HStack(spacing: 14) {
            count(counts.new, String(localized: "nouvelles"), Atelier.Tint.cloud, labels)
            count(counts.learning, String(localized: "en cours"), Atelier.Tint.japanese, labels)
            count(counts.review, String(localized: "à revoir"), Atelier.Tint.read, labels)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .atelierPanel(radius: 20)
    }

    private func count(_ n: Int, _ label: String, _ tint: Color, _ labels: Bool) -> some View {
        HStack(spacing: 5) {
            Text("\(n)").font(Atelier.mono).foregroundStyle(tint)
            if labels { Text(label).font(Atelier.font(12)).foregroundStyle(Atelier.textTertiary) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(n) \(label)"))
    }

    // MARK: Carte

    @ViewBuilder
    private var cardArea: some View {
        Group {
            if let card = current, let template = template(for: card) {
                let sides = GrammarCard.isGrammar(card) ? template.render(GrammarCard.shown(card)) : template.render(card.fields, voiced: showAnswer ? model.dictionary.voicedWord(card.fields) : nil)
                let html = CardHTML.page(css: template.css, body: showAnswer ? sides.back : sides.front)
                let frontSounds = CardHTML.sounds(in: sides.front)
                VStack(spacing: 0) {
                    CardWebView(html: html, mediaRoot: review.store.mediaRoot,
                                autoplay: showAnswer ? CardHTML.sounds(in: sides.back).filter { !frontSounds.contains($0) } : frontSounds,
                                onTap: { if !showAnswer { reveal() } })
                        .id(card.id)
                    #if os(iOS) && !targetEnvironment(macCatalyst)
                    if showAnswer, !GrammarCard.isGrammar(card) || GrammarCard.shown(card)["Source"] != "",
                       let source = CardTrip.source(of: card, in: model) {
                        Button { visit(card, source.document.id, source.page) } label: {
                            Label("Voir dans le livre · p. \(source.document.pageLabel(source.page))", systemImage: "book")
                                .font(Atelier.font(14, weight: .semibold)).frame(minHeight: 44)
                        }
                        .foregroundStyle(Atelier.Tint.japanese)
                    }
                    #endif
                }
            } else {
                finished
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .atelierPanel()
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
    private var answerColumn: some View {
        if let card = current {
            if showAnswer {
                let preview = ReviewScheduler(settings: review.settings).preview(card)
                let now = Date()
                VStack(spacing: 10) {
                    ForEach(Grade.allCases) { grade in
                        Button { answer(grade) } label: {
                            VStack(spacing: 3) {
                                Text(grade.label).font(Atelier.font(17, weight: .semibold))
                                Text(preview[grade].map { ReviewScheduler.intervalLabel(from: now, to: $0) } ?? "—")
                                    .font(Atelier.mono).opacity(0.75)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .foregroundStyle(Atelier.onAccentInk.opacity(0.85))
                            .background(tint(grade), in: RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous))
                        }
                        .buttonStyle(PressScale())
                        .keyboardShortcut(KeyEquivalent(Character(String(grade.rawValue))), modifiers: [])
                    }
                    // Espace = Bien.
                    Button("") { answer(.good) }.keyboardShortcut(.space, modifiers: []).opacity(0).frame(height: 0)
                }
            } else {
                Button { reveal() } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "eye").font(Atelier.font(22, weight: .semibold))
                        Text("Montrer la réponse").font(Atelier.font(17, weight: .semibold))
                        Text("ou touche la carte · Espace").font(Atelier.font(12)).opacity(0.6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(Atelier.textPrimary)
                    .atelierPanel()
                }
                .buttonStyle(PressScale())
                .keyboardShortcut(.space, modifiers: [])
            }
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
        guard session.grammarOnly == grammarOnly else { return false }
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
            review.refresh()
            current = card
            later = nil
            // Texte modifié depuis : la question d'abord.
            showAnswer = session.showAnswer && card.fields == session.card.fields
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
        #if os(iOS) && !targetEnvironment(macCatalyst)
        CardTrip.shared.reopensStudy = isFromStudy
        #endif
        dismiss()
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    /// L'accueil ouvre le livre une fois cet écran fermé.
    private func visit(_ card: StudyCard, _ documentId: String, _ page: Int) {
        CardTrip.shared.session = ReviewSession(card: card, showAnswer: showAnswer, undoStack: undoStack, reviewed: reviewed, again: again, grammarOnly: grammarOnly, isFromStudy: isFromStudy)
        CardTrip.shared.start(documentId: documentId, page: page, from: .review)
        dismiss()
    }
    #endif

    private func template(for card: StudyCard) -> NoteTemplate? {
        review.templates.first { $0.id == card.templateId } ?? review.defaultTemplate
    }

    private func reveal() {
        withAnimation(.easeOut(duration: 0.15)) { showAnswer = true }
    }

    // FDR-6.4 : accès base sur le fil principal → tâche de fond (aussi `answer`). Voir § 6 étape 6.
    private func advance(excluding: Int64?) {
        review.refresh()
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
        showAnswer = false
        shownAt = Date()
    }

    private func answer(_ grade: Grade) {
        guard let card = current, showAnswer else { return }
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
        guard let last = undoStack.last else { return }
        do {
            // Son texte a pu être modifié depuis la réponse : c'est la carte de maintenant qui revient.
            current = try ReviewJourney.undo(restoring: last.before, logId: last.logId, store: review.store)
            undoStack.removeLast()
            reviewed = max(0, reviewed - 1)
            if last.grade == .again { again = max(0, again - 1) }
            review.refresh()
            later = nil
            showAnswer = false
            shownAt = Date()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
