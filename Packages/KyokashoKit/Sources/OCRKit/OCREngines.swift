// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
import Foundation
import PDFKit
import ReaderCore
import Vision

// Le paquet ONNX réutilise le crochet sans ajouter de dépendance à son manifeste.
public typealias OCRThreadInstrumentation = DiagnosticThreadHook

/// Ce qu'on donne à un moteur : une page de PDF, ou une image (banc d'essai).
public enum OCRInput: @unchecked Sendable {
    case pdfPage(url: URL, index: Int, additionalRotation: Int = 0)
    case image(CGImage)
}

/// Un moteur OCR : entrée → lignes de texte avec boîtes (ligne + caractères).
public protocol OCREngine: Sendable {
    var id: String { get }
    /// Faux tant que le modèle n'est pas téléchargé.
    var isAvailable: Bool { get }
    func recognize(_ input: OCRInput) async throws -> OCRPage
}

public extension OCREngine {
    var isAvailable: Bool { true }
}

// MARK: - Rendu d'une page de PDF en image

public enum PageRenderer {
    /// Rend la `cropBox` d'origine de la page en niveaux de gris (OCR : la couleur n'aide pas et
    /// coûte 4× plus de mémoire), côté le plus long ≈ `longSide` pixels.
    public static func render(url: URL, pageIndex: Int, longSide: Int = 3000,
                              additionalRotation: Int = 0) throws -> CGImage {
        try DiagnosticThreadHook.measure(.ocrRender, page: pageIndex, useRenderKind: true) {
            try render(url: url, pageIndex: pageIndex, gray: true, additionalRotation: additionalRotation) {
                size in Double(longSide) / max(size.width, size.height, 1)
            }
        }
    }

    /// Miniature en couleur, `width` pixels de large (bibliothèque, bande des pages).
    public static func thumbnail(document: CGPDFDocument, pageIndex: Int, width: Int) throws -> CGImage {
        try render(document, pageIndex: pageIndex, gray: false, additionalRotation: 0) {
            size in Double(width) / max(size.width, 1)
        }
    }

    private static func render(url: URL, pageIndex: Int, gray: Bool, additionalRotation: Int,
                               scale: (CGSize) -> Double) throws -> CGImage {
        // Document partagé (`PDFPool`) : un gros PDF n'est pas relu en entier à chaque page.
        // Rendu sous le verrou : Core Graphics ne promet rien si deux fils dessinent le même document.
        try PDFPool.withCGDocument(url) {
            try render($0, pageIndex: pageIndex, gray: gray, additionalRotation: additionalRotation, scale: scale)
        }
    }

    private static func render(_ pdf: CGPDFDocument, pageIndex: Int, gray: Bool, additionalRotation: Int,
                               scale: (CGSize) -> Double) throws -> CGImage {
        guard let page = pdf.page(at: pageIndex + 1) else { throw OCRError.pageUnavailable }
        let box = page.getBoxRect(.cropBox)
        let rotation = PageTransform.effectiveRotation(intrinsic: Int(page.rotationAngle),
                                                        additional: additionalRotation)
        let rotated = rotation == 90 || rotation == 270
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        let factor = scale(size)
        let width = max(1, Int((size.width * factor).rounded()))
        let height = max(1, Int((size.height * factor).rounded()))
        guard let ctx = gray
            ? CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            : CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw OCRError.renderFailed
        }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        // Pas de `getDrawingTransform` : il n'agrandit jamais (la page resterait petite au centre).
        // Mise à l'échelle, rotation intrinsèque de la page, puis origine de la cropBox.
        ctx.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        switch rotation {
        case 90: ctx.translateBy(x: 0, y: box.width); ctx.rotate(by: -.pi / 2)
        case 180: ctx.translateBy(x: box.width, y: box.height); ctx.rotate(by: .pi)
        case 270: ctx.translateBy(x: box.height, y: 0); ctx.rotate(by: .pi / 2)
        default: break
        }
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.clip(to: box)
        ctx.drawPDFPage(page)
        guard let image = ctx.makeImage() else { throw OCRError.renderFailed }
        return image
    }
}

// MARK: - Apple Vision

/// Apple Vision, japonais + anglais, niveau `.accurate` (le seul qui lit le japonais).
public extension OCRPage {
    /// Pour le dessin des zones seulement : sur une page surtout verticale, sans les bouts de dessin lus comme un caractère.
    func withoutDrawingFragments() -> OCRPage {
        guard lines.filter(\.vertical).count * 2 > lines.count else { return self }
        var page = self
        page.lines.removeAll(where: VisionOCREngine.isDrawingFragment)
        return page
    }
}

public struct VisionOCREngine: OCREngine {
    /// Bout de dessin lu comme un caractère : seul, hors chiffre, et peu sûr ou étranger au japonais (ni kana ni kanji).
    public static func isDrawingFragment(_ line: OCRLine) -> Bool {
        guard line.hasPrintedRuby == nil, line.text.count == 1, let c = line.text.first, !c.isNumber else { return false }
        return line.confidence < 0.5 || !OCRProofreader.isJapanese(c)
    }

    public let id = OCREngineID.vision
    public var languages = ["ja-JP", "en-US"]

    public init() {}

    public func recognize(_ input: OCRInput) async throws -> OCRPage {
        try DiagnosticThreadHook.measure(.ocrEngine) { try recognizeSync(input) }
    }

    private func recognizeSync(_ input: OCRInput) throws -> OCRPage {
        let start = Date()
        let image: CGImage
        switch input {
        case .pdfPage(let url, let index, let rotation):
            image = try PageRenderer.render(url: url, pageIndex: index, additionalRotation: rotation)
        case .image(let cg): image = cg
        }
        try Task.checkCancellation()
        let lines = try DiagnosticThreadHook.measure(.vision) { try Self.run(image, languages: languages) }
        return OCRPage(engine: id, lines: lines, durationMs: Int(Date().timeIntervalSince(start) * 1000))
    }

    static func run(_ image: CGImage, languages: [String]) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        // Par défaut Vision ignore le texte de moins de 1/32 de la hauteur de l'image : les petits
        // caractères et les furigana d'un manuel passaient à la trappe.
        request.minimumTextHeight = 0.004
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let aspect = Double(image.width) / Double(max(image.height, 1))
        var lines: [OCRLine] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let box = NormBox.fromVision(observation.boundingBox)
            let count = text.count
            let vertical = CharacterLayout.isVertical(box, imageAspect: aspect, characters: count)
            // Boîtes par caractère mesurées par Vision, gardées si cohérentes.
            var measured: [NormBox?] = []
            measured.reserveCapacity(count)
            var index = text.startIndex
            while index < text.endIndex {
                let next = text.index(after: index)
                let rect = (try? candidate.boundingBox(for: index..<next))?.boundingBox
                measured.append(rect.map(NormBox.fromVision))
                index = next
            }
            let ok = CharacterLayout.validate(measured, count: count, vertical: vertical)
            let charBoxes = ok ? measured.compactMap { $0 } : CharacterLayout.proportional(text, in: box, vertical: vertical)
            lines.append(OCRLine(text: text, box: box, charBoxes: charBoxes, measuredCharBoxes: ok,
                                 vertical: vertical, confidence: Double(candidate.confidence)))
        }
        // Vision ignore le japonais vertical : ce qu'il n'a pas lu passe par `VerticalTextReader`.
        lines += try VerticalTextReader.read(image, languages: languages, skipping: lines.map(\.box))
        // Du vertical sur la page : colonnes de droite à gauche, bloc par bloc, même à côté de lignes horizontales. La recherche au
        // dictionnaire enchaîne les lignes suivantes, elle lirait sinon les colonnes à l'envers.
        if lines.contains(where: \.vertical) {
            // Page de manga : Vision y lit aussi des bouts de dessin, un caractère à la fois. Ils restent dans le résultat
            // (panneau, dictionnaire, recherche) ; seul le dessin des zones les écarte (`OCRPage.withoutDrawingFragments`,
            // contre-revue du chantier 1.5.0, P2 2).
            return OCRLayout.verticalReadingOrder(OCRPage(engine: "vision", lines: lines, durationMs: 0))
        }
        // Ordre de lecture approximatif : de haut en bas, puis de gauche à droite.
        lines.sort { abs($0.box.y - $1.box.y) > 0.01 ? $0.box.y < $1.box.y : $0.box.x < $1.box.x }
        return lines
    }
}

// MARK: - Texte intégré au PDF

/// Texte déjà présent dans le PDF (cours numériques) : exact, instantané, boîtes par caractère
/// fournies par PDFKit. Ne marche pas sur les scans (page = image).
public struct PDFTextEngine: OCREngine {
    public let id = OCREngineID.pdfText

    public init() {}

    /// La page a-t-elle assez de texte intégré pour se passer d'OCR ? (Réponse gardée en mémoire.)
    public static func hasTextLayer(url: URL, pageIndex: Int, diagnosticDocumentID: String? = nil) -> Bool {
        DiagnosticThreadHook.measure(.pdfProbe, documentID: diagnosticDocumentID, page: pageIndex) {
            PDFPool.hasTextLayer(url: url, pageIndex: pageIndex) { document in
                guard let s = document.page(at: pageIndex)?.string else { return false }
                // Les scanners peuvent ajouter du texte OCR invisible sur une photo de la page. Pour placer les
                // furigana, il faut alors relire l'image : les boîtes de ce texte PDF ne sont pas fiables.
                return Self.isEnoughText(s) && !Self.hasPageSizedImage(url: url, pageIndex: pageIndex)
            }
        }
    }

    /// Une image haute résolution qui couvre presque toute la page signale un PDF issu d'un scanner, même si
    /// celui-ci a aussi créé une couche de texte recherchable. Les illustrations d'un PDF numérique, plus petites,
    /// ne changent pas le choix du moteur OCR.
    private static func hasPageSizedImage(url: URL, pageIndex: Int) -> Bool {
        (try? PDFPool.withCGDocument(url) { document -> Bool in
            guard let page = document.page(at: pageIndex + 1),
                  let table = CGPDFOperatorTableCreate() else { return false }
            let content = CGPDFContentStreamCreateWithPage(page)
            defer { CGPDFContentStreamRelease(content); CGPDFOperatorTableRelease(table) }
            let state = PageImageScan(box: page.getBoxRect(.cropBox))
            CGPDFOperatorTableSetCallback(table, "q") { _, info in
                guard let info else { return }
                let scan = Unmanaged<PageImageScan>.fromOpaque(info).takeUnretainedValue()
                scan.stack.append(scan.transform)
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, info in
                guard let info else { return }
                let scan = Unmanaged<PageImageScan>.fromOpaque(info).takeUnretainedValue()
                if let saved = scan.stack.popLast() { scan.transform = saved }
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
                guard let info else { return }
                let scan = Unmanaged<PageImageScan>.fromOpaque(info).takeUnretainedValue()
                var values = [CGPDFReal](repeating: 0, count: 6)
                for i in (0..<6).reversed() {
                    guard CGPDFScannerPopNumber(scanner, &values[i]) else { return }
                }
                let matrix = CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3],
                                               tx: values[4], ty: values[5])
                scan.transform = matrix.concatenating(scan.transform)
            }
            CGPDFOperatorTableSetCallback(table, "Do") { scanner, info in
                guard let info else { return }
                let scan = Unmanaged<PageImageScan>.fromOpaque(info).takeUnretainedValue()
                var name: UnsafePointer<CChar>?
                guard CGPDFScannerPopName(scanner, &name), let name,
                      let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name) else { return }
                var imageStream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &imageStream), let imageStream,
                      let dictionary = CGPDFStreamGetDictionary(imageStream) else { return }
                var subtype: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype),
                      let subtype, String(cString: subtype) == "Image" else { return }
                var width: CGPDFInteger = 0, height: CGPDFInteger = 0
                guard CGPDFDictionaryGetInteger(dictionary, "Width", &width),
                      CGPDFDictionaryGetInteger(dictionary, "Height", &height),
                      width > 0, height > 0, Double(width) * Double(height) >= 800_000,
                      scan.box.width > 0, scan.box.height > 0 else { return }
                let drawn = CGRect(x: 0, y: 0, width: 1, height: 1).applying(scan.transform).intersection(scan.box)
                if !drawn.isNull, drawn.width * drawn.height >= scan.box.width * scan.box.height * 0.72 {
                    scan.found = true
                }
            }
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(state).toOpaque())
            defer { CGPDFScannerRelease(scanner) }
            return CGPDFScannerScan(scanner) && state.found
        }) ?? false
    }

    private final class PageImageScan {
        let box: CGRect
        var transform = CGAffineTransform.identity
        var stack: [CGAffineTransform] = []
        var found = false
        init(box: CGRect) { self.box = box }
    }

    static func isEnoughText(_ s: String) -> Bool {
        s.unicodeScalars.lazy.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count >= 8
    }

    public func recognize(_ input: OCRInput) async throws -> OCRPage {
        let start = Date()
        guard case .pdfPage(let url, let index, let additionalRotation) = input else { throw OCRError.noTextLayer }
        return try DiagnosticThreadHook.measure(.ocrEngine, page: index) {
            try PDFPool.withDocument(url) { document in
                guard let page = document.page(at: index) else { throw OCRError.pageUnavailable }
                let result = try Self.extract(page, start: start, engine: id)
                return result.rotatedClockwise(additionalRotation)
            }
        }
    }

    private static func extract(_ page: PDFPage, start: Date, engine id: String) throws -> OCRPage {
        guard let string = page.string.map(TwinKanji.plain), isEnoughText(string) else { throw OCRError.noTextLayer }
        let box = page.bounds(for: .cropBox)
        let ns = string as NSString
        var lines: [OCRLine] = []
        var text = ""
        var boxes: [NormBox] = []

        // Même repère que le rendu OCR (rotation intrinsèque comprise), voir `PageFrame`.
        let frame = PageFrame(box: box, rotation: page.rotation)
        func normalized(_ r: CGRect) -> NormBox {
            let a = frame.normalized(CGPoint(x: r.minX, y: r.minY)), b = frame.normalized(CGPoint(x: r.maxX, y: r.maxY))
            return NormBox(x: min(a.x, b.x), y: min(a.y, b.y), w: abs(b.x - a.x), h: abs(b.y - a.y))
        }
        let aspect = frame.rotation % 180 == 0 ? box.width / box.height : box.height / box.width
        func flush() {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            defer { text = ""; boxes = [] }
            guard !trimmed.isEmpty, !boxes.isEmpty, boxes.count == text.count else { return }
            let union = boxes.dropFirst().reduce(boxes[0].rect) { $0.union($1.rect) }
            let lineBox = NormBox(union)
            let vertical = CharacterLayout.isVertical(lineBox, imageAspect: aspect, characters: text.count)
            lines.append(OCRLine(text: text, box: lineBox, charBoxes: boxes, measuredCharBoxes: true,
                                 vertical: vertical, confidence: 1))
        }

        // `glyph` : `characterBounds(at:)` ne compte pas les fins de ligne, contrairement au texte.
        var i = 0, glyph = 0
        var previous: CGRect?
        while i < ns.length {
            let range = ns.rangeOfComposedCharacterSequence(at: i)
            let piece = ns.substring(with: range)
            i = NSMaxRange(range)
            if piece == "\n" || piece == "\r" || piece == "\r\n" { flush(); previous = nil; continue }
            let r = page.characterBounds(at: glyph)
            glyph += range.length
            // Saut de ligne implicite : le caractère n'est plus sur la même ligne visuelle.
            if let p = previous, !r.isEmpty, abs(r.midY - p.midY) > max(r.height, p.height) * 0.8,
               abs(r.midX - p.midX) > max(r.width, p.width) * 0.8 {
                flush()
            }
            text += piece
            boxes.append(r.isEmpty ? (boxes.last ?? normalized(CGRect(x: box.minX, y: box.minY, width: 0, height: 0))) : normalized(r))
            if !r.isEmpty { previous = r }
        }
        flush()
        return OCRPage(engine: id, lines: lines, durationMs: Int(Date().timeIntervalSince(start) * 1000), version: OCRPage.pdfTextVersion)
    }
}

// MARK: - Documents PDF partagés

/// Un seul document ouvert gardé par type (PDFKit pour le texte, Core Graphics pour le rendu) :
/// l'OCR de tout un livre ne relit plus le fichier entier à chaque page. PDFKit n'aime pas être
/// utilisé par plusieurs fils à la fois : tout accès passe par le verrou.
public enum PDFPool {
    private static let lock = NSRecursiveLock()
    private nonisolated(unsafe) static var kit: (url: URL, document: PDFDocument)?
    private nonisolated(unsafe) static var cg: (url: URL, document: CGPDFDocument)?
    private nonisolated(unsafe) static var textLayer: [String: Bool] = [:]

    public static func withDocument<T>(_ url: URL, _ body: (PDFDocument) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if kit?.url != url {
            guard let document = PDFDocument(url: url) else { throw OCRError.pageUnavailable }
            kit = (url, document)
        }
        return try body(kit!.document)
    }

    public static func withCGDocument<T>(_ url: URL, _ body: (CGPDFDocument) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        if cg?.url != url { cg = CGPDFDocument(url as CFURL).map { (url, $0) } }
        guard let document = cg?.document else { throw OCRError.pageUnavailable }
        return try body(document)
    }

    static func hasTextLayer(url: URL, pageIndex: Int, check: (PDFDocument) -> Bool) -> Bool {
        let key = "\(url.path)#\(pageIndex)"
        lock.lock(); defer { lock.unlock() }
        if let known = textLayer[key] { return known }
        // Fichier illisible pour l'instant : réponse « non » sans la retenir.
        guard let value = try? withDocument(url, check) else { return false }
        if textLayer.count > 20_000 { textLayer.removeAll() }
        textLayer[key] = value
        return value
    }

    /// Libère les documents (lecteur fermé, document supprimé, manque de mémoire).
    /// Peut attendre la fin d'un OCR en cours : à appeler hors du fil principal.
    public static func release(_ url: URL? = nil, diagnosticDocumentID: String? = nil) {
        DiagnosticThreadHook.measure(.pdfRelease, documentID: diagnosticDocumentID) {
            lock.lock(); defer { lock.unlock() }
            if url == nil || kit?.url == url { kit = nil }
            if url == nil || cg?.url == url { cg = nil }
            if let url { textLayer = textLayer.filter { !$0.key.hasPrefix(url.path + "#") } }
        }
    }
}

/// C1.9 (audit du 09/11/2026) : une lecture OCR annulée (page tournée, file vidée, document fermé) ne doit pas
/// s'afficher comme un échec.
public enum OCRCancellation {
    public static func isCancellation(_ error: Error, taskCancelled: Bool) -> Bool {
        if taskCancelled || error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError
    }
}
