// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import PDFKit
import PencilKit
import ReaderCore
import UIKit

/// Page du lecteur qui se tourne comme du papier (`pageCurl` d'iOS), comme dans le cahier du dictionnaire.
///
/// PDFKit ne sait pas plier une page : un `UIPageViewController` est posé au-dessus de la `PDFView`, visible **pendant le tour
/// seulement**. Il montre une photo de la planche affichée et des images des planches voisines, dessinées d'avance. La `PDFView`
/// reste la seule source de la page courante, des notes et de la position : elle change de page une fois, quand le tour est réussi
/// (doigt) ou lancé (flèches).
///
/// Mémoire : les images d'une planche de chaque côté, au plus ; la planche affichée n'en garde pas, ses notes et son encre changent.
@MainActor
final class PaperTurn: NSObject {
    /// Une feuille : la page présentée `index`, ou du vide (à côté d'une couverture seule). En page seule, `isBack` est son dos,
    /// uni : celui d'iOS est blanc et éblouit sur un fond sombre.
    final class Sheet: UIViewController {
        let index: Int, isBack: Bool
        let picture = UIImageView()
        init(index: Int, isBack: Bool = false) {
            self.index = index
            self.isBack = isBack
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }
        override func loadView() {
            picture.contentMode = .scaleToFill
            picture.clipsToBounds = true
            view = picture
        }
        /// Photo de la page telle qu'affichée, encre et surlignages compris.
        func show(photo: UIView) {
            loadViewIfNeeded()
            photo.frame = view.bounds
            photo.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(photo)
        }
    }

    private weak var reader: ReaderController?
    private var book: UIPageViewController?
    private var bookIsDouble = false, bookIsRTL = false
    /// Fond uni entre la `PDFView` et les feuilles pendant un tour : elle change de page et se recale dessous sans se voir.
    private let backdrop = UIView()
    /// Place du papier dans le lecteur, et numéro de la première page de la planche posée dedans.
    private var paper: CGRect = .zero
    private var first = 0
    private var images: [Int: UIImage] = [:]
    /// Images demandées, pour ne pas dessiner deux fois la même ; annulées avec elles.
    private var jobs: [Int: (id: Int, work: DispatchWorkItem)] = [:]
    private var lastJob = 0
    private var isTurning = false
    /// Feuilles prises au doigt et pas encore posées. iOS laisse prendre la suivante pendant que la première retombe : la fin de l'une
    /// ne termine pas l'autre, dont les feuilles resteraient collées sous les tours suivants.
    private var falling = 0
    /// Change à chaque tour et à chaque abandon : la fin d'un ancien tour ne touche plus à rien.
    private var turn = 0
    private var observers: [AnyCancellable] = []
    private static let queue = DispatchQueue(label: "reader.paper", qos: .userInitiated)

    init(reader: ReaderController) {
        self.reader = reader
        super.init()
        observers = [
            // Zoom commencé juste après un tour : la vraie page, tout de suite.
            NotificationCenter.default.publisher(for: .PDFViewScaleChanged, object: reader.pdfView).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let book = self.book, !book.view.isHidden, self.reader?.pdfView.isAtFit == false else { return }
                    self.cancel()
                }
            },
            NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.forgetImages() } },
            // Le papier s'arrête aussitôt : le lecteur reprend ses gestes habituels, sinon le doigt ne tournerait plus rien.
            NotificationCenter.default.publisher(for: UIAccessibility.reduceMotionStatusDidChangeNotification)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.reader?.applyDisplaySettings() } },
        ]
    }

    /// Papier choisi, et le doigt sert à tourner les pages (pas à surligner ni à dessiner). Pendant le dessin au Pencil, il ne les
    /// tourne qu'en page seule, comme avec « Glissement ».
    var isActive: Bool {
        guard let reader, reader.pdf != nil else { return false }
        return reader.settings.turnsLikePaper && !reader.ocrHighlightMode && !UIAccessibility.isReduceMotionEnabled
            && (!reader.isDrawing || reader.settings.layout == .single && !reader.model.drawWithFinger)
    }

    /// Le doigt peut prendre la feuille : page entière à l'écran et aucun texte en cours de sélection.
    private var canGrab: Bool {
        guard isActive, let reader, reader.pdfView.isAtFit, reader.selectionAnchor == nil else { return false }
        return !ReaderBarsPolicy.isVisibleSelection(reader.pdfView.currentSelection?.string)
    }

    // MARK: Préparation

    /// Repose les feuilles sur la planche affichée et prépare les voisines. À appeler page posée, réglage ou taille changés.
    func refresh() {
        guard isActive, let reader, let pdf = reader.pdf, let host = reader.pdfView.superview, host.window != nil else { return remove() }
        // Feuilles encore à l'écran : elles suivent la page ; `land` refera la préparation.
        guard book?.view.isHidden != false else { return follow() }
        guard !isTurning, reader.pdfView.isAtFit, let current = reader.pdfView.currentPage else { return }
        let index = pdf.index(for: current)
        guard index != NSNotFound else { return }
        let double = reader.settings.layout == .double, rtl = reader.settings.direction == .rightToLeft
        if book == nil || bookIsDouble != double || bookIsRTL != rtl { install(double: double, rtl: rtl, in: host) }
        guard let place = paperFrame(index, in: pdf) else { return remove() }
        guard let book else { return }
        if paper.size != place.size { forgetImages() }
        paper = place
        first = start(of: index)
        book.view.frame = place
        book.setViewControllers(leaves(first).map { Sheet(index: $0) }, direction: .forward, animated: false)
        book.view.isHidden = true
        // La planche affichée se photographie au moment du tour : ses images d'avant ne montreraient ni les notes ni l'encre ajoutées.
        prepareNeighbours()
    }

    /// Dessine les planches voisines et oublie les autres images, sauf celles de `kept`.
    private func prepareNeighbours(keeping kept: [Int] = []) {
        let near = [neighbour(after: true), neighbour(after: false)].compactMap { $0 }.flatMap(leaves).filter(exists)
        images = images.filter { near.contains($0.key) || kept.contains($0.key) }
        for (index, job) in jobs where !near.contains(index) && !kept.contains(index) {
            job.work.cancel()
            jobs[index] = nil
        }
        near.forEach { draw($0) }
    }

    /// Page changée autrement (réglette, sommaire, recherche) : les feuilles suivent. Le tour pose `first` avant de changer la page :
    /// une autre planche vient toujours d'ailleurs, et la feuille encore visible la cacherait.
    func pageMoved(to index: Int) {
        guard let book, start(of: index) != first else { return }
        refit()
        guard book.view.isHidden else { return cancel() }
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    /// Pages redessinées : les voisines aussi. Pendant un tour, seules les feuilles encore sans image sont redemandées.
    func redrawn() {
        guard book != nil else { return }
        forgetImages()
        guard isTurning else { return DispatchQueue.main.async { [weak self] in self?.refresh() } }
        for sheet in pending.allObjects where !sheet.isBack && sheet.picture.image == nil { draw(sheet.index) }
    }

    /// Document, notes, teinte, furigana ou encre changés : les images préparées ne ressemblent plus aux pages.
    func forgetImages() {
        images.removeAll()
        jobs.values.forEach { $0.work.cancel() }
        jobs.removeAll()
    }

    /// Abandonne le tour en cours, s'il y en a un, et rend la vraie page. Retirer le contrôleur est le seul arrêt sûr : changer ses
    /// feuilles pendant un tour fait planter iOS.
    func cancel() {
        guard book?.view.isHidden == false else { return }
        remove()
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    /// Retire tout, images comprises (lecteur fermé, dessin, zoom, autre transition).
    func remove() {
        turn += 1
        isTurning = false
        falling = 0
        forgetImages()
        showPage()
        guard let book else { return }
        self.book = nil
        for gesture in book.gestureRecognizers { gesture.view?.removeGestureRecognizer(gesture) }
        book.willMove(toParent: nil)
        book.view.removeFromSuperview()
        book.removeFromParent()
    }

    private func install(double: Bool, rtl: Bool, in host: UIView) {
        remove()
        // En lecture japonaise, une page seule tient par son bord droit.
        let spine: UIPageViewController.SpineLocation = double ? .mid : rtl ? .max : .min
        let book = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                        options: [.spineLocation: NSNumber(value: spine.rawValue)])
        book.isDoubleSided = true
        book.dataSource = self
        book.delegate = self
        book.view.isUserInteractionEnabled = false
        book.view.accessibilityElementsHidden = true
        book.view.isHidden = true
        guard let reader else { return }
        var responder: UIResponder? = host
        while let next = responder, !(next is UIViewController) { responder = next.next }
        (responder as? UIViewController)?.addChild(book)
        host.insertSubview(book.view, aboveSubview: reader.pdfView)
        if let parent = responder as? UIViewController { book.didMove(toParent: parent) }
        for gesture in book.gestureRecognizers {
            guard let pan = gesture as? UIPanGestureRecognizer else {
                // Le toucher de bord tournerait la page au lieu d'ouvrir le mot.
                gesture.isEnabled = false
                continue
            }
            // Le geste vit sur la `PDFView` : la feuille reste invisible et ne prend aucun autre toucher.
            pan.maximumNumberOfTouches = 1
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            reader.pdfView.addGestureRecognizer(pan)
        }
        self.book = book
        bookIsDouble = double
        bookIsRTL = rtl
    }

    // MARK: Planches

    private func start(of index: Int) -> Int {
        guard let reader, bookIsDouble else { return index }
        return PresentationLayout.spreadStart(of: index, firstPageAlone: reader.settings.firstPageAlone)
    }

    /// Pages de la planche qui commence à `first`, de gauche à droite à l'écran ; un vide à côté d'une page seule (couverture, fin).
    private func leaves(_ first: Int) -> [Int] {
        bookIsDouble ? PresentationLayout.spreadLeaves(first: first, count: reader?.pdf?.pageCount ?? 0, rightToLeft: bookIsRTL) : [first]
    }

    private func exists(_ index: Int) -> Bool { index >= 0 && index < reader?.pdf?.pageCount ?? 0 }

    /// Début de la planche voisine à droite (`after`) ou à gauche **à l'écran** ; `nil` au bout du livre.
    private func neighbour(after: Bool, of start: Int? = nil) -> Int? {
        let step = leaves(0).count, next = (start ?? first) + (after != bookIsRTL ? step : -step)
        return leaves(next).contains(where: exists) ? next : nil
    }

    /// Place de la planche dans le lecteur : la page affichée, ou deux fois sa largeur de part et d'autre de la reliure.
    private func paperFrame(_ index: Int, in pdf: PDFDocument) -> CGRect? {
        guard let reader, let page = pdf.page(at: index), let host = reader.pdfView.superview else { return nil }
        var frame = host.convert(reader.pdfView.convert(page.bounds(for: .cropBox), from: page), from: reader.pdfView)
        if bookIsDouble {
            let onLeft = index == leaves(start(of: index)).first
            frame = CGRect(x: onLeft ? frame.minX : frame.minX - frame.width, y: frame.minY, width: frame.width * 2, height: frame.height)
        }
        return frame.width > 20 && frame.height > 20 && frame.minX.isFinite && frame.minY.isFinite ? frame : nil
    }

    // MARK: Images

    /// Dessine la page `index` hors du fil principal, comme PDFKit le fait lui-même, sur les mêmes pages, pour les afficher.
    private func draw(_ index: Int) {
        guard images[index] == nil, jobs[index] == nil, let reader, let pdf = reader.pdf, let page = pdf.page(at: index),
              reader.presented.indices.contains(index) else { return }
        let size = CGSize(width: bookIsDouble ? paper.width / 2 : paper.width, height: paper.height)
        let picture = PagePicture(page: page, annotations: page.annotations.filter(\.shouldDisplay), ink: reader.ink.strokes(source: reader.presented[index].source), size: size,
                              scale: reader.pdfView.traitCollection.displayScale, background: reader.settings.background.uiColor,
                              // Contre la reliure, comme PDFKit, quand la page est plus étroite que sa voisine.
                              alignment: bookIsDouble ? (index == leaves(start(of: index)).first ? 1 : 0) : 0.5)
        lastJob += 1
        let id = lastJob
        let work = DispatchWorkItem { [weak self] in
            let image = picture.render()
            DispatchQueue.main.async {
                guard let self, self.jobs[index]?.id == id else { return }
                self.jobs[index] = nil
                self.images[index] = image
                for case let sheet as Sheet in self.book?.viewControllers ?? [] where sheet.index == index { sheet.picture.image = image }
                self.pending.allObjects.filter { $0.index == index && !$0.isBack }.forEach { $0.picture.image = image }
            }
        }
        jobs[index] = (id, work)
        Self.queue.async(execute: work)
    }

    /// Feuilles données à iOS pendant un tour : une image finie en retard y est encore posée.
    private let pending = NSHashTable<Sheet>.weakObjects()

    private func sheet(_ index: Int) -> Sheet {
        let sheet = Sheet(index: index)
        sheet.loadViewIfNeeded()
        if exists(index) {
            sheet.picture.image = images[index]
            if images[index] == nil {
                sheet.picture.backgroundColor = paperColor
                draw(index)
            }
        } else {
            // Le vide cache la page qu'il recouvre en se posant.
            sheet.picture.backgroundColor = reader?.pdfView.backgroundColor
        }
        pending.add(sheet)
        return sheet
    }

    /// Couleur moyenne d'une page prête (teinte et mode nuit compris) : jamais de feuille blanche en mode nuit.
    private var paperColor: UIColor {
        let night = PageTone.current == .dark || PageTone.current == .sepiaNight
        return images.values.first.flatMap(Self.average) ?? UIColor(white: night ? 0.1 : 1, alpha: 1)
    }

    /// Dos d'une page seule.
    private func back(of index: Int) -> Sheet {
        let sheet = Sheet(index: index, isBack: true)
        sheet.loadViewIfNeeded()
        sheet.picture.backgroundColor = paperColor
        return sheet
    }

    private static func average(_ image: UIImage) -> UIColor? {
        guard let source = image.cgImage else { return nil }
        guard let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixel = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.interpolationQuality = .medium
        context.draw(source, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        // Le contexte possède `pixel` : une version optimisée pourrait le libérer avant la lecture.
        return withExtendedLifetime(context) {
            UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        }
    }

    // MARK: Tour de page

    /// Flèches, clavier, trackpad et zones à toucher. Faux : rien n'a été fait, l'appelant change de page sans pli.
    func turnPage(to target: Int) -> Bool {
        guard isActive, let reader, reader.pdfView.isAtFit else { return false }
        guard !isTurning else {
            // Flèche touchée pendant un tour : la feuille est lâchée et la page demandée s'ouvre tout de suite.
            cancel()
            return false
        }
        guard let book, reader.pdfView.superview != nil, let page = reader.pdf?.page(at: target) else { return false }
        let next = start(of: target)
        guard next == neighbour(after: true) || next == neighbour(after: false) else { return false }
        begin()
        let id = turn
        let toRight = (next > first) != bookIsRTL
        // Page seule : la feuille qui tourne est celle qu'on quitte en avançant, celle qu'on retrouve en reculant.
        let turned = bookIsDouble ? [] : [back(of: min(first, next))]
        first = next
        reader.pdfView.go(to: page)
        let sheets = leaves(next).map(sheet) + turned
        // Changer de page cache les barres et déplace le lecteur : le pli commence une fois l'écran rangé, sinon la feuille part
        // de l'ancienne place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, id == self.turn else { return }
            book.setViewControllers(sheets, direction: toRight ? .forward : .reverse, animated: true) { [weak self] _ in
                // Hors du rappel d'iOS, qui range encore ses feuilles.
                DispatchQueue.main.async { self?.land(id) }
            }
        }
        return true
    }

    /// Photographie la planche affichée, la pose sur les feuilles et cache la vraie page dessous.
    private func begin() {
        guard let reader, let book, let host = reader.pdfView.superview else { return }
        turn += 1
        isTurning = true
        if reader.lookupRequest != nil { reader.endLookup() }
        // Après les photos, prises à la place de départ.
        defer { openLonePage(in: host) }
        guard book.view.isHidden else { return }
        // Un zoom ou une barre a pu déplacer la page depuis la préparation.
        if let page = reader.pdfView.currentPage, let pdf = reader.pdf, let place = paperFrame(pdf.index(for: page), in: pdf) {
            paper = place
            book.view.frame = place
        }
        let sheets = (book.viewControllers ?? []).compactMap { $0 as? Sheet }.filter { !$0.isBack }
        let width = paper.width / CGFloat(max(1, sheets.count))
        for (i, sheet) in sheets.enumerated() {
            let part = CGRect(x: paper.minX + CGFloat(i) * width, y: paper.minY, width: width, height: paper.height)
            if let photo = reader.pdfView.resizableSnapshotView(from: host.convert(part, to: reader.pdfView), afterScreenUpdates: false,
                                                                withCapInsets: .zero) { sheet.show(photo: photo) }
        }
        backdrop.frame = host.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.backgroundColor = reader.pdfView.backgroundColor
        backdrop.isUserInteractionEnabled = false
        host.insertSubview(backdrop, belowSubview: book.view)
        reader.pdfView.isUnderPaper = true
        // Avec un décor de thème, ce fond est transparent : la vraie page se verrait autour des feuilles. Le masque la cache sans
        // retirer les gestes à la `PDFView`.
        reader.pdfView.layer.mask = CALayer()
        book.view.backgroundColor = reader.pdfView.backgroundColor
        book.view.isHidden = false
    }

    /// Secours : iOS n'annonce pas toujours la fin d'un geste abandonné, et la photo resterait posée sur la vraie page. iOS ne dit pas si
    /// une feuille tombe encore ; deux passages sans doigt de suite, 1,6 s au moins, lui en laissent largement le temps.
    private func watch(_ id: Int, wasIdle: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, id == self.turn, self.isTurning, let book = self.book else { return }
            let isHeld = book.gestureRecognizers.contains { $0.state == .began || $0.state == .changed }
            if wasIdle, !isHeld { self.cancel() } else { self.watch(id, wasIdle: !isHeld) }
        }
    }

    /// PDFKit centre une page seule (couverture, fin) : sa planche glisse pour s'ouvrir au milieu, sinon la moitié sort de l'écran.
    /// `follow` la ramène si le tour est abandonné.
    private func openLonePage(in host: UIView) {
        let leaves = leaves(first)
        guard let book, leaves.count == 2, let alone = leaves.firstIndex(where: exists), !leaves.allSatisfy(exists) else { return }
        let shift = paper.width / 4 * (alone == 0 ? -1 : 1)
        guard abs(paper.midX + shift - host.bounds.midX) < paper.width / 8 else { return }
        paper = paper.offsetBy(dx: shift, dy: 0)
        UIView.animate(withDuration: 0.3) { book.view.frame = self.paper }
    }

    /// Fin d'un tour : la feuille reste un instant, le temps que PDFKit dessine la vraie page dessous.
    private func land(_ id: Int) {
        guard id == turn else { return }
        isTurning = false
        refit()
        follow()
        prepareNeighbours(keeping: leaves(first))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, id == self.turn else { return }
            self.uncover()
        }
    }

    /// Une planche un peu plus large que la précédente dépasse de l'écran : PDFKit la ferait défiler sous le doigt au lieu de laisser
    /// la feuille se tourner. Le recalage habituel la remet entière, puis rappelle `refresh`.
    private func refit() {
        guard let view = reader?.pdfView, view.isAtFit,
              abs(view.scaleFactorForSizeToFit - view.scaleFactor) > view.scaleFactor * 0.001 else { return }
        view.finishLayout(preserving: view.captureViewport())
    }

    /// Rend la vraie page après un tour fini, et repose les feuilles si elles étaient encore là.
    private func uncover() {
        guard !isTurning, let book, !book.view.isHidden else { return }
        showPage()
        book.view.isHidden = true
        refresh()
    }

    private func showPage() {
        backdrop.removeFromSuperview()
        reader?.pdfView.layer.mask = nil
        reader?.pdfView.isUnderPaper = false
    }

    /// Les barres se cachent en tournant la page et la font glisser de quelques points : les feuilles posées l'accompagnent.
    private func follow() {
        guard !isTurning, let reader, let book, let pdf = reader.pdf, let page = reader.pdfView.currentPage,
              let place = paperFrame(pdf.index(for: page), in: pdf), place != paper,
              abs(place.width / place.height - paper.width / paper.height) < 0.1 else { return }
        if place.size != paper.size { forgetImages() }
        paper = place
        UIView.animate(withDuration: 0.2) { book.view.frame = place }
    }
}

extension PaperTurn: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ controller: UIPageViewController, viewControllerBefore current: UIViewController) -> UIViewController? {
        neighbourSheet(of: current, after: false)
    }

    func pageViewController(_ controller: UIPageViewController, viewControllerAfter current: UIViewController) -> UIViewController? {
        neighbourSheet(of: current, after: true)
    }

    /// iOS demande les feuilles une à une, de gauche à droite à l'écran ; dans une planche japonaise, les pages sont déjà rangées ainsi.
    private func neighbourSheet(of current: UIViewController, after: Bool) -> UIViewController? {
        guard canGrab, let current = current as? Sheet else { return nil }
        let index = current.index
        if !bookIsDouble {
            // Dans l'ordre de lecture : page, son dos, page suivante.
            let forward = after != bookIsRTL
            if current.isBack { return sheet(forward ? index + 1 : index) }
            guard let next = neighbour(after: after, of: index) else { return nil }
            return back(of: min(index, next))
        }
        let start = start(of: index), leaves = leaves(start)
        // L'autre page de la même planche.
        if let inside = after ? leaves.last : leaves.first, inside != index { return sheet(inside) }
        guard let next = neighbour(after: after, of: start) else { return nil }
        return (after ? self.leaves(next).first : self.leaves(next).last).map(sheet)
    }

    func pageViewController(_ controller: UIPageViewController, willTransitionTo pending: [UIViewController]) {
        falling += 1
        begin()
        watch(turn)
    }

    func pageViewController(_ controller: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController],
                            transitionCompleted completed: Bool) {
        guard controller === book, isTurning else { return }
        falling = max(0, falling - 1)
        let id = turn
        if completed, let reader, let pdf = reader.pdf, let sheets = controller.viewControllers?.compactMap({ $0 as? Sheet }),
           let index = sheets.first(where: { !$0.isBack && exists($0.index) })?.index, let page = pdf.page(at: index) {
            first = start(of: index)
            reader.pdfView.go(to: page)
        }
        guard falling == 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.land(id) }
    }
}

/// Une page à dessiner, avec son encre, à la taille du papier.
private struct PagePicture: @unchecked Sendable {
    let page: PDFPage
    /// Relevées sur le fil principal, où elles changent.
    let annotations: [PDFAnnotation]
    let ink: PKDrawing?
    let size: CGSize
    let scale: CGFloat
    let background: UIColor
    /// Place de la page dans la largeur : 0 à gauche, 1 à droite.
    let alignment: CGFloat

    func render() -> UIImage {
        let box = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
        let natural = turned ? CGSize(width: box.height, height: box.width) : box.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            guard natural.width > 0, natural.height > 0 else { return }
            let fit = min(size.width / natural.width, size.height / natural.height)
            let place = CGRect(x: (size.width - natural.width * fit) * alignment, y: (size.height - natural.height * fit) / 2,
                               width: natural.width * fit, height: natural.height * fit)
            let cg = context.cgContext
            cg.saveGState()
            cg.clip(to: place)
            cg.setFillColor(gray: 1, alpha: 1)
            cg.fill(place)
            cg.translateBy(x: place.minX, y: place.maxY)
            cg.scaleBy(x: fit, y: -fit)
            cg.interpolationQuality = .high
            if let page = page as? TonedPage { page.drawComplete(with: .cropBox, to: cg, annotations: annotations) } else { page.draw(with: .cropBox, to: cg) }
            cg.restoreGState()
            guard let ink, !ink.strokes.isEmpty else { return }
            let placed = ink.transformed(using: PageGeometry.pageToView(box: box, rotation: page.rotation)
                .concatenating(CGAffineTransform(scaleX: fit, y: fit)))
            // Encre telle quelle : en thème sombre, le noir deviendrait blanc.
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                placed.image(from: CGRect(origin: .zero, size: place.size), scale: scale).draw(in: place)
            }
        }
    }
}
