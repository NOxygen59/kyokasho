// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

// Fenêtres dessinées par l'app (demande de NOxygen59 du 29/12/2026, PLAN-FENETRES-MAISON-001) : questions, feuilles, bulles, menus et
// listes de choix prennent la forme et les couleurs du thème, plus celles d'iPadOS. Une seule mécanique dessous, `LayerPresenter` :
// une présentation plein écran transparente. La fenêtre reste donc dans l'arbre de la vue qui l'ouvre (mêmes données, même `dismiss`),
// au-dessus de tout, et une seule à la fois par écran, comme avec les fenêtres d'iPadOS.

// MARK: - Mécanique

/// Ferme la fenêtre ouverte. Une action ne part qu'une fois la fenêtre partie : elle peut alors en ouvrir une autre sans attente.
@MainActor final class LayerCloser: ObservableObject {
    @Published fileprivate var isShown = false
    fileprivate var action: (() -> Void)?
    /// Vrai : toucher à côté ne ferme pas.
    fileprivate var isLocked = false
    /// Une fermeture reste à finir (`LayerPresenter.closed`) : elle ne se fait jamais deux fois.
    fileprivate var isOwed = false

    func callAsFunction(then action: (() -> Void)? = nil) {
        guard isShown else { return } // un deuxième toucher pendant la fermeture ne compte pas
        self.action = action
        isShown = false
    }
}

private struct LayerCloserKey: EnvironmentKey { static let defaultValue: LayerCloser? = nil }

extension EnvironmentValues {
    /// Fenêtre dans laquelle se trouve la vue ; `nil` hors d'une fenêtre dessinée par l'app.
    var layerCloser: LayerCloser? {
        get { self[LayerCloserKey.self] }
        set { self[LayerCloserKey.self] = newValue }
    }
}

private struct LayerLevelKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
    /// Nombre de fenêtres de l'app sous la vue.
    fileprivate var layerLevel: Int {
        get { self[LayerLevelKey.self] }
        set { self[LayerLevelKey.self] = newValue }
    }
}

/// Fenêtres de l'app ouvertes l'une sur l'autre.
@MainActor private final class LayerStack: ObservableObject {
    static let shared = LayerStack()
    @Published var count = 0
}

/// Un écran sous une fenêtre ne bouge pas quand le clavier s'ouvre pour elle : sans cela, toute la bibliothèque remontait derrière
/// « Renommer ». À poser à la racine de l'app et de chaque écran plein.
private struct KeyboardShield: ViewModifier {
    @ObservedObject private var stack = LayerStack.shared
    @Environment(\.layerLevel) private var level
    @State private var isShielded = false

    func body(content: Content) -> some View {
        content.ignoresSafeArea(isShielded ? .keyboard : [], edges: .bottom)
            .task(id: stack.count > level) {
                // Le clavier finit de descendre après la fenêtre.
                if stack.count <= level {
                    do { try await Task.sleep(nanoseconds: 450_000_000) } catch { return }
                }
                isShielded = stack.count > level
            }
    }
}

extension View {
    /// Voir `KeyboardShield`.
    func appScreenRoot() -> some View { modifier(KeyboardShield()) }
}

/// Fond transparent, et fermeture en fondu court : le glissement d'iPadOS laissait l'écran sourd une demi-seconde.
/// iOS 16.0 à 16.3 n'a pas `presentationBackground`, et iOS 17 l'oublie parfois (bulle de la note flottante : le livre devenait tout
/// noir derrière). La vue d'iPadOS est donc toujours éclaircie à la main.
private struct ClearBackdrop: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) { content.background(Probe()).presentationBackground(.clear) } else { content.background(Probe()) }
    }

    private struct Probe: UIViewRepresentable {
        func makeUIView(context: Context) -> ProbeView { ProbeView() }
        func updateUIView(_ view: ProbeView, context: Context) { view.clear() }
    }

    private final class ProbeView: UIView {
        private weak var host: UIViewController?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let next = responder, !(next is UIViewController) { responder = next.next }
            var controller = responder as? UIViewController
            while let parent = controller?.parent { controller = parent }
            guard controller?.presentingViewController != nil else { return }
            controller?.transitioningDelegate = QuickFade.shared
            host = controller
            clear()
            settle()
            DispatchQueue.main.async { [weak self] in self?.settle() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            clear()
        }

        func clear() { host?.viewIfLoaded?.backgroundColor = .clear }

        /// La fenêtre est à sa place dès sa première image. iOS 16 garde son glissement par le bas, même refusé par la transaction
        /// (`open`) : le cadre éclairé d'un appui long montait jusqu'à la vue touchée (son iPad, 01/01/2027).
        private func settle() { host?.viewIfLoaded?.layer.removeAllAnimations() }
    }
}

/// Départ d'une fenêtre de l'app. L'arrivée est dessinée par `LayerStage`.
private final class QuickFade: NSObject, UIViewControllerTransitioningDelegate, UIViewControllerAnimatedTransitioning {
    static let shared = QuickFade()

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? { self }
    func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval { 0.1 }
    func animateTransition(using context: UIViewControllerContextTransitioning) {
        let window = context.view(forKey: .from)
        UIView.animate(withDuration: 0.1) { window?.alpha = 0 } completion: { _ in context.completeTransition(!context.transitionWasCancelled) }
    }
}

/// Ouvre `window` au-dessus de tout, sans le glissement d'iPadOS.
///
/// Posée **sur** la vue qui l'ouvre, comme une feuille d'iPadOS, jamais dans son fond : une ligne de liste refait son fond à chaque mise à
/// jour de la page, et un groupe de lignes en a un par ligne. La fenêtre clignotait en perdant sa saisie, ou existait en plusieurs exemplaires.
struct LayerPresenter<Window: View>: ViewModifier {
    @Binding var isPresented: Bool
    /// Faux : l'état de l'appelant se referme d'abord, comme pour une feuille. Vrai : l'action passe avant, elle lit encore ce qui était demandé.
    var actsFirst = true
    /// Bulle ou menu : la place de la vue à l'écran est mesurée avant l'ouverture.
    var isAnchored = false
    var onDismiss: (() -> Void)?
    @ViewBuilder let window: (_ anchor: CGRect) -> Window

    @StateObject private var closer = LayerCloser()
    @State private var anchor = CGRect.zero
    /// L'appelant a retiré la fenêtre lui-même : aucun de ses boutons n'a été touché.
    @State private var isWithdrawn = false
    @Environment(\.layerLevel) private var level

    func body(content: Content) -> some View {
        content
            .background {
                if isAnchored, isPresented {
                    GeometryReader { place in
                        let frame = place.frame(in: .global)
                        Color.clear.onAppear { anchor = frame; open() }.onChange(of: frame) { anchor = $0 }
                    }
                }
            }
            .fullScreenCover(isPresented: $closer.isShown, onDismiss: closed) {
                window(anchor).appScreenRoot().environment(\.layerCloser, closer).environment(\.layerLevel, level + 1)
                    .modifier(ClearBackdrop())
                    .onAppear { LayerStack.shared.count += 1 }.onDisappear { LayerStack.shared.count -= 1 }
            }
            .onAppear { if isPresented, !isAnchored { open() } }
            .onChange(of: closer.isShown) { isShown in
                // SwiftUI oublie `onDismiss` quand une autre fenêtre est demandée au même instant (un message d'erreur, par exemple) :
                // l'appelant se croyait encore ouvert, et la fenêtre ne s'ouvrait plus jusqu'au redémarrage (relecture Opus, 29/12/2026).
                if !isShown { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if !closer.isShown { closed() } } }
            }
            .onChange(of: isPresented) { isAsked in
                if isAsked {
                    if !isAnchored { open() }
                } else if closer.isShown {
                    isWithdrawn = true
                    closer.isShown = false
                }
            }
    }

    private func open() {
        guard !closer.isShown else { return }
        closer.isLocked = false
        closer.isOwed = true
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { closer.isShown = true }
    }

    private func closed() {
        guard closer.isOwed else { return }
        closer.isOwed = closer.isShown // déjà rouverte : sa prochaine fermeture compte aussi
        let action = closer.action, wasWithdrawn = isWithdrawn
        closer.action = nil
        isWithdrawn = false
        if !wasWithdrawn {
            if actsFirst { action?() }
            isPresented = false
            if !actsFirst { action?() }
        }
        onDismiss?()
        // Redemandée pendant qu'elle partait : elle revient, avec son nouveau contenu.
        if wasWithdrawn, isPresented { open() }
    }
}

// MARK: - Dessin

/// Le voile, la fenêtre au milieu, son arrivée. `onOutside` : toucher à côté ; `nil` : seul un bouton ferme.
private struct LayerStage<Window: View>: View {
    var dims = true
    let onOutside: (() -> Void)?
    @ViewBuilder let window: Window
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            (dims ? Atelier.scrim.opacity(0.5) : Color.clear).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { onOutside?() }.accessibilityHidden(true)
            window.scaleEffect(isVisible ? 1 : 0.97)
            if let onOutside {
                // Touche Échap d'un clavier.
                Button("", action: onOutside).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .opacity(isVisible ? 1 : 0)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { isVisible = true } }
    }
}

extension View {
    /// Fond, trait et ombre d'une fenêtre : ceux des panneaux du thème, toujours pleins (du texte passe derrière).
    func layerPanel(radius: CGFloat = Atelier.radius) -> some View {
        let shape = StyledPanelShape(radius: radius, kind: AppStyle.current.panelShape)
        return background(Atelier.surface).clipShape(shape)
            .overlay { shape.strokeBorder(AppStyle.current.edgeColor, lineWidth: Atelier.border(1)).allowsHitTesting(false) }
            .atelierShapeShadow(shape, opacity: 0.35, radius: 24, y: 10)
    }
}

// MARK: - Questions

/// Place d'un élément dans une question : les champs en haut, les boutons en bas, « Annuler » à gauche.
private enum QuestionPlace { case field, cancel, choice, spare }
private struct QuestionPlaceKey: LayoutValueKey { static let defaultValue = QuestionPlace.field }

/// Boutons côte à côte à droite s'ils tiennent, sinon l'un sous l'autre. Le bouton de secours (`spare`) ne sort que s'il manque.
private struct QuestionLayout: Layout {
    /// Vrai : il faut un « Annuler ». Faux : il faut au moins un bouton.
    let needsCancel: Bool
    private static let spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 420
        return CGSize(width: width, height: frames(width, subviews).values.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = frames(bounds.width, subviews)
        for index in subviews.indices {
            guard let frame = frames[index] else { subviews[index].place(at: CGPoint(x: -10_000, y: -10_000), proposal: .zero); continue }
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ width: CGFloat, _ subviews: Subviews) -> [Int: CGRect] {
        func all(_ place: QuestionPlace) -> [Int] { subviews.indices.filter { subviews[$0][QuestionPlaceKey.self] == place } }
        let cancel = all(.cancel), choices = all(.choice)
        let first = (needsCancel ? cancel.isEmpty : cancel.isEmpty && choices.isEmpty) ? all(.spare) : cancel
        var frames: [Int: CGRect] = [:], y: CGFloat = 0
        for index in all(.field) {
            let height = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            guard height > 0 else { continue }
            frames[index] = CGRect(x: 0, y: y, width: width, height: height)
            y += height + Self.spacing
        }
        let row = first + choices, sizes = row.map { subviews[$0].sizeThatFits(.unspecified) }
        let total = sizes.reduce(0) { $0 + $1.width } + Self.spacing * CGFloat(max(0, row.count - 1))
        if y > 0 { y += 6 }
        if total <= width, row.count < 4 {
            var x = width - total
            for (index, size) in zip(row, sizes) {
                frames[index] = CGRect(x: x, y: y, width: size.width, height: size.height)
                x += size.width + Self.spacing
            }
        } else {
            for index in choices + first {
                let height = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                frames[index] = CGRect(x: 0, y: y, width: width, height: height)
                y += height + 10
            }
        }
        return frames
    }
}

/// Bouton d'une question : « Annuler » en contour, le choix en plein, en rouge quand il détruit. Ferme la fenêtre, puis agit.
private struct QuestionButtonStyle: PrimitiveButtonStyle {
    let closer: LayerCloser?
    var isSpare = false

    func makeBody(configuration: Configuration) -> some View {
        let isCancel = isSpare || configuration.role == .cancel
        Button(role: configuration.role) { closer?(then: configuration.trigger) } label: { configuration.label }
            .buttonStyle(WindowButtonStyle(isCancel: isCancel, isDestructive: configuration.role == .destructive))
            .layoutValue(key: QuestionPlaceKey.self, value: isSpare ? .spare : isCancel ? .cancel : .choice)
    }
}

/// Bouton au pied d'une petite fenêtre : contour pour « Annuler », plein pour le choix.
struct WindowButtonStyle: ButtonStyle {
    var isCancel = false, isDestructive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous)
        configuration.label.font(Atelier.font(16, weight: .semibold)).multilineTextAlignment(.center)
            .padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(isCancel ? Atelier.textPrimary : isDestructive ? Color.white : Atelier.onAccentInk)
            .background(isCancel ? Color.clear : isDestructive ? Color.red : Atelier.Tint.read, in: shape)
            .overlay { if isCancel { shape.strokeBorder(Atelier.textSecondary, lineWidth: Atelier.border(1)) } }
            .contentShape(shape).opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.4)
    }
}

/// Champ de saisie d'une question, prêt à écrire dès l'ouverture.
private struct QuestionFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View { Field(field: configuration) }

    private struct Field<F: View>: View {
        let field: F
        @FocusState private var isFocused: Bool
        var body: some View {
            field.textFieldStyle(.plain).focused($isFocused).font(Atelier.font(17)).foregroundStyle(Atelier.textPrimary)
                .padding(.horizontal, 14).frame(minHeight: 46).frame(maxWidth: .infinity, alignment: .leading)
                .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous).strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)).allowsHitTesting(false) }
                .onAppear { isFocused = true }
        }
    }
}

private struct QuestionWindow<Actions: View, Message: View>: View {
    let title: Text
    /// Vrai : un choix que l'on peut quitter en touchant à côté ; faux : une question qui attend sa réponse.
    let isChoice: Bool
    let actions: Actions
    let message: Message
    @Environment(\.layerCloser) private var closer

    var body: some View {
        LayerStage(onOutside: isChoice ? { closer?() } : nil) {
            VStack(alignment: .leading, spacing: 0) {
                // Le titre reprend parfois celui d'un livre, sans limite : il défile avec le message, jamais les boutons.
                ViewThatFits(in: .vertical) {
                    text
                    ScrollView { text }
                }
                QuestionLayout(needsCancel: isChoice) {
                    actions.buttonStyle(QuestionButtonStyle(closer: closer)).textFieldStyle(QuestionFieldStyle())
                    Button(isChoice ? String(localized: "Annuler") : String(localized: "OK")) {}.buttonStyle(QuestionButtonStyle(closer: closer, isSpare: true))
                }
                .padding(.top, 22)
            }
            .padding(26).frame(width: 480).layerPanel().padding(.vertical, 24)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 10) {
            title.font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if Message.self != EmptyView.self {
                message.font(Atelier.font(16)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    private func question<A: View, M: View>(_ title: Text, _ isPresented: Binding<Bool>, isChoice: Bool, @ViewBuilder _ actions: @escaping () -> A, @ViewBuilder _ message: @escaping () -> M) -> some View {
        modifier(LayerPresenter(isPresented: isPresented) { _ in QuestionWindow(title: title, isChoice: isChoice, actions: actions(), message: message()) })
    }

    /// Question à laquelle il faut répondre (l'alerte d'iPadOS, dessinée par l'app). Sans bouton, « OK » est ajouté.
    func appAlert<A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        question(Text(title), isPresented, isChoice: false, actions, message)
    }

    func appAlert<A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A) -> some View {
        question(Text(title), isPresented, isChoice: false, actions) { EmptyView() }
    }

    @_disfavoredOverload
    func appAlert<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        question(Text(title), isPresented, isChoice: false, actions, message)
    }

    @_disfavoredOverload
    func appAlert<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A) -> some View {
        question(Text(title), isPresented, isChoice: false, actions) { EmptyView() }
    }

    /// `data` : ce dont parle la question, gardé jusqu'à la réponse.
    func appAlert<T, A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: @escaping (T) -> A, @ViewBuilder message: @escaping (T) -> M) -> some View {
        question(Text(title), isPresented, isChoice: false, { if let data { actions(data) } }) { if let data { message(data) } }
    }

    func appAlert<T, A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: @escaping (T) -> A) -> some View {
        question(Text(title), isPresented, isChoice: false, { if let data { actions(data) } }) { EmptyView() }
    }

    /// Choix que l'on peut abandonner en touchant à côté (la confirmation d'iPadOS). « Annuler » est ajouté s'il manque.
    func appConfirmation<A: View, M: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        question(Text(title), isPresented, isChoice: true, actions, message)
    }

    func appConfirmation<A: View>(_ title: LocalizedStringKey, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A) -> some View {
        question(Text(title), isPresented, isChoice: true, actions) { EmptyView() }
    }

    @_disfavoredOverload
    func appConfirmation<S: StringProtocol, A: View, M: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A, @ViewBuilder message: @escaping () -> M) -> some View {
        question(Text(title), isPresented, isChoice: true, actions, message)
    }

    @_disfavoredOverload
    func appConfirmation<S: StringProtocol, A: View>(_ title: S, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> A) -> some View {
        question(Text(title), isPresented, isChoice: true, actions) { EmptyView() }
    }
}

// MARK: - Grandes fenêtres et bulles

/// Taille d'une fenêtre : `form` pour un écran de réglages ou une liste, `compact` pour peu de contenu, `wide` pour deux colonnes,
/// `framed` pour un contenu qui dessine déjà son cadre (fiche d'un mot).
enum LayerSize {
    case form, compact, wide, framed

    fileprivate var limit: CGSize {
        switch self {
        case .form, .framed: return CGSize(width: 704, height: 900)
        case .compact: return CGSize(width: 600, height: 560)
        case .wide: return CGSize(width: 1060, height: 880)
        }
    }
}

private struct SheetWindow<Content: View>: View {
    let size: LayerSize
    let content: Content
    @Environment(\.layerCloser) private var closer

    var body: some View {
        LayerStage(onOutside: { if closer?.isLocked == false { closer?() } }) {
            content.frame(maxWidth: size.limit.width, maxHeight: size.limit.height)
                .environment(\.horizontalSizeClass, size == .wide ? .regular : .compact)
                .modifier(Frame(isDrawn: size != .framed)).padding(24)
                .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
    }
}

private struct Frame: ViewModifier {
    let isDrawn: Bool
    /// Lu pour redessiner le cadre quand le thème change dans la fenêtre ouverte (Réglages).
    @Environment(\.themeRevision) private var revision
    func body(content: Content) -> some View {
        let _ = revision
        if isDrawn { content.layerPanel() } else { content }
    }
}

/// Garde le dernier objet montré : la fenêtre ne se vide pas pendant qu'elle se ferme.
private struct ItemSheet<Item: Identifiable, Window: View>: ViewModifier {
    @Binding var item: Item?
    let size: LayerSize
    let onDismiss: (() -> Void)?
    @ViewBuilder let window: (Item) -> Window
    @State private var kept: Item?

    func body(content: Content) -> some View {
        content.modifier(LayerPresenter(isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }), actsFirst: false, onDismiss: { kept = nil; onDismiss?() }) { _ in
            if let shown = item ?? kept {
                SheetWindow(size: size, content: window(shown).id(shown.id)).onAppear { kept = shown }
            }
        })
    }
}

extension View {
    /// Grande fenêtre au milieu de l'écran (la feuille d'iPadOS, dessinée par l'app). Se ferme par ses boutons, ou en touchant à côté sauf
    /// `appDismissDisabled`.
    func appSheet<Window: View>(isPresented: Binding<Bool>, size: LayerSize = .form, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Window) -> some View {
        modifier(LayerPresenter(isPresented: isPresented, actsFirst: false, onDismiss: onDismiss) { _ in SheetWindow(size: size, content: content()) })
    }

    func appSheet<Item: Identifiable, Window: View>(item: Binding<Item?>, size: LayerSize = .form, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Window) -> some View {
        modifier(ItemSheet(item: item, size: size, onDismiss: onDismiss, window: content))
    }

    /// Bulle posée contre la vue qui l'ouvre.
    func appPopover<Window: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Window) -> some View {
        modifier(LayerPresenter(isPresented: isPresented, actsFirst: false, isAnchored: true) { anchor in PopoverWindow(anchor: anchor, content: content()) })
    }

    /// Écran entier de l'app (Étudier, Dictionnaire…).
    func appScreen<Window: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Window) -> some View {
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) { content().appScreenRoot() }
    }

    func appScreen<Item: Identifiable, Window: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Window) -> some View {
        fullScreenCover(item: item, onDismiss: onDismiss) { content($0).appScreenRoot() }
    }

    /// Fenêtre qui appartient à iPadOS et que l'app n'a pas le droit de dessiner : choix d'un fichier, partage. Rien d'autre.
    func systemSheet<Window: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Window) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
    }

    func systemSheet<Item: Identifiable, Window: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Window) -> some View {
        sheet(item: item, onDismiss: onDismiss, content: content)
    }

    /// Un travail est en cours ou non enregistré : toucher à côté ne ferme plus la fenêtre.
    func appDismissDisabled(_ isDisabled: Bool) -> some View { modifier(DismissLock(isDisabled: isDisabled)) }
}

private struct DismissLock: ViewModifier {
    let isDisabled: Bool
    @Environment(\.layerCloser) private var closer

    func body(content: Content) -> some View {
        content.interactiveDismissDisabled(isDisabled)
            .onAppear { closer?.isLocked = isDisabled }
            .onChange(of: isDisabled) { closer?.isLocked = $0 }
    }
}

private struct PopoverWindow<Content: View>: View {
    let anchor: CGRect
    let content: Content
    @Environment(\.layerCloser) private var closer

    var body: some View {
        LayerStage(dims: false, onOutside: { if closer?.isLocked == false { closer?() } }) {
            AnchoredLayout(anchor: anchor) { content.layerPanel(radius: Atelier.corner(14)) }.ignoresSafeArea(.container)
        }
    }
}
