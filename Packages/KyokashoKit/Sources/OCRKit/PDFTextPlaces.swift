// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import PDFKit
import ReaderCore

public extension PDFPage {
    /// Place d'une partie de `string`. `characterBounds(at:)` et `characterIndex(at:)` numérotent les signes autrement que `string`, et pas
    /// pareil sur Mac et sur iPad (mesuré le 31/12/2026) : ne pas les employer.
    func textBounds(_ range: NSRange) -> CGRect { selection(for: range)?.bounds(for: self) ?? .zero }
}

/// Le texte d'une page PDF et la place de chacun de ses signes (relevée au premier toucher), pour trouver celui qu'on touche.
public final class PDFTextPlaces {
    /// Tel que PDFKit le rend : à passer par `TwinKanji.plain` avant de le lire.
    public let text: NSString
    private let page: PDFPage
    private lazy var signs: [(location: Int, rect: CGRect)] = {
        var signs: [(Int, CGRect)] = [], i = 0
        while i < text.length {
            let range = text.rangeOfComposedCharacterSequence(at: i)
            i = NSMaxRange(range)
            guard !text.substring(with: range).allSatisfy(\.isWhitespace) else { continue }
            let rect = page.textBounds(range)
            if !rect.isEmpty { signs.append((range.location, rect)) }
        }
        return signs
    }()

    public init(_ page: PDFPage) {
        self.page = page
        text = (page.string ?? "") as NSString
    }

    /// Assez de signes pour se passer de l'OCR.
    public var isEnough: Bool { PDFTextEngine.isEnoughText(text as String) }

    /// Index dans `text` du signe touché, ou du plus proche à moins de `margin` points de page.
    public func location(at point: CGPoint, margin: CGFloat) -> Int? {
        func far(_ r: CGRect) -> (CGFloat, CGFloat) {
            (hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY)),
             hypot(r.midX - point.x, r.midY - point.y))
        }
        guard let nearest = signs.min(by: { far($0.rect) < far($1.rect) }), far(nearest.rect).0 <= margin else { return nil }
        return nearest.location
    }
}
