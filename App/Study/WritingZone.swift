// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import PencilKit
import SwiftUI

/// La zone pour écrire à la main (choix de NOxygen59, 30/12/2026) : repliée ; dépliée en haut à droite d'un mot ou d'un kanji, vide à chaque
/// nouveau mot ; ou détachée dans une fenêtre, qui reste d'une page à l'autre. Rien n'est noté, corrigé ni gardé.
enum WritingPlace: String {
    case folded, corner, window

    static let buttonSize: CGFloat = 44, icon = "pencil.line"
    static var label: String { String(localized: "Écrire à la main") }
}

/// Ce qui est écrit, à part de la vue qui le montre : SwiftUI fabrique parfois deux feuilles et en jette une. Il suit la zone du coin à la fenêtre.
@MainActor final class WritingPad {
    static let shared = WritingPad()
    /// Dans une feuille de `side` points de côté : le coin et la fenêtre n'ont pas la même taille.
    fileprivate var ink = PKDrawing()
    fileprivate static let side: CGFloat = 320
    /// Toutes les feuilles vivantes : rien ne dit laquelle SwiftUI jettera.
    fileprivate let canvases = NSHashTable<PKCanvasView>.weakObjects()
    /// Celle où l'on vient d'écrire. Elle seule change l'encre : une feuille qui s'en va peut encore signaler son vieux dessin.
    fileprivate weak var writer: PKCanvasView?
    /// Le mot ou le kanji du coin.
    fileprivate var page: String?

    func erase() {
        ink = PKDrawing()
        canvases.allObjects.forEach { $0.drawing = ink }
    }

    /// Le coin commence vide à chaque nouveau mot.
    fileprivate func turn(to new: String) {
        guard new != page else { return }
        page = new
        writer = nil
        ink = PKDrawing()
    }
}

/// En haut à droite d'un mot ou d'un kanji : un bouton, ou la zone dépliée.
struct WritingCorner: View {
    private static let side: CGFloat = 176
    @Binding var place: WritingPlace
    let page: String
    let fingerDraws: Bool

    var body: some View {
        if place == .corner {
            HStack(spacing: 12) {
                VStack {
                    button("chevron.up", String(localized: "Replier")) { WritingPad.shared.erase(); place = .folded }
                    Spacer(minLength: 0)
                    button("macwindow", String(localized: "Ouvrir en fenêtre")) { place = .window }
                    Spacer(minLength: 0)
                    WritingEraser()
                }
                WritingSheet(page: page, fingerDraws: fingerDraws).frame(width: Self.side, height: Self.side)
            }
            .frame(height: Self.side)
        } else {
            button(WritingPlace.icon, WritingPlace.label) { WritingPad.shared.page = page; place = .corner }
        }
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        NewLayoutIconButton(icon: icon, label: label, filled: true, size: WritingPlace.buttonSize, action: action)
    }
}

/// La même zone dans la fenêtre commune de l'app : on la déplace, on l'agrandit.
struct WritingWindow: View {
    private static let size = CGSize(width: 374, height: 364)
    @Binding var place: WritingPlace
    let fingerDraws: Bool
    let area: CGSize

    var body: some View {
        AppWindow(key: "window.writing", title: WritingPlace.label, area: area, initial: Self.size, minimum: CGSize(width: 294, height: 284), narrowBelow: 0,
                  start: CGPoint(x: area.width - Self.size.width - 24, y: area.height - Self.size.height - 24), onClose: { WritingPad.shared.erase(); place = .folded }) {
            // À côté de la feuille, pas dessus : un trait dessous serait caché, et écrire là effacerait tout.
            HStack(alignment: .top, spacing: 10) {
                WritingEraser()
                WritingSheet(page: nil, fingerDraws: fingerDraws)
            }
            .padding(10)
        }
    }
}

private struct WritingEraser: View {
    var body: some View {
        NewLayoutIconButton(icon: "arrow.counterclockwise", label: String(localized: "Effacer"), filled: true, size: WritingPlace.buttonSize) { WritingPad.shared.erase() }
    }
}

/// La feuille, avec son milieu en pointillé comme sur un cahier d'écriture.
private struct WritingSheet: View {
    let page: String?
    let fingerDraws: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous)
        WritingCanvas(page: page, fingerDraws: fingerDraws)
            .background {
                GeometryReader { geo in
                    let size = geo.size
                    Path { path in
                        path.move(to: CGPoint(x: size.width / 2, y: 8)); path.addLine(to: CGPoint(x: size.width / 2, y: size.height - 8))
                        path.move(to: CGPoint(x: 8, y: size.height / 2)); path.addLine(to: CGPoint(x: size.width - 8, y: size.height / 2))
                    }
                    .stroke(Atelier.hairline, style: StrokeStyle(lineWidth: Atelier.border(1), dash: [4, 4]))
                }
                .background(Atelier.canvas)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)).allowsHitTesting(false) }
            // Carrée partout : un trait fait au bord d'une grande fenêtre tient aussi dans le coin.
            .aspectRatio(1, contentMode: .fit)
    }
}

private final class PadCanvas: PKCanvasView {
    private var shown = CGSize.zero

    /// De la feuille de référence à celle-ci : toutes sont carrées.
    private var fit: CGAffineTransform { CGAffineTransform(scaleX: shown.width / WritingPad.side, y: shown.width / WritingPad.side) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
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
        shown = bounds.size
        // Aussi épais en petit qu'en grand, une fois la feuille agrandie.
        tool = PKInkingTool(.pen, color: UIColor(Atelier.textPrimary), width: min(shown.width / 30, PKInkingTool.InkType.pen.validWidthRange.upperBound))
        drawing = WritingPad.shared.ink.transformed(using: fit)
    }

    func keepInk() {
        guard WritingPad.shared.writer === self else { return }
        WritingPad.shared.ink = drawing.transformed(using: fit.inverted())
    }
}

private struct WritingCanvas: UIViewRepresentable {
    let page: String?
    let fingerDraws: Bool

    /// Un objet à part : une feuille qui est son propre délégué fait tourner PencilKit en rond jusqu'au plantage.
    final class Listener: NSObject, PKCanvasViewDelegate {
        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { WritingPad.shared.writer = canvasView }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { (canvasView as? PadCanvas)?.keepInk() }
    }

    func makeCoordinator() -> Listener { Listener() }

    func makeUIView(context: Context) -> PKCanvasView {
        if let page { WritingPad.shared.turn(to: page) }
        let canvas = PadCanvas()
        canvas.delegate = context.coordinator
        WritingPad.shared.canvases.add(canvas)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        // PencilKit inverse les couleurs en sombre : l'encre est déjà celle du thème.
        canvas.overrideUserInterfaceStyle = .light
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) { canvas.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly }
}
