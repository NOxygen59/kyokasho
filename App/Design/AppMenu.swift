// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI
import UIKit.UIGestureRecognizerSubclass

// Menus, appuis longs et listes de choix dessinés par l'app (PLAN-FENETRES-MAISON-001). `Menu`, `Picker`, `Divider` et `tag` portent
// exprès les noms de SwiftUI et s'écrivent comme eux : dans ce module, ce sont ceux-ci que Swift prend, et tout nouvel écran avec.

// MARK: - Liste ancrée

/// Sous-menu ouvert à côté de sa ligne.
private struct SubMenu: Identifiable {
    let id = UUID()
    let anchor: CGRect
    let content: AnyView
}

/// Menus ouverts les uns depuis les autres, dans une même fenêtre.
@MainActor private final class MenuLevels: ObservableObject {
    @Published var open: [SubMenu] = []
}

private struct MenuDepthKey: EnvironmentKey { static let defaultValue: Int? = nil }
private struct MenuLevelsKey: EnvironmentKey { static let defaultValue: MenuLevels? = nil }
private struct MenuOpenKey: EnvironmentKey { static let defaultValue: Set<UUID> = [] }

extension EnvironmentValues {
    /// Profondeur du menu où se trouve la vue ; `nil` hors d'un menu.
    fileprivate var menuDepth: Int? {
        get { self[MenuDepthKey.self] }
        set { self[MenuDepthKey.self] = newValue }
    }
    fileprivate var menuLevels: MenuLevels? {
        get { self[MenuLevelsKey.self] }
        set { self[MenuLevelsKey.self] = newValue }
    }
    /// Sous-menus ouverts : leur ligne reste marquée.
    fileprivate var openMenus: Set<UUID> {
        get { self[MenuOpenKey.self] }
        set { self[MenuOpenKey.self] = newValue }
    }
}

/// Pose sa vue au plus près de `anchor`, dessous, dessus ou à côté, toujours entière à l'écran ; trop haute, elle défile.
struct AnchoredLayout: Layout {
    let anchor: CGRect
    /// À côté de l'ancre (sous-menu) au lieu de dessous.
    var isBeside = false
    /// `top` laisse voir l'heure et la batterie ; `overlap` : une liste à peine trop haute mord sur son ancre au lieu de défiler.
    private static let margin: CGFloat = 12, top: CGFloat = 28, gap: CGFloat = 8, overlap: CGFloat = 40

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let area = CGRect(x: bounds.minX + Self.margin, y: bounds.minY + Self.top, width: bounds.width - 2 * Self.margin, height: bounds.height - Self.top - Self.margin)
        // `anchor` est donné dans l'écran ; ces bornes peuvent commencer plus haut (bande de l'heure).
        let anchor = anchor.offsetBy(dx: bounds.minX, dy: bounds.minY)
        for view in subviews {
            let ideal = view.sizeThatFits(.unspecified), width = min(ideal.width, area.width), height: CGFloat, x: CGFloat, y: CGFloat
            if isBeside {
                height = min(ideal.height, area.height)
                x = anchor.maxX + Self.gap + width <= area.maxX ? anchor.maxX + Self.gap : anchor.minX - Self.gap - width
                y = anchor.minY
            } else {
                let below = area.maxY - anchor.maxY - Self.gap, above = anchor.minY - Self.gap - area.minY, isBelow = ideal.height <= below || below >= above
                height = min(ideal.height, max(120, (isBelow ? below : above) + Self.overlap))
                // À droite de l'écran, la liste s'aligne sur le bord droit de son bouton : elle ne déborde pas de la fenêtre.
                x = anchor.midX > area.midX ? anchor.maxX - width : anchor.minX
                y = isBelow ? anchor.maxY + Self.gap : anchor.minY - Self.gap - height
            }
            view.place(at: CGPoint(x: min(max(x, area.minX), max(area.minX, area.maxX - width)), y: min(max(y, area.minY), max(area.minY, area.maxY - height))),
                       proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

/// Les lignes d'un menu et ses sous-menus. `lit` : la vue touchée reste claire, le reste passe sous le voile (appui long).
private struct MenuWindow<Content: View>: View {
    let anchor: CGRect
    var isLit = false
    @ViewBuilder let content: Content
    @StateObject private var levels = MenuLevels()
    @Environment(\.layerCloser) private var closer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false

    var body: some View {
        ZStack {
            Color.clear.contentShape(Rectangle()).onTapGesture { closer?() }.accessibilityLabel("Fermer le menu").accessibilityAddTraits(.isButton)
            if isLit {
                Path {
                    $0.addRect(CGRect(x: -2000, y: -2000, width: 6000, height: 6000))
                    $0.addPath(RoundedRectangle(cornerRadius: MenuShape.radius, style: .continuous).path(in: Lift.frame(anchor, amount: reduceMotion ? 0 : 1).insetBy(dx: -8, dy: -8)))
                }
                .fill(Atelier.scrim.opacity(0.5), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            }
            AnchoredLayout(anchor: isLit ? anchor.insetBy(dx: 0, dy: -8) : anchor) { list(content, depth: 0).modifier(MenuArrival(anchor: anchor)) }
            ForEach(Array(levels.open.enumerated()), id: \.element.id) { index, sub in
                AnchoredLayout(anchor: sub.anchor, isBeside: true) { list(sub.content, depth: index + 1).modifier(MenuArrival(anchor: sub.anchor)) }
            }
            Button("") { closer?() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .ignoresSafeArea()
        .opacity(isVisible ? 1 : 0)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { isVisible = true } }
        .environment(\.menuLevels, levels).environment(\.openMenus, Set(levels.open.map(\.id)))
    }

    private func list<C: View>(_ rows: C, depth: Int) -> some View {
        let lines = VStack(alignment: .leading, spacing: 0) { rows }.frame(minWidth: 220, maxWidth: 420, alignment: .leading).padding(.vertical, 6)
        // Sous `ignoresSafeArea`, une `ScrollView` ne répond pas dans ses 24 premiers points (la bande de l'heure) : la moitié de
        // la première ligne était sourde (vu le 01/01/2027). Une liste qui tient à l'écran s'en passe.
        return ViewThatFits(in: .vertical) { lines; ScrollView { lines } }
        .buttonStyle(MenuRowStyle(closer: closer)).toggleStyle(MenuToggleStyle(closer: closer)).labelStyle(MenuLabelStyle())
        .foregroundStyle(Atelier.textPrimary).font(Atelier.font(16))
        .environment(\.menuDepth, depth)
        .layerPanel(radius: MenuShape.radius)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
    }
}

// MARK: - Mouvements (maquette A, choisie le 01/01/2027)

/// Arrondi des menus et de la vue éclairée, même dans un thème à angles droits : la maquette choisie est celle de Vermillon.
@MainActor private enum MenuShape { static var radius: CGFloat { max(14, Atelier.corner(14)) } }

/// La vue touchée s'enfonce pendant l'appui (-1), puis se soulève quand son menu s'ouvre (1). En points au plus : une ligne large ne sort pas de sa liste.
private struct Lift: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    private static func scale(_ size: CGSize, _ amount: CGFloat) -> CGFloat { 1 + amount * min(0.03, 14 / max(size.width, size.height, 1)) }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let scale = Self.scale(size, amount)
        return ProjectionTransform(CGAffineTransform(translationX: size.width / 2, y: size.height / 2).scaledBy(x: scale, y: scale).translatedBy(x: -size.width / 2, y: -size.height / 2))
    }

    /// Place de la vue une fois soulevée : le voile s'ouvre à cet endroit.
    static func frame(_ frame: CGRect, amount: CGFloat) -> CGRect {
        let grown = scale(frame.size, amount) - 1
        return frame.insetBy(dx: -frame.width * grown / 2, dy: -frame.height * grown / 2)
    }
}

/// La liste sort de la vue qui l'ouvre, avec un petit rebond.
private struct MenuArrival: ViewModifier {
    let anchor: CGRect
    @State private var origin = UnitPoint.top
    @State private var isHere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.scaleEffect(isHere || reduceMotion ? 1 : 0.72, anchor: origin)
            .background {
                GeometryReader { place in
                    Color.clear.onAppear {
                        let frame = place.frame(in: .global)
                        // Milieu de ce que la liste et la vue ont en commun, ramené au bord le plus proche.
                        let x = (max(frame.minX, anchor.minX) + min(frame.maxX, anchor.maxX)) / 2, y = (max(frame.minY, anchor.minY) + min(frame.maxY, anchor.maxY)) / 2
                        origin = UnitPoint(x: min(1, max(0, (x - frame.minX) / max(1, frame.width))), y: min(1, max(0, (y - frame.minY) / max(1, frame.height))))
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.7)) { isHere = true }
                    }
                }
            }
    }
}

// MARK: - Lignes

/// Ligne d'un menu : ferme, puis agit. Une ligne de sous-menu (`opens`) reste ouverte.
private struct MenuRowStyle: PrimitiveButtonStyle {
    let closer: LayerCloser?
    var isOpen = false
    var opens = false

    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) { if opens { configuration.trigger() } else { closer?(then: configuration.trigger) } } label: { configuration.label }
            .buttonStyle(Look(isDestructive: configuration.role == .destructive, isOpen: isOpen))
    }

    private struct Look: ButtonStyle {
        let isDestructive, isOpen: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.multilineTextAlignment(.leading).lineLimit(3)
                .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .foregroundStyle(isOpen ? Atelier.canvas : isDestructive ? Color.red : Atelier.textPrimary)
                .background {
                    RoundedRectangle(cornerRadius: MenuShape.radius - 5, style: .continuous)
                        .fill(isOpen ? Atelier.textPrimary : configuration.isPressed || isHovered ? Atelier.surfaceHigh : Color.clear)
                        // Marquée dès le toucher, effacée en douceur.
                        .animation(configuration.isPressed || isOpen ? nil : .easeOut(duration: 0.25), value: configuration.isPressed)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                }
                .overlay(alignment: .top) { Rectangle().fill(Atelier.hairline).frame(height: 1).offset(y: -1) }
                .contentShape(Rectangle()).opacity(isEnabled ? 1 : 0.4).onHover { isHovered = $0 }
        }
    }
}

/// Icône d'abord, dans une colonne fixe : les titres s'alignent.
private struct MenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.font(Atelier.font(16)).frame(width: 24)
            configuration.title
        }
    }
}

private struct MenuToggleStyle: ToggleStyle {
    let closer: LayerCloser?
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 12)
                Image(systemName: "checkmark").font(Atelier.font(15, weight: .semibold)).opacity(configuration.isOn ? 1 : 0)
            }
        }
        .buttonStyle(MenuRowStyle(closer: closer)).accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

/// Trait entre deux groupes d'un menu ; ailleurs, le trait de SwiftUI.
struct Divider: View {
    @Environment(\.menuDepth) private var depth
    var body: some View { if depth == nil { SwiftUI.Divider() } else { Rectangle().fill(Atelier.textSecondary.opacity(AppStyle.current.cornerScale == 0 ? 1 : 0.4)).frame(height: 2) } }
}

extension Text {
    /// Légende d'un groupe de lignes, dans un menu : elle ne se touche pas.
    func menuCaption() -> some View {
        font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.textSecondary).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
    }
}

// MARK: - Menu

/// Bouton qui ouvre un menu ; dans un menu, ligne qui ouvre un sous-menu à côté. `primaryAction` : un toucher agit, un appui long ouvre.
struct Menu<Label: View, Content: View>: View {
    private let content: () -> Content
    private let label: Label
    private let primaryAction: (() -> Void)?
    @State private var isOpen = false
    @Environment(\.menuDepth) private var depth

    init(@ViewBuilder content: @escaping () -> Content, @ViewBuilder label: () -> Label, primaryAction: (() -> Void)? = nil) {
        self.content = content
        self.label = label()
        self.primaryAction = primaryAction
    }

    var body: some View {
        if let depth { SubMenuRow(depth: depth, content: content, label: label) } else {
            Button { if let primaryAction { primaryAction() } else { isOpen = true } } label: { label }
                .modifier(LongPress(isEnabled: primaryAction != nil) { isOpen = true })
                .modifier(LayerPresenter(isPresented: $isOpen, isAnchored: true) { MenuWindow(anchor: $0, content: content) })
        }
    }
}

extension Menu where Label == Text {
    init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping () -> Content) { self.init(content: content) { Text(title) } }
}

private struct SubMenuRow<Label: View, Content: View>: View {
    let depth: Int
    let content: () -> Content
    let label: Label
    @Environment(\.menuLevels) private var levels
    @Environment(\.openMenus) private var openMenus
    @Environment(\.layerCloser) private var closer
    @State private var frame = CGRect.zero
    @State private var opened: UUID?

    private var isOpen: Bool { opened.map(openMenus.contains) ?? false }

    var body: some View {
        Button {
            guard let levels else { return }
            let isOpen = isOpen
            levels.open.removeSubrange(min(depth, levels.open.count)...)
            guard !isOpen else { return }
            let sub = SubMenu(anchor: frame, content: AnyView(content()))
            opened = sub.id
            levels.open.append(sub)
        } label: {
            HStack(spacing: 12) {
                label
                Spacer(minLength: 12)
                Image(systemName: "chevron.right").font(Atelier.font(13, weight: .semibold)).opacity(0.7)
            }
        }
        .buttonStyle(MenuRowStyle(closer: closer, isOpen: isOpen, opens: true))
        .background { GeometryReader { place in Color.clear.onAppear { frame = place.frame(in: .global) }.onChange(of: place.frame(in: .global)) { frame = $0 } } }
    }
}

// MARK: - Appui long

/// Coupe le toucher en cours : sinon le bouton sous le doigt partirait au relâchement.
@MainActor private enum TouchCanceller {
    static func cancel() {
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows { visit(window) }
        }
    }

    private static func visit(_ view: UIView) {
        for recognizer in view.gestureRecognizers ?? [] where recognizer.isEnabled && recognizer.numberOfTouches > 0 && !(recognizer is SecondaryPress) {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
        view.subviews.forEach(visit)
    }
}

/// Reconnu dès l'appui du bouton droit : au relâchement, le bouton dessous aurait déjà agi (le livre s'ouvrait sous son menu).
private final class SecondaryPress: UIGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        state = event.buttonMask.contains(.secondary) ? .recognized : .failed
    }
}

/// Clic droit d'une souris ou d'un trackpad : SwiftUI ne le donne pas. La vue survolée se déclare, la fenêtre écoute le clic.
@MainActor final class SecondaryClick: NSObject, UIGestureRecognizerDelegate {
    static let shared = SecondaryClick()
    private var hovered: (id: UUID, open: () -> Void)?
    private var windows = NSHashTable<UIWindow>.weakObjects()

    func enter(_ id: UUID, _ open: @escaping () -> Void) {
        hovered = (id, open)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where !windows.contains(window) {
                let click = SecondaryPress(target: self, action: #selector(clicked))
                // iOS ne lit ce bouton que pour une souris : un doigt ou le Pencil passerait pour un clic droit.
                click.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
                click.cancelsTouchesInView = false
                click.delegate = self
                window.addGestureRecognizer(click)
                windows.add(window)
            }
        }
    }

    func leave(_ id: UUID) { if hovered?.id == id { hovered = nil } }

    /// Vue survolée quand le lecteur l'a couverte : pointeur immobile, elle se croit toujours survolée. Elle répond de nouveau ensuite.
    private var covered: UUID?
    func cover() { covered = hovered?.id }
    func uncover() { covered = nil }

    @objc private func clicked() {
        guard let hovered, hovered.id != covered else { return }
        TouchCanceller.cancel()
        hovered.open()
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private struct LongPress: ViewModifier {
    let isEnabled: Bool
    /// Son menu est ouvert : la vue reste soulevée.
    var isLifted = false
    let action: () -> Void
    @State private var id = UUID()
    @State private var isHovered = false
    @GestureState private var isPressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// L'enfoncement attend un peu : un toucher simple ou un défilement ne fait rien bouger.
    private var motion: Animation { isLifted ? .spring(response: 0.34, dampingFraction: 0.6) : isPressed ? .easeInOut(duration: 0.3).delay(0.12) : .easeOut(duration: 0.2) }

    func body(content: Content) -> some View {
        content
            .modifier(Lift(amount: reduceMotion ? 0 : isLifted ? 1 : isPressed ? -1 : 0).animation(motion))
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.42).updating($isPressed) { isDown, isPressed, _ in isPressed = isDown }.onEnded { _ in
                TouchCanceller.cancel()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                action()
            }, including: isEnabled ? .all : .subviews)
            .onHover { isHovered = $0 }
            // La sélection peut commencer ou finir sans que le pointeur quitte la vue.
            .onChange(of: isHovered && isEnabled) { if $0 { SecondaryClick.shared.enter(id, action) } else { SecondaryClick.shared.leave(id) } }
            .onDisappear { SecondaryClick.shared.leave(id) }
    }
}

private struct ContextMenu<Rows: View>: ViewModifier {
    let isEnabled: Bool
    @ViewBuilder let rows: () -> Rows
    @State private var isOpen = false

    func body(content: Content) -> some View {
        content.modifier(LongPress(isEnabled: isEnabled, isLifted: isOpen) { isOpen = true })
            .modifier(LayerPresenter(isPresented: $isOpen, isAnchored: true) { MenuWindow(anchor: $0, isLit: true, content: rows) })
            .accessibilityAction(named: Text("Plus d'actions")) { if isEnabled { isOpen = true } }
    }
}

extension View {
    /// Menu de l'appui long, ou du clic droit. `isEnabled` à faux : l'appui long ne fait rien (sélection en cours, menu vide).
    func appContextMenu<Rows: View>(isEnabled: Bool = true, @ViewBuilder _ rows: @escaping () -> Rows) -> some View { modifier(ContextMenu(isEnabled: isEnabled, rows: rows)) }
}

// MARK: - Liste de choix

/// Ce qu'une option doit savoir de sa liste.
@MainActor private protocol PickerChoosing {
    func isChosen<V: Hashable>(_ value: V) -> Bool
    func choose<V: Hashable>(_ value: V)
}

private struct PickerChoice<Selection: Hashable>: PickerChoosing {
    let selection: Binding<Selection>
    func isChosen<V: Hashable>(_ value: V) -> Bool { (value as? Selection) == selection.wrappedValue }
    func choose<V: Hashable>(_ value: V) { if let value = value as? Selection { selection.wrappedValue = value } }
}

private enum PickerDrawing { case rows(any PickerChoosing), current(any PickerChoosing) }
private struct PickerDrawingKey: EnvironmentKey { static let defaultValue: PickerDrawing? = nil }
extension EnvironmentValues {
    fileprivate var pickerDrawing: PickerDrawing? {
        get { self[PickerDrawingKey.self] }
        set { self[PickerDrawingKey.self] = newValue }
    }
}

/// Option d'une liste : ligne à toucher dans la liste ouverte, texte seul dans le bouton. Ailleurs, l'étiquette de SwiftUI.
struct TaggedView<Value: Hashable, Content: View>: View {
    let value: Value
    let content: Content
    @Environment(\.pickerDrawing) private var drawing
    @Environment(\.layerCloser) private var closer

    var body: some View {
        switch drawing {
        case .rows(let choice):
            let isChosen = choice.isChosen(value)
            Button { choice.choose(value) } label: {
                HStack(spacing: 12) {
                    content
                    Spacer(minLength: 16)
                    Image(systemName: "checkmark").font(Atelier.font(15, weight: .semibold)).opacity(isChosen ? 1 : 0)
                }
            }
            .buttonStyle(MenuRowStyle(closer: closer, isOpen: isChosen)).accessibilityAddTraits(isChosen ? .isSelected : [])
        case .current(let choice): if choice.isChosen(value) { content }
        case nil: content.SwiftUI::tag(value)
        }
    }
}

extension View {
    func tag<Value: Hashable>(_ value: Value) -> TaggedView<Value, Self> { TaggedView(value: value, content: self) }
}

/// Valeur encadrée que l'on touche pour la changer.
private struct FieldLook: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content.font(Atelier.font(16)).foregroundStyle(Atelier.textPrimary).padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 36)
            .overlay { RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous).strokeBorder(Atelier.textSecondary, lineWidth: Atelier.border(1)) }
            .frame(minHeight: 44).contentShape(Rectangle()).opacity(isEnabled ? 1 : 0.4)
    }
}

/// Liste de choix : la valeur dans un bouton, les options dans une liste de l'app. Dans un menu, les options sont ses lignes, ou un
/// sous-menu avec `.pickerStyle(.menu)`.
struct Picker<Label: View, Selection: Hashable, Content: View>: View {
    enum Look { case automatic, menu, segmented, inline }

    private let selection: Binding<Selection>
    private let content: Content
    private let label: Label
    private var look = Look.automatic
    private var hidesLabel = false
    @State private var isOpen = false
    @Environment(\.menuDepth) private var depth

    init(selection: Binding<Selection>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        (self.selection, self.content, self.label) = (selection, content(), label())
    }

    var body: some View {
        if look == .segmented {
            SwiftUI.Picker(selection: selection) { content } label: { label }.SwiftUI::pickerStyle(.segmented)
        } else if let depth {
            if look == .menu { SubMenuRow(depth: depth, content: { options }, label: label) } else {
                if !hidesLabel { label.font(Atelier.font(13, weight: .semibold)).foregroundStyle(Atelier.textSecondary).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6) }
                options
            }
        } else if look == .inline {
            SwiftUI.Picker(selection: selection) { content } label: { label }.SwiftUI::pickerStyle(.inline)
        } else { row }
    }

    private var options: some View { content.environment(\.pickerDrawing, .rows(PickerChoice(selection: selection))) }

    private var row: some View {
        HStack(spacing: 12) {
            if !hidesLabel {
                // Le choix s'écrit d'abord en entier ; le titre passe sur deux lignes s'il le faut.
                label.frame(minWidth: 110, alignment: .leading)
                Spacer(minLength: 8)
            }
            Button { isOpen = true } label: {
                HStack(spacing: 8) {
                    HStack(spacing: 0) { content }.environment(\.pickerDrawing, .current(PickerChoice(selection: selection))).lineLimit(1)
                    Image(systemName: "chevron.down").font(Atelier.font(11, weight: .bold))
                }
                .modifier(FieldLook())
            }
            .buttonStyle(.plain)
            .modifier(LayerPresenter(isPresented: $isOpen, isAnchored: true) { MenuWindow(anchor: $0) { options } })
            .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    func pickerStyle(_ look: Look) -> Picker {
        var copy = self
        copy.look = look
        return copy
    }

    func labelsHidden() -> Picker {
        var copy = self
        copy.hidesLabel = true
        return copy
    }
}

extension Picker where Label == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: () -> Content) { self.init(selection: selection, content: content) { Text(title) } }
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, selection: Binding<Selection>, @ViewBuilder content: () -> Content) { self.init(selection: selection, content: content) { Text(title) } }
}

// MARK: - Date et heure

/// Date ou heure : la valeur dans un bouton, le calendrier ou les roues dans une bulle de l'app. `.graphical` : le calendrier dans la page.
struct DatePicker: View {
    enum Part { case date, hourAndMinute }
    enum Look { case field, graphical }

    let title: String
    @Binding var selection: Date
    let part: Part
    private var look = Look.field
    @State private var isOpen = false
    @Environment(\.calendar) private var givenCalendar
    @Environment(\.locale) private var locale

    /// Un calendrier créé par le code (échéance des notes) n'a pas de langue : il écrivait « SUN, MON » dans une app en français.
    private var calendar: Calendar {
        var calendar = givenCalendar
        calendar.locale = locale
        return calendar
    }

    init(_ title: String, selection: Binding<Date>, displayedComponents part: Part) { (self.title, self._selection, self.part) = (title, selection, part) }

    var body: some View {
        if look == .graphical { wheel.environment(\.calendar, calendar) } else {
            HStack(spacing: 12) {
                Text(title)
                Spacer(minLength: 8)
                Button { isOpen = true } label: {
                    HStack(spacing: 8) {
                        Text(selection, format: Date.FormatStyle(date: part == .date ? .long : .omitted, time: part == .date ? .omitted : .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)).lineLimit(1)
                        Image(systemName: part == .date ? "calendar" : "clock").font(Atelier.font(13, weight: .semibold))
                    }
                    .modifier(FieldLook())
                }
                .buttonStyle(.plain)
                // `calendar` suit : une échéance se lit dans le calendrier des notes, pas dans celui de l'iPad.
                .appPopover(isPresented: $isOpen) { wheel.environment(\.calendar, calendar).padding(16).frame(width: part == .date ? 360 : 240) }
            }
        }
    }

    @ViewBuilder private var wheel: some View {
        if part == .date { SwiftUI.DatePicker(title, selection: $selection, displayedComponents: .date).datePickerStyle(.graphical) } else {
            SwiftUI.DatePicker(title, selection: $selection, displayedComponents: .hourAndMinute).datePickerStyle(.wheel).labelsHidden()
        }
    }

    func datePickerStyle(_ look: Look) -> DatePicker {
        var copy = self
        copy.look = look
        return copy
    }
}
