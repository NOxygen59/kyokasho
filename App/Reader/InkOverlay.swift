// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import OCRKit
import PDFKit
import PencilKit
import ReaderCore
import UIKit

/// Dessins au stylet : une vue PencilKit par page *affichée* (PDFKit crée et retire les surcouches
/// au fil du défilement), dessins chargés à la demande, enregistrés en différé hors du fil
/// principal. Les traits sont stockés dans le repère PDF de la page source : ils restent justes
/// quel que soit le rognage, la découpe ou la rotation.
@MainActor
final class InkStore: NSObject, PDFPageOverlayViewProvider {
    let documentId: String
    let model: AppModel
    weak var controller: ReaderController?

    let toolPicker = PKToolPicker()
    private var pagesWithInk: Set<Int> = []
    private var drawings: [Int: PKDrawing] = [:]
    private var dirty: Set<Int> = []
    /// Pages dessinées pendant cette lecture : jamais oubliées (l'enregistrement est asynchrone).
    private var touched: Set<Int> = []
    private var saveWork: DispatchWorkItem?
    private var editing = false
    /// Zones OCR à dessiner (si le réglage est actif), par page source.
    private(set) var ocrPages: [Int: OCRPage] = [:]
    var showOCRBoxes = false {
        didSet { for view in liveViews.allObjects { view.showOCR(showOCRBoxes ? ocrPages[view.sourcePage] : nil) } }
    }

    func setOCR(_ page: OCRPage?, source: Int) {
        ocrPages[source] = page
        guard showOCRBoxes else { return }
        for view in liveViews.allObjects where view.sourcePage == source { view.showOCR(page) }
    }

    /// Surcouches visibles (pour mettre à jour les deux moitiés d'une page découpée).
    private let liveViews = NSHashTable<InkPageView>.weakObjects()

    init(documentId: String, model: AppModel) {
        self.documentId = documentId
        self.model = model
        super.init()
        // Les pages sont claires même en thème sombre : couleurs d'encre non inversées, stylo noir.
        toolPicker.colorUserInterfaceStyle = .light
        toolPicker.selectedTool = PKInkingTool(.pen, color: .black, width: 3)
    }

    /// Oublie dessins et zones OCR des pages éloignées (un long livre ne remplit plus la mémoire).
    /// Les dessins pas encore enregistrés sont gardés.
    func trim(around source: Int, keep: Int = 8) {
        drawings = drawings.filter { abs($0.key - source) <= keep || dirty.contains($0.key) || touched.contains($0.key) }
        ocrPages = ocrPages.filter { abs($0.key - source) <= keep }
    }

    private var indexLoaded = false
    private var unreadable: Set<Int> = []

    func loadIndex() throws {
        pagesWithInk = try model.database.pagesWithInk(documentId: documentId)
        indexLoaded = true
    }

    private func writable(_ source: Int) -> Bool {
        indexLoaded && !unreadable.contains(source)
    }

    private func drawing(forSource source: Int) -> PKDrawing? {
        guard writable(source) else { return nil }
        if let cached = drawings[source] { return cached }
        do {
            guard let row = try model.database.inkDrawing(documentId: documentId, pageIndex: source) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            let drawing = try PKDrawing(data: row.data)
            drawings[source] = drawing
            return drawing
        } catch {
            unreadable.insert(source)
            Diagnostics.failure("encre_lecture", error: error, documentId: documentId)
            return nil
        }
    }

    /// Encre d'une page qui n'est pas à l'écran (page suivante pendant un tour) ; `nil` sans dessin.
    func strokes(source: Int) -> PKDrawing? { pagesWithInk.contains(source) ? drawing(forSource: source) : nil }

    func update(source: Int, drawing: PKDrawing, from view: InkPageView) {
        guard writable(source) else { return }
        drawings[source] = drawing
        pagesWithInk.insert(source)
        dirty.insert(source)
        touched.insert(source)
        for other in liveViews.allObjects where other !== view && other.sourcePage == source {
            other.show(drawing)
        }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// Écrit les dessins modifiés (sérialisation et écriture en tâche de fond).
    func flush() {
        saveWork?.cancel()
        let pending = dirty.compactMap { source in drawings[source].map { (source, $0) } }
        dirty.removeAll()
        guard !pending.isEmpty else { return }
        let id = documentId
        let pages = pending.map { $0.0 }
        model.persist(conclusion: { [weak self] error in
            guard let error else { return }
            Diagnostics.failure("encre_ecriture", error: error, documentId: id)
            // Le lot peut être partiellement écrit. La prochaine tentative prendra les
            // dessins courants, pas l'instantané éventuellement déjà dépassé.
            Task { @MainActor in self?.dirty.formUnion(pages) }
        }) { db in
            for (source, drawing) in pending {
                let data = drawing.dataRepresentation()
                try db.save(InkDrawing(documentId: id, pageIndex: source, data: data), isEmpty: drawing.strokes.isEmpty)
            }
        }
    }

    func setEditing(_ on: Bool) {
        editing = on
        for view in liveViews.allObjects {
            view.setEditing(on && writable(view.sourcePage), toolPicker: toolPicker, finger: model.drawWithFinger)
        }
    }

    /// Affiche ou masque la palette d'outils (après que PDFKit a recréé les surcouches).
    ///
    /// La palette d'iPadOS n'est visible que tant que **son** répondeur est le premier répondeur.
    /// Elle était autrefois rattachée à la seule première surcouche : toucher une autre page ou la vue PDF
    /// la faisait disparaître, et « Annuler » visait l'historique d'une autre page (RET-011, Issue #14).
    /// Chaque toile en mode dessin est donc enregistrée (`InkPageView.setEditing`), ainsi que la vue PDF,
    /// qui devient premier répondeur quand on touche la page hors d'un trait.
    func showToolPicker(_ on: Bool) {
        let canvases = liveViews.allObjects.compactMap(\.existingCanvas)
        if let pdfView = controller?.pdfView { toolPicker.setVisible(on, forFirstResponder: pdfView) }
        if on, let first = canvases.first {
            for canvas in canvases { toolPicker.setVisible(true, forFirstResponder: canvas) }
            if !canvases.contains(where: \.isFirstResponder) { first.becomeFirstResponder() }
        } else {
            for canvas in canvases {
                toolPicker.setVisible(false, forFirstResponder: canvas)
                canvas.resignFirstResponder()
            }
        }
    }

    /// Au changement de page ou de double page, PDFKit retire la surcouche qui avait le focus : plus aucun
    /// répondeur enregistré n'est premier répondeur et la palette disparaît (recette 1.3.1, Issue #14).
    /// Au tour suivant de la boucle (les nouvelles surcouches sont alors dans la fenêtre), on redonne le
    /// focus à une page visible, sauf si une toile ou la vue PDF l'a déjà.
    private func scheduleToolPickerFocus() {
        guard editing else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.editing else { return }
            let canvases = self.liveViews.allObjects.compactMap(\.existingCanvas)
            guard !canvases.contains(where: \.isFirstResponder), self.controller?.pdfView.isFirstResponder != true else { return }
            canvases.first(where: { $0.window != nil })?.becomeFirstResponder()
        }
    }

    // MARK: PDFPageOverlayViewProvider

    nonisolated func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        MainActor.assumeIsolated {
            guard let controller, let pdf = controller.pdf else { return nil }
            let index = pdf.index(for: page)
            guard controller.presented.indices.contains(index) else { return nil }
            let source = controller.presented[index].source
            // Surcouche légère pour chaque page affichée (PDFKit ne la redemande pas quand on passe en
            // mode dessin) ; la vue PencilKit n'est créée qu'en mode dessin ou si la page a un dessin.
            let overlay = InkPageView(store: self, sourcePage: source, box: page.bounds(for: .cropBox), rotation: page.rotation,
                                      sourceFrame: controller.pageFrame(ofSource: source)
                                          ?? PageFrame(box: page.bounds(for: .cropBox), rotation: page.rotation))
            if pagesWithInk.contains(source), let drawing = drawing(forSource: source) { overlay.show(drawing) }
            if showOCRBoxes { overlay.showOCR(ocrPages[source]) }
            overlay.setEditing(editing && writable(source), toolPicker: toolPicker, finger: model.drawWithFinger)
            liveViews.add(overlay)
            scheduleToolPickerFocus()
            // Recette iPad 1.5.5 (1.1) : en page simple + Glissement, PDFKit recrée la vue de la page (avec son propre
            // défilement zoomable) après l'activation du dessin ; ce défilement neuf prenait encore le Pencil et faisait
            // glisser la page jusqu'au premier tour de page. La garde est réappliquée dès qu'une page apparaît, au tour
            // suivant de la boucle (la vue est alors dans la hiérarchie de la vue PDF).
            if editing {
                DispatchQueue.main.async { [weak controller] in controller?.applyPencilPageTurnGuard() }
            }
            return overlay
        }
    }

    nonisolated func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
        MainActor.assumeIsolated {
            guard let overlay = overlayView as? InkPageView else { return }
            if let canvas = overlay.existingCanvas {
                toolPicker.setVisible(false, forFirstResponder: canvas)
                toolPicker.removeObserver(canvas)
            }
            liveViews.remove(overlay)
            scheduleToolPickerFocus()
            if !dirty.isEmpty { flush() }
        }
    }
}

/// Surcouche d'une page : vue PencilKit transparente, dans le repère de la page affichée.
final class InkPageView: UIView, PKCanvasViewDelegate {
    private var canvas: PKCanvasView?
    var existingCanvas: PKCanvasView? { canvas }
    let sourcePage: Int
    private let box: CGRect
    private let rotation: Int
    /// `cropBox` d'origine de la page source : repère des résultats OCR.
    /// Repère des boîtes OCR (cadre d'origine + rotation intrinsèque de la page).
    private let sourceFrame: PageFrame
    private weak var store: InkStore?
    private let ocrLineLayer = CAShapeLayer()
    private let ocrCharLayer = CAShapeLayer()
    private var ocrPage: OCRPage?
    private var applying = false
    private var lastSize: CGSize = .zero
    private var canonical = PKDrawing()

    init(store: InkStore, sourcePage: Int, box: CGRect, rotation: Int, sourceFrame: PageFrame) {
        self.store = store
        self.sourcePage = sourcePage
        self.box = box
        self.rotation = rotation
        self.sourceFrame = sourceFrame
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        isUserInteractionEnabled = false
        for (layer, color, width) in [(ocrCharLayer, UIColor.systemBlue.withAlphaComponent(0.45), 0.5),
                                      (ocrLineLayer, UIColor.systemOrange.withAlphaComponent(0.9), 1.0)] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = width
            self.layer.addSublayer(layer)
        }
    }

    /// Zones OCR (lignes en orange, caractères en bleu) ; `nil` pour les masquer.
    func showOCR(_ page: OCRPage?) {
        // Zones dessinées : sans les bouts de dessin ; le résultat complet reste au panneau et à la recherche.
        ocrPage = page?.withoutDrawingFragments()
        drawOCR()
    }

    private func drawOCR() {
        guard let page = ocrPage, bounds.width > 0, sourceFrame.box.width > 0 else {
            ocrLineLayer.path = nil
            ocrCharLayer.path = nil
            return
        }
        // PDFKit pose cette surcouche dans le repère non tourné de la page et la tourne lui-même : la rotation ne
        // doit pas être appliquée une seconde fois (recette 1.3.2 (74) : zones hors du texte ou coupées).
        let transform = PageGeometry.pageToOverlay(box: box, overlayWidth: bounds.width)
        func path(_ boxes: [NormBox]) -> CGPath {
            let p = CGMutablePath()
            for b in boxes {
                p.addRect(sourceFrame.pageRect(b), transform: transform)
            }
            return p
        }
        ocrLineLayer.path = path(page.lines.map(\.box))
        ocrCharLayer.path = path(page.lines.flatMap(\.charBoxes))
    }

    /// Crée la vue PencilKit à la première utilisation (mémoire : rien pour les pages sans dessin).
    @discardableResult
    private func ensureCanvas() -> PKCanvasView {
        if let canvas { return canvas }
        let canvas = PKCanvasView(frame: bounds)
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.isUserInteractionEnabled = false
        // Encre affichée telle quelle (sinon le noir devient blanc en thème sombre).
        canvas.overrideUserInterfaceStyle = .light
        canvas.delegate = self
        addSubview(canvas)
        self.canvas = canvas
        return canvas
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    /// Repère PDF de la page source → repère de cette vue.
    private var pageTransform: CGAffineTransform {
        let base = PageGeometry.pageToView(box: box, rotation: rotation)
        let rotatedWidth = rotation % 180 == 0 ? box.width : box.height
        let scale = bounds.width > 0 ? bounds.width / rotatedWidth : 1
        return base.concatenating(CGAffineTransform(scaleX: scale, y: scale))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        holdPageScrollsForPencil()
    }

    /// Recette iPad 1.5.6 (1.2 à 1.4) : en page simple + Glissement, PDFKit rétablit le Pencil sur ses défilements
    /// après chaque réglage de `applyPencilPageTurnGuard` (journal : « 2 sur 2 réglé(s) » à chaque appel), et le premier
    /// trait faisait glisser la page. Ici, chaque défilement au-dessus de la toile attend que le geste de dessin ait
    /// échoué : un trait de Pencil gagne toujours, le doigt (dessin au Pencil seul) tourne la page sans attendre.
    /// Une dépendance UIKit (`require(toFail:)`) n'est pas effacée par PDFKit, contrairement aux types de toucher.
    func holdPageScrollsForPencil() {
        guard let canvas, isUserInteractionEnabled, window != nil else { return }
        var view = superview
        while let current = view {
            if let scroll = current as? UIScrollView {
                scroll.panGestureRecognizer.require(toFail: canvas.drawingGestureRecognizer)
            }
            view = current.superview
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        canvas?.frame = bounds
        if bounds.size != lastSize, bounds.width > 0 {
            lastSize = bounds.size
            apply()
            drawOCR()
        }
    }

    func show(_ drawing: PKDrawing) {
        canonical = drawing
        if canvas == nil && drawing.strokes.isEmpty { return }
        ensureCanvas()
        apply()
    }

    private func apply() {
        guard bounds.width > 0, let canvas else { return }
        applying = true
        canvas.drawing = canonical.transformed(using: pageTransform)
        applying = false
    }

    @MainActor
    func setEditing(_ on: Bool, toolPicker: PKToolPicker, finger: Bool) {
        isUserInteractionEnabled = on
        guard on || canvas != nil else { return }
        let canvas = ensureCanvas()
        canvas.isUserInteractionEnabled = on
        // Hors dessin, la toile ne retient plus le défilement de la page (voir `holdPageScrollsForPencil`).
        canvas.drawingGestureRecognizer.isEnabled = on
        canvas.drawingPolicy = finger ? .anyInput : .pencilOnly
        if on {
            holdPageScrollsForPencil()
            toolPicker.addObserver(canvas)
            canvas.tool = toolPicker.selectedTool
            // Aussi pour les pages qui apparaissent pendant le dessin (défilement, page suivante).
            toolPicker.setVisible(true, forFirstResponder: canvas)
        } else {
            toolPicker.setVisible(false, forFirstResponder: canvas)
            toolPicker.removeObserver(canvas)
        }
    }

    /// La page où l'on dessine devient premier répondeur : la palette reste affichée et
    /// « Annuler » / « Rétablir » agissent sur l'historique de **cette** page.
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        if !canvasView.isFirstResponder { canvasView.becomeFirstResponder() }
    }

    // Laisse passer les touches vers PDFKit hors mode dessin.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        canvas?.isUserInteractionEnabled == true ? super.hitTest(point, with: event) : nil
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !applying, bounds.width > 0 else { return }
        canonical = canvasView.drawing.transformed(using: pageTransform.inverted())
        MainActor.assumeIsolated { store?.update(source: sourcePage, drawing: canonical, from: self) }
    }
}
