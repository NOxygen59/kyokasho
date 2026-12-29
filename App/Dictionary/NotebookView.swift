// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import ReviewKit
import SwiftUI
import UIKit

/// Le dictionnaire en cahier (maquette validée le 26/12/2026) : deux pages lignées qui se tournent au doigt, des intercalaires de
/// kana sur la tranche et la barre du lecteur en bas. Aux couleurs du thème, sans couleur ajoutée (demande de NOxygen59).
struct NotebookView: View {
    @ObservedObject var model: NotebookModel
    @ObservedObject var dictionary: DictionaryModel
    @ObservedObject var review: ReviewModel
    let open: (NotebookWord) -> Void
    /// Page sous le doigt pendant qu'on fait glisser la barre ; `nil` sinon.
    @State private var sliding: Double?
    @State private var typed = ""
    @FocusState private var typingPage: Bool
    /// Montée de la barre au-dessus du clavier.
    @State private var lift: CGFloat = 0

    private static let tabWidth: CGFloat = 46

    var body: some View {
        if let failure = model.failure {
            note(String(localized: "Lecture du dictionnaire impossible : \(failure)"))
        } else if model.index == nil {
            VStack(spacing: 10) {
                ProgressView().tint(Atelier.Tint.japanese)
                Text("Je range les mots…").font(.subheadline).foregroundStyle(Atelier.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                GeometryReader { area in
                    let layout = NotebookLayout(area.size, tabs: Self.tabWidth)
                    HStack(alignment: .top, spacing: 0) {
                        book(layout)
                        tabs
                    }
                    .onAppear { model.fit(perPage: layout.perPage, double: layout.double) }
                    .onChange(of: layout) { model.fit(perPage: $0.perPage, double: $0.double) }
                }
                bar
            }
            .task(id: "\(model.epoch) \(model.page)") { await model.loadAround() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.subheadline).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func book(_ layout: NotebookLayout) -> some View {
        if model.count == 0 {
            note(model.inBooks == nil ? String(localized: "Je cherche les mots de tes livres…")
                 : MorphologyService.shared.mecab == nil ? String(localized: "Pour voir ici les mots de tes livres, installe MeCab dans Réglages → IA et texte des pages. Les mots marqués d'une étoile y sont toujours.")
                 : String(localized: "Aucun mot ici pour l'instant. Touche l'étoile d'un mot, ou fais lire les pages d'un livre."))
                .background(Atelier.surface)
        } else {
            NotebookPages(model: model, double: layout.double, page: model.page, epoch: model.epoch) { page in
                AnyView(NotebookSheet(model: model, dictionary: dictionary, review: review, page: page, rowHeight: layout.rowHeight, open: open))
            }
            // Une autre taille crée d'autres pages : la reliure se choisit à la création, et tourner l'iPad pendant qu'une feuille
            // tourne laissait des morceaux de l'ancienne (vu à l'iPad simulé).
            .id(layout)
            .overlay { if layout.double { rings } }
            .overlay { Rectangle().strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)).allowsHitTesting(false) }
        }
    }

    private var rings: some View {
        VStack {
            ForEach(0..<8, id: \.self) { _ in
                Capsule().fill(Atelier.surfaceHigh).overlay { Capsule().strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)) }
                    .frame(width: 24, height: 9).frame(maxHeight: .infinity)
            }
        }
        .background { Rectangle().fill(Atelier.hairline).frame(width: Atelier.border(1)) }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var tabs: some View {
        let current = model.letter(ofPage: model.page)?.tab
        return VStack(spacing: 4) {
            ForEach(Array(NotebookIndex.tabs.enumerated()), id: \.offset) { index, kana in
                Button { model.go(to: kana) } label: {
                    Text(verbatim: kana).font(.custom(index == current ? "HiraginoSans-W6" : "HiraginoSans-W3", fixedSize: 18))
                        .frame(width: Self.tabWidth).frame(maxHeight: 56)
                        .foregroundStyle(index == current ? Atelier.onAccentInk : Atelier.textSecondary)
                        .background(index == current ? Atelier.Tint.japanese : Atelier.surfaceHigh)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
        }
        .padding(.top, 12)
    }

    /// La barre du lecteur : flèches, réglette, numéro à taper.
    private var bar: some View {
        let shown = sliding.map { Int($0) } ?? model.page
        return HStack(spacing: 10) {
            NewLayoutIconButton(icon: "chevron.left", label: String(localized: "Page précédente"), filled: true, size: 56, reach: 16) { model.turn(forward: false) }
                .disabled(model.page == 0)
            Text(verbatim: model.letter(ofPage: shown).map { String($0.kana) } ?? "").font(.custom("HiraginoSans-W6", fixedSize: 20))
                .foregroundStyle(Atelier.textPrimary).frame(width: 30)
            Slider(value: Binding(get: { sliding ?? Double(model.page) }, set: { sliding = $0 }), in: 0...Double(max(1, model.pageCount - 1))) { editing in
                guard !editing, let target = sliding else { return }
                sliding = nil
                model.go(toPage: Int(target))
            }
            .tint(Atelier.Tint.japanese).disabled(model.pageCount < 2).accessibilityLabel("Page")
            // Comme dans le lecteur : on tape le numéro directement dans la barre.
            TextField("", text: $typed, prompt: Text(verbatim: String(shown + 1)).foregroundColor(typingPage ? Atelier.textTertiary : Atelier.textPrimary))
                .font(Atelier.font(16, weight: .semibold).monospacedDigit()).multilineTextAlignment(.center)
                .keyboardType(.numbersAndPunctuation).submitLabel(.go).focused($typingPage)
                .onSubmit { if let page = Int(typed.trimmingCharacters(in: .whitespaces)) { model.go(toPage: page - 1) } }
                .frame(width: 76).padding(.vertical, 8).background(Atelier.surfaceHigh, in: Capsule())
                .accessibilityLabel("Aller à la page")
            Text(verbatim: "/ \(model.pageCount)").font(Atelier.font(15, weight: .semibold).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
            NewLayoutIconButton(icon: "chevron.right", label: String(localized: "Page suivante"), filled: true, size: 56, reach: 16) { model.turn(forward: true) }
                .disabled(!model.canGoForward)
        }
        .padding(6)
        .background(Atelier.surface, in: RoundedRectangle(cornerRadius: Atelier.corner(34), style: .continuous))
        .newLayoutBar(radius: 34)
        .onChange(of: typingPage) { _ in typed = "" }
        .background {
            GeometryReader { bar in
                Color.clear.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                    guard let keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
                    lift = min(0, keyboard.minY - 10 - bar.frame(in: .global).maxY)
                }
            }
        }
        // Le cahier ne bouge pas sous le clavier (`LexiconView`) : seule la barre monte, et seulement pour taper un numéro.
        .offset(y: typingPage ? lift : 0)
        .animation(.easeOut(duration: 0.25), value: typingPage ? lift : 0)
    }
}

/// Découpage de la place disponible : autant de mots que de lignes entières, au moins trois.
struct NotebookLayout: Hashable {
    let double: Bool, perPage: Int, rowHeight: CGFloat
    static let header: CGFloat = 36, footer: CGFloat = 30

    init(_ size: CGSize, tabs: CGFloat) {
        double = size.width - tabs >= 700
        let height = max(0, size.height - Self.header - Self.footer)
        perPage = max(3, Int(height / Atelier.scaled(140)))
        rowHeight = height / CGFloat(perPage)
    }
}

/// Une page : lectures du premier et du dernier mot en haut, une ligne par mot, numéro en bas.
private struct NotebookSheet: View {
    @ObservedObject var model: NotebookModel
    @ObservedObject var dictionary: DictionaryModel
    @ObservedObject var review: ReviewModel
    let page: Int
    let rowHeight: CGFloat
    let open: (NotebookWord) -> Void

    private static let margin: CGFloat = 48

    var body: some View {
        let words = model.sheets[page] ?? []
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: words.first?.reading ?? "")
                Spacer()
                if words.count > 1 { Text(verbatim: words.last?.reading ?? "") }
            }
            .font(.custom("HiraginoSans-W3", fixedSize: 13)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
            .padding(.leading, Self.margin + 12).padding(.trailing, 16).frame(height: NotebookLayout.header)
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            ForEach(words) { word in
                row(word).frame(height: rowHeight - 1).clipped()
                Rectangle().fill(Atelier.hairline).frame(height: 1)
            }
            Spacer(minLength: 0)
            Text(verbatim: page < model.pageCount ? String(page + 1) : "").font(Atelier.font(12).monospacedDigit()).foregroundStyle(Atelier.textTertiary)
                .frame(height: NotebookLayout.footer - 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .leading) { Rectangle().fill(Atelier.hairline).frame(width: 1).padding(.leading, Self.margin) }
        // Papier opaque, même si le thème a des panneaux translucides : une feuille qui tourne cache celle du dessous.
        .background { Atelier.canvas.overlay(Atelier.surface) }
        .task(id: words.map(\.id)) { review.loadKeys(words.map(key)) }
    }

    private func key(_ word: NotebookWord) -> String { StudyCard.key(expression: word.expression, reading: word.reading) }

    private func row(_ word: NotebookWord) -> some View {
        let entry = DictionaryModel.SavedEntry(kind: .word, expression: word.expression, reading: word.reading)
        let saved = dictionary.isSaved(entry)
        let marks = [model.inBooks?.contains(Int32(word.id)) == true ? String(localized: "Dans tes livres") : nil,
                     review.keys.contains(key(word)) ? String(localized: "En révision") : nil].compactMap { $0 }
        return HStack(alignment: .top, spacing: 0) {
            Button { dictionary.toggleSaved(entry) } label: {
                Image(systemName: saved ? "star.fill" : "star").font(Atelier.font(17))
                    .foregroundStyle(saved ? Atelier.Tint.japanese : Atelier.textTertiary)
                    .frame(width: Self.margin, height: 64).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(saved ? String(localized: "Retirer de ma liste") : String(localized: "Enregistrer"))
            Button { open(word) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    PitchedWord(reading: word.reading, downsteps: dictionary.downsteps(word.expression, word.reading)) {
                        HStack(alignment: .lastTextBaseline, spacing: 10) {
                            FuriganaWord(expression: word.expression, segments: word.furigana, size: word.expression.count > 14 ? 17 : word.expression.count > 8 ? 22 : 31)
                            if let kind = word.kind {
                                Text(verbatim: kind.label).font(Atelier.font(13)).foregroundStyle(Atelier.textTertiary).lineLimit(1)
                            }
                        }
                    }
                    ForEach(Array(word.senses.prefix(2).enumerated()), id: \.offset) { index, sense in
                        Text(verbatim: word.senses.count > 1 ? "\(index + 1). \(sense)" : sense)
                            .font(Atelier.font(16)).foregroundStyle(Atelier.textPrimary)
                            .lineLimit(word.senses.count > 1 ? 1 : 2)
                    }
                    let rest = word.forms + marks + (word.senses.count > 2 ? [String(localized: "\(word.senses.count) sens")] : [])
                    if !rest.isEmpty {
                        Text(verbatim: rest.joined(separator: " · ")).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
                    }
                }
                .padding(.leading, 12).padding(.trailing, 14).padding(.top, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private extension NotebookWord.Kind {
    var label: String {
        switch self {
        case .noun: return String(localized: "nom")
        case .suruNoun: return String(localized: "nom, verbe する")
        case .verb: return String(localized: "verbe")
        case .iAdjective: return String(localized: "adjectif (い)")
        case .naAdjective: return String(localized: "adjectif (な)")
        case .adverb: return String(localized: "adverbe")
        case .expression: return String(localized: "expression")
        }
    }
}

/// Pages qui se tournent comme du papier (`pageCurl` d'iOS) : seules les feuilles voisines existent, quel que soit le nombre de pages.
private struct NotebookPages: UIViewControllerRepresentable {
    let model: NotebookModel
    let double: Bool
    /// Lus ici pour que SwiftUI rappelle `updateUIViewController` quand ils changent.
    let page: Int, epoch: Int
    let sheet: (Int) -> AnyView

    final class Sheet: UIHostingController<AnyView> {
        let page: Int
        init(page: Int, view: AnyView) {
            self.page = page
            super.init(rootView: view)
            // Sinon chaque feuille se décale toute seule au-dessus du clavier (`ignoresSafeArea` n'y change rien, vu à l'iPad simulé).
            // Avant iOS 16.4, le décalage reste, sans autre effet.
            if #available(iOS 16.4, *) { safeAreaRegions = [] }
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let spine: UIPageViewController.SpineLocation = double ? .mid : .min
        let controller = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal, options: [.spineLocation: NSNumber(value: spine.rawValue)])
        controller.isDoubleSided = double
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        // Le toucher de bord de `pageCurl` tournerait la page au lieu d'ouvrir le mot ou de cocher l'étoile.
        for recognizer in controller.gestureRecognizers where recognizer is UITapGestureRecognizer { recognizer.isEnabled = false }
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.show(in: controller)
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: NotebookPages
        private var shown: (page: Int, epoch: Int)?
        /// Début du tour de page en cours. Changer les feuilles pendant ce temps fait planter `UIPageViewController`. Une seconde et
        /// demie au plus : iOS n'annonce pas toujours la fin d'un geste abandonné.
        private var turningSince: Date?

        init(_ parent: NotebookPages) { self.parent = parent }

        private var step: Int { parent.double ? 2 : 1 }
        /// Un cahier ouvert a toujours deux pages : la dernière peut être blanche.
        private var limit: Int { (parent.model.pageCount + step - 1) / step * step }

        private func sheet(_ page: Int) -> Sheet? {
            page >= 0 && page < limit ? Sheet(page: page, view: parent.sheet(page)) : nil
        }

        /// Un doigt tient une feuille, ou une feuille finit de tourner.
        private func isTurning(_ controller: UIPageViewController) -> Bool {
            controller.gestureRecognizers.contains { $0.state == .began || $0.state == .changed }
                || turningSince.map { Date().timeIntervalSince($0) < 1.5 } ?? false
        }

        /// Montre la page du modèle ; ne fait rien si elle est déjà là.
        func show(in controller: UIPageViewController) {
            let target = (page: parent.model.page, epoch: parent.model.epoch)
            guard shown.map({ $0 != target }) ?? true else { return }
            guard !isTurning(controller) else {
                // La fin du tour rappelle `show` ; ceci rattrape celle qu'iOS n'annonce pas.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self, weak controller] in
                    if let self, let controller { self.show(in: controller) }
                }
                return
            }
            let sheets = (0..<step).compactMap { sheet(target.page + $0) }
            guard sheets.count == step else { return }
            let from = shown
            // Une feuille à la fois : un saut (intercalaire, réglette) s'ouvre directement.
            let animated = from?.epoch == target.epoch && abs(target.page - (from?.page ?? 0)) == step && !UIAccessibility.isReduceMotionEnabled
            shown = target
            turningSince = animated ? Date() : nil
            controller.setViewControllers(sheets, direction: target.page >= from?.page ?? 0 ? .forward : .reverse, animated: animated) { [weak self, weak controller] _ in
                guard animated, let self, let controller else { return }
                self.turningSince = nil
                // Flèche touchée pendant le tour de page : la page demandée s'ouvre maintenant.
                DispatchQueue.main.async { self.show(in: controller) }
            }
        }

        func pageViewController(_ controller: UIPageViewController, viewControllerBefore current: UIViewController) -> UIViewController? {
            (current as? Sheet).flatMap { sheet($0.page - 1) }
        }

        func pageViewController(_ controller: UIPageViewController, viewControllerAfter current: UIViewController) -> UIViewController? {
            (current as? Sheet).flatMap { sheet($0.page + 1) }
        }

        func pageViewController(_ controller: UIPageViewController, willTransitionTo pending: [UIViewController]) { turningSince = Date() }

        func pageViewController(_ controller: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController],
                                transitionCompleted completed: Bool) {
            turningSince = nil
            if shown?.epoch != parent.model.epoch {
                // Le choix ou le découpage a changé sous le doigt : ce numéro de page ne veut plus rien dire.
                shown = nil
            } else if completed, let page = (controller.viewControllers?.first as? Sheet)?.page {
                shown = (page, parent.model.epoch)
                parent.model.go(toPage: page)
            }
            show(in: controller)
        }
    }
}
