// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import PencilKit
import SwiftUI

/// La zone pour écrire à la main (choix de NOxygen59, 30/12/2026) : repliée ; dépliée en haut à gauche d'un mot ou d'un kanji, vide à chaque
/// nouveau mot ; ou détachée dans une fenêtre de deux cases, qui reste d'une page à l'autre. À gauche (31/12/2026) : au bord droit de l'iPad, la main
/// n'a pas d'appui. Rien n'est noté, corrigé ni gardé.
enum WritingPlace: String {
    case folded, corner, window

    static let buttonSize: CGFloat = 44, icon = "pencil.line"
    static var label: String { String(localized: "Écrire à la main") }
}

/// Ce qui est écrit, à part de la vue qui le montre : SwiftUI fabrique parfois deux feuilles et en jette une. Il suit la zone du coin à la fenêtre.
@MainActor final class WritingPad {
    /// Celui d'Étudier. Une carte de révision a le sien : la fenêtre d'Étudier garde ses traits pendant la séance.
    static let shared = WritingPad()
    let id = UUID()
    /// Un trait vient d'arriver, parfois après coup.
    let changed = PassthroughSubject<Void, Never>()
    /// Dans des cases de `side` points de côté, séparées de `gap` : le coin et la fenêtre n'ont pas la même taille.
    fileprivate var ink = PKDrawing()
    fileprivate static let side: CGFloat = 320, gap: CGFloat = 16
    /// Toutes les feuilles vivantes du mot : rien ne dit laquelle SwiftUI jettera.
    fileprivate let canvases = NSHashTable<PadCanvas>.weakObjects()
    /// Le mot ou le kanji du coin.
    fileprivate var page: String?

    func erase() {
        ink = PKDrawing()
        // Une feuille déjà retirée de l'écran rendrait son dernier trait après coup.
        canvases.allObjects.filter { $0.window == nil }.forEach(canvases.remove)
        canvases.allObjects.forEach { $0.showInk() }
    }

    /// Du coin à la fenêtre, deux feuilles se croisent et aucune n'a tout : chacune rend ses nouveaux traits, puis toutes montrent l'ensemble.
    fileprivate func gather() {
        canvases.allObjects.forEach { $0.handOver() }
        canvases.allObjects.forEach { $0.catchUp() }
    }

    /// Le coin commence vide à chaque nouveau mot.
    fileprivate func turn(to new: String) {
        guard new != page else { return }
        close()
        page = new
    }

    /// Ce qui est écrit dans ces cases, à montrer à côté du modèle ; `nil` si rien ne l'est.
    func picture(boxes: Int) -> UIImage? {
        gather()
        guard !ink.strokes.isEmpty else { return nil }
        var picture: UIImage?
        // Même raison que `overrideUserInterfaceStyle` plus bas : l'encre est déjà celle du thème.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            picture = ink.image(from: CGRect(x: 0, y: 0, width: Self.side * WritingBoxes.ratio(boxes), height: Self.side), scale: 2)
        }
        return picture
    }

    /// Les feuilles d'avant ne comptent plus : un trait livré après coup ne revient pas.
    func close() {
        page = nil
        canvases.removeAllObjects()
        ink = PKDrawing()
    }
}

/// En haut à gauche d'un mot ou d'un kanji, en bas à gauche d'une carte de révision : un bouton, ou la zone dépliée.
struct WritingCorner: View {
    private static let side: CGFloat = 176
    /// Ce qu'elle prend à gauche d'une carte, dépliée, et en bas, repliée.
    static let margin = 18 + side + 12 + WritingPlace.buttonSize + 16, foldedMargin: CGFloat = 74
    /// Carte plus étroite (petite fenêtre) : pas de zone, il ne resterait presque rien pour le texte.
    static let minimumCard: CGFloat = 640
    @Binding var place: WritingPlace
    var pad = WritingPad.shared
    let page: String?
    /// En bas d'une carte : le bouton dit son nom, et la zone se replie vers le bas.
    var isOnCard = false
    let fingerDraws: Bool

    var body: some View {
        if place == .window {
            // Les deux cases sont dans la fenêtre : ici, la seconde serait cachée, et « Effacer » la viderait aussi.
            EmptyView()
        } else if place == .corner {
            HStack(spacing: 12) {
                WritingSheet(pad: pad, page: page, fingerDraws: fingerDraws).frame(width: Self.side, height: Self.side)
                VStack {
                    button(isOnCard ? "chevron.down" : "chevron.up", String(localized: "Replier")) { pad.close(); place = .folded }
                    Spacer(minLength: 0)
                    button("macwindow", String(localized: "Ouvrir en fenêtre")) { place = .window }
                    Spacer(minLength: 0)
                    WritingEraser(pad: pad)
                }
            }
            .frame(height: Self.side)
        } else if isOnCard {
            NewLayoutPillButton(icon: WritingPlace.icon, title: String(localized: "Écrire"), accessibility: WritingPlace.label, selectable: false) { place = .corner }
                .background(Atelier.surfaceHigh, in: Capsule())
        } else {
            button(WritingPlace.icon, WritingPlace.label) { pad.page = page; place = .corner }
        }
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        NewLayoutIconButton(icon: icon, label: label, filled: true, size: WritingPlace.buttonSize, action: action)
    }
}

/// La même zone dans la fenêtre commune de l'app, avec une case de plus : on la déplace, on l'agrandit.
struct WritingWindow: View {
    private static let size = CGSize(width: 604, height: 334), minimum = CGSize(width: 424, height: 248)
    @Binding var place: WritingPlace
    var pad = WritingPad.shared
    /// Dans les révisions : plus petite, et au-dessus des boutons de réponse. Chaque écran garde la place de sa fenêtre.
    var isOnCard = false
    let fingerDraws: Bool
    let area: CGSize

    /// Moins large si la fiche l'est moins : la liste reste visible. Les cases sont carrées, la hauteur suit.
    private var initial: CGSize {
        if isOnCard { return Self.minimum }
        let width = min(Self.size.width, max(Self.minimum.width, area.width - StudyView.listWidth - 40))
        return CGSize(width: width, height: max(Self.minimum.height, Self.size.height - (Self.size.width - width) / WritingBoxes.ratio(2)))
    }

    private var start: CGPoint {
        if isOnCard { return CGPoint(x: 16, y: max(0, area.height - initial.height - 160)) }
        let free = area.width - initial.width
        // À gauche de la fiche, sans cacher la liste.
        return CGPoint(x: max(min(StudyView.listWidth + 16, free - 24), min(StudyView.listWidth, free)), y: area.height - initial.height - 24)
    }

    var body: some View {
        // Réglage à part de l'ancienne fenêtre d'une case : sa place gardée, à droite, l'emportait.
        AppWindow(key: isOnCard ? "window.writing.review" : "window.writing.two", title: WritingPlace.label, area: area, initial: initial, minimum: Self.minimum, narrowBelow: 0,
                  start: start, onClose: { pad.close(); place = .folded }) {
            // À côté de la feuille, pas dessus : un trait dessous serait caché, et écrire là effacerait tout.
            HStack(alignment: .top, spacing: 10) {
                WritingEraser(pad: pad)
                // Carte suivante : une feuille neuve dans la même fenêtre.
                WritingSheet(pad: pad, page: nil, boxes: 2, fingerDraws: fingerDraws).id(pad.id)
            }
            // La poignée d'agrandissement de la fenêtre mord sur son coin : un trait commencé là la redimensionnait.
            .padding([.top, .leading], 10).padding([.bottom, .trailing], 28)
        }
    }
}

struct WritingEraser: View {
    var pad = WritingPad.shared

    var body: some View {
        NewLayoutIconButton(icon: "arrow.counterclockwise", label: String(localized: "Effacer"), filled: true, size: WritingPlace.buttonSize) { pad.erase() }
    }
}

/// Des cases, avec leur milieu en pointillé comme sur un cahier d'écriture. Une seule feuille dessous : un trait qui déborde n'est pas coupé.
struct WritingSheet: View {
    var pad = WritingPad.shared
    let page: String?
    var boxes = 1
    let fingerDraws: Bool

    var body: some View {
        WritingCanvas(pad: pad, page: page, fingerDraws: fingerDraws)
            .background { WritingBoxes(count: boxes) }
            .clipShape(WritingBoxes.shape)
            // Des cases carrées partout : un trait fait au bord d'une grande fenêtre tient aussi dans le coin.
            .aspectRatio(WritingBoxes.ratio(boxes), contentMode: .fit)
    }
}

/// Les cases seules, avec ou sans un modèle dedans : un signe par case.
struct WritingBoxes: View {
    let count: Int
    var model = ""

    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous) }
    /// Largeur pour une hauteur de un.
    static func ratio(_ count: Int) -> CGFloat { CGFloat(count) + CGFloat(count - 1) * WritingPad.gap / WritingPad.side }

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.height, signs = Array(model)
            HStack(spacing: side * WritingPad.gap / WritingPad.side) {
                ForEach(0..<count, id: \.self) { index in
                    Path { path in
                        path.move(to: CGPoint(x: side / 2, y: 8)); path.addLine(to: CGPoint(x: side / 2, y: side - 8))
                        path.move(to: CGPoint(x: 8, y: side / 2)); path.addLine(to: CGPoint(x: side - 8, y: side / 2))
                    }
                    .stroke(Atelier.hairline, style: StrokeStyle(lineWidth: Atelier.border(1), dash: [4, 4]))
                    .background(Atelier.canvas, in: Self.shape)
                    .overlay(Self.shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)))
                    .overlay { if index < signs.count { Text(verbatim: String(signs[index])).font(.custom("HiraMinProN-W3", fixedSize: side * 0.78)).foregroundStyle(Atelier.textPrimary) } }
                    .frame(width: side, height: side)
                }
            }
        }
        .aspectRatio(Self.ratio(count), contentMode: .fit)
    }
}

private final class PadCanvas: PKCanvasView {
    private let pad: WritingPad
    private var shown = CGSize.zero
    /// Ses traits déjà rangés dans l'encre commune.
    private var known = 0

    init(pad: WritingPad) {
        self.pad = pad
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

    /// Des cases de référence à celles-ci : toutes sont carrées, la hauteur suffit.
    private var fit: CGAffineTransform { CGAffineTransform(scaleX: shown.height / WritingPad.side, y: shown.height / WritingPad.side) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // PencilKit livre parfois le dernier trait après coup : une feuille retirée reste une seconde pour le rendre.
        if window == nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.handOver(); self.pad.gather() } }
        // Dépliée, la zone est dans une page qui défile : sans cela, le défilement prenait le trait (même parade que `InkPageView`).
        var view = window == nil ? nil : superview
        while let current = view {
            (current as? UIScrollView)?.panGestureRecognizer.require(toFail: drawingGestureRecognizer)
            view = current.superview
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != shown, bounds.width > 0, bounds.height > 0 else { return }
        handOver()
        shown = bounds.size
        // Aussi épais en petit qu'en grand, une fois la feuille agrandie.
        tool = PKInkingTool(.pen, color: UIColor(Atelier.textPrimary), width: min(shown.height / 30, PKInkingTool.InkType.pen.validWidthRange.upperBound))
        showInk()
    }

    func showInk() {
        guard shown != .zero else { return }
        known = pad.ink.strokes.count
        drawing = pad.ink.transformed(using: fit)
    }

    func handOver() {
        let ink = pad.ink.strokes, count = drawing.strokes.count
        guard shown != .zero, count != known, pad.canvases.contains(self) else { return }
        let mine = drawing.transformed(using: fit.inverted()).strokes
        // Moins de traits qu'avant : le geste « annuler » d'iPadOS. Lui seul s'en va, pas ce qu'une autre feuille vient de rendre.
        pad.ink.strokes = count > known ? ink + mine.dropFirst(known) : Array(ink.prefix(count) + ink.dropFirst(known))
        known = count
        pad.changed.send()
    }

    /// Pas pendant un trait, qui serait coupé : la feuille se met à jour quand il est fini.
    func catchUp() {
        guard known != pad.ink.strokes.count, ![.began, .changed].contains(drawingGestureRecognizer.state) else { return }
        showInk()
    }
}

private struct WritingCanvas: UIViewRepresentable {
    let pad: WritingPad
    let page: String?
    let fingerDraws: Bool

    /// Un objet à part : une feuille qui est son propre délégué fait tourner PencilKit en rond jusqu'au plantage.
    final class Listener: NSObject, PKCanvasViewDelegate {
        let pad: WritingPad
        init(pad: WritingPad) { self.pad = pad }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { pad.gather() }
    }

    func makeCoordinator() -> Listener { Listener(pad: pad) }

    func makeUIView(context: Context) -> PKCanvasView {
        if let page { pad.turn(to: page) }
        let canvas = PadCanvas(pad: pad)
        canvas.delegate = context.coordinator
        pad.canvases.add(canvas)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        // PencilKit inverse les couleurs en sombre : l'encre est déjà celle du thème.
        canvas.overrideUserInterfaceStyle = .light
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) { canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly }
}
