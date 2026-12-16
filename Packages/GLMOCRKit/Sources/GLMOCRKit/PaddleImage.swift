// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CoreGraphics
import Foundation

/// Préparation d'image de PaddleOCR-VL (PADDLE-APP-001, P1), sans MLX : mêmes dimensions et mêmes octets que la
/// référence Python (`mlx-vlm`, qui redimensionne avec Pillow). Core Image n'est pas employé pour redimensionner :
/// son filtre bicubique ne donne pas les mêmes pixels, et un écart d'image se confondrait avec une erreur du portage.
enum PaddleImage {
    /// Côté d'un carreau, en pixels, et nombre de carreaux réunis par côté (réglages du modèle).
    static let patch = 14, merge = 2
    static var factor: Int { patch * merge }
    /// Surface d'image acceptée (`preprocessor_config.json`).
    static let minPixels = 112_896, maxPixels = 1_003_520
    /// Plus grande image d'origine acceptée : 32 millions de pixels, soit ≈ 225 Mo pour la copier puis la préparer.
    static let maxSourcePixels = 32_000_000

    enum Failure: Error, Equatable {
        /// Image vide, ou plus de 200 fois plus longue que large : le modèle ne l'accepte pas.
        case unsupportedShape
        /// Image d'origine trop grande pour la mémoire de l'iPad.
        case tooLarge
        /// Le système n'a pas pu dessiner l'image en mémoire.
        case drawing
    }

    /// Image en octets rouge, vert, bleu, ligne par ligne depuis le haut.
    struct RGB: Equatable {
        var width: Int, height: Int
        var bytes: [UInt8]
    }

    /// Dimensions présentées au modèle : multiples de 28, surface bornée, proportions gardées au mieux.
    /// Les demis s'arrondissent au pair, comme Python ; un côté trop petit est agrandi **avant** le contrôle de forme.
    static func targetSize(height: Int, width: Int) throws -> (height: Int, width: Int) {
        guard height > 0, width > 0 else { throw Failure.unsupportedShape }
        let f = Double(factor)
        var h = Double(height), w = Double(width)
        if h < f { w = (w * f / h).rounded(.toNearestOrEven); h = f }
        if w < f { h = (h * f / w).rounded(.toNearestOrEven); w = f }
        guard max(h, w) / min(h, w) <= 200 else { throw Failure.unsupportedShape }
        var outH = (h / f).rounded(.toNearestOrEven) * f, outW = (w / f).rounded(.toNearestOrEven) * f
        if outH * outW > Double(maxPixels) {
            let beta = (h * w / Double(maxPixels)).squareRoot()
            outH = (h / beta / f).rounded(.down) * f; outW = (w / beta / f).rounded(.down) * f
        } else if outH * outW < Double(minPixels) {
            let beta = (Double(minPixels) / (h * w)).squareRoot()
            outH = (h * beta / f).rounded(.up) * f; outW = (w * beta / f).rounded(.up) * f
        }
        guard outH > 0, outW > 0 else { throw Failure.unsupportedShape }
        return (Int(outH), Int(outW))
    }

    /// À appeler **avant** de dessiner ou de copier : refuse une image trop grande ou trop allongée sans rien réserver.
    static func checkSource(width: CGFloat, height: CGFloat) throws {
        guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { throw Failure.unsupportedShape }
        guard width * height <= CGFloat(maxSourcePixels) else { throw Failure.tooLarge }
        _ = try targetSize(height: Int(height), width: Int(width))
    }

    /// Dessine l'image en sRGB, sur fond blanc : un profil de couleur est converti, la transparence devient du papier.
    static func rgb(_ image: CGImage) throws -> RGB {
        let w = image.width, h = image.height
        try checkSource(width: CGFloat(w), height: CGFloat(h))
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw Failure.drawing }
        var bytes = [UInt8](repeating: 0, count: w * h * 3)
        for i in 0 ..< w * h { for c in 0 ..< 3 { bytes[i * 3 + c] = rgba[i * 4 + c] } }
        return RGB(width: w, height: h, bytes: bytes)
    }

    /// Poids du filtre bicubique (a = -0,5) pour chaque pixel de sortie, en virgule fixe sur 22 bits, comme Pillow.
    private static func weights(from input: Int, to output: Int) -> [(start: Int, values: [Int32])] {
        let scale = Double(Float(input)) / Double(output), filterScale = max(scale, 1), support = 2 * filterScale
        let inverse = 1 / filterScale
        func bicubic(_ x: Double) -> Double {
            let x = abs(x), a = -0.5
            if x < 1 { return ((a + 2) * x - (a + 3)) * x * x + 1 }
            return x < 2 ? (((x - 5) * x + 8) * x - 4) * a : 0
        }
        return (0 ..< output).map { i in
            let center = (Double(i) + 0.5) * scale
            let start = max(0, Int(center - support + 0.5)), end = min(input, Int(center + support + 0.5))
            var k = (start ..< end).map { bicubic((Double($0) - center + 0.5) * inverse) }
            let sum = k.reduce(0, +)
            if sum != 0 { k = k.map { $0 / sum } }
            return (start, k.map { Int32(($0 < 0 ? -0.5 : 0.5) + $0 * Double(1 << 22)) })
        }
    }

    /// Redimensionnement bicubique de Pillow 13 : deux passes, chacune arrondie à l'octet. Leur ordre compte (les valeurs
    /// qui débordent sont coupées entre les deux) : hauteur d'abord si elle diminue plus de deux fois plus que la largeur.
    static func resize(_ image: RGB, height: Int, width: Int) -> RGB {
        let less = image.height - height, heightFirst = less > 0 && less > (image.width - width) * 2
        return heightFirst ? resizeWidth(resizeHeight(image, to: height), to: width) : resizeHeight(resizeWidth(image, to: width), to: height)
    }

    private static func clip(_ v: Int32) -> UInt8 { UInt8(clamping: v >> 22) }

    private static func resizeWidth(_ image: RGB, to width: Int) -> RGB {
        guard width != image.width else { return image }
        let k = weights(from: image.width, to: width)
        var out = [UInt8](repeating: 0, count: width * image.height * 3)
        image.bytes.withUnsafeBufferPointer { source in
            for y in 0 ..< image.height {
                for x in 0 ..< width {
                    var r: Int32 = 1 << 21, g = r, b = r
                    var at = (y * image.width + k[x].start) * 3
                    for w in k[x].values { r += Int32(source[at]) * w; g += Int32(source[at + 1]) * w; b += Int32(source[at + 2]) * w; at += 3 }
                    let to = (y * width + x) * 3
                    out[to] = clip(r); out[to + 1] = clip(g); out[to + 2] = clip(b)
                }
            }
        }
        return RGB(width: width, height: image.height, bytes: out)
    }

    private static func resizeHeight(_ image: RGB, to height: Int) -> RGB {
        guard height != image.height else { return image }
        let k = weights(from: image.height, to: height), row = image.width * 3
        var out = [UInt8](repeating: 0, count: row * height)
        image.bytes.withUnsafeBufferPointer { source in
            for y in 0 ..< height {
                for x in 0 ..< row {
                    var v: Int32 = 1 << 21
                    var at = k[y].start * row + x
                    for w in k[y].values { v += Int32(source[at]) * w; at += row }
                    out[y * row + x] = clip(v)
                }
            }
        }
        return RGB(width: image.width, height: height, bytes: out)
    }

    /// Carreaux normalisés (-1 à 1), rangés carreau par carreau, puis couleur, ligne, colonne.
    /// - Returns: valeurs et grille en carreaux (hauteur, largeur).
    static func patches(_ image: RGB) throws -> (values: [Float], gridHeight: Int, gridWidth: Int) {
        let size = try targetSize(height: image.height, width: image.width)
        let resized = resize(image, height: size.height, width: size.width)
        let table = (0 ... 255).map { Float((Double($0) / 255 - 0.5) / 0.5) }
        let gridH = size.height / patch, gridW = size.width / patch
        var values = [Float](); values.reserveCapacity(resized.bytes.count)
        resized.bytes.withUnsafeBufferPointer { source in
            for gy in 0 ..< gridH { for gx in 0 ..< gridW { for c in 0 ..< 3 { for y in 0 ..< patch {
                let start = ((gy * patch + y) * size.width + gx * patch) * 3 + c
                for x in 0 ..< patch { values.append(table[Int(source[start + x * 3])]) }
            } } } }
        }
        return (values, gridH, gridW)
    }
}
