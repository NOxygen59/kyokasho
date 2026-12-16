// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import GLMOCRKit
import CoreGraphics
import XCTest
import zlib

/// Préparation d'image de PaddleOCR-VL (PADDLE-APP-001, P1), sans modèle : valeurs attendues calculées par la
/// référence Python (`smart_resize` de mlx-vlm, Pillow 12 en bicubique) sur des mires fabriquées.
final class PaddleImageTests: XCTestCase {
    func testTargetSizeMatchesReference() throws {
        let cases: [(Int, Int, [Int]?)] = [
            (1, 1, [336, 336]), (14, 14, [336, 336]), (20, 27, [308, 392]), (28, 28, [336, 336]), (40, 42, [336, 364]),
            (41, 37, [364, 336]), (42, 70, [280, 448]), (70, 42, [448, 280]), (83, 1600, [84, 1596]), (1600, 83, [1596, 84]),
            (89, 1600, [84, 1596]), (98, 126, [308, 392]), (126, 98, [392, 308]), (336, 336, [336, 336]), (335, 337, [336, 336]),
            (294, 406, [308, 420]), (406, 294, [420, 308]), (1000, 1000, [980, 980]), (1003, 1001, [980, 980]), (1184, 1600, [840, 1148]),
            (1600, 1184, [1148, 840]), (3000, 2000, [1204, 812]), (28, 5600, [28, 5600]), (5600, 28, [5600, 28]), (28, 5601, nil),
            (10, 2000, [28, 5600]), (10, 2001, nil), (5, 1000, [28, 5600]), (7, 1401, nil), (350, 322, [336, 336]),
            (378, 490, [392, 504])
        ]
        for (h, w, expected) in cases {
            let size = try? PaddleImage.targetSize(height: h, width: w)
            XCTAssertEqual(size.map { [$0.height, $0.width] }, expected, "\(h) x \(w)")
        }
        XCTAssertThrowsError(try PaddleImage.targetSize(height: 0, width: 10))
    }

    /// Mire aux trois couleurs différentes : rouge et bleu permutés, ou lignes et colonnes échangées, changent l'empreinte.
    private var chart: PaddleImage.RGB {
        let w = 37, h = 23
        var bytes: [UInt8] = []
        for y in 0 ..< h { for x in 0 ..< w {
            bytes += [UInt8((x * 7 + y * 3) % 256), UInt8((x * x + y * 11) % 256), (x / 5 + y / 4) % 2 == 1 ? 255 : 0]
        } }
        return .init(width: w, height: h, bytes: bytes)
    }

    /// Mêmes octets que Pillow : agrandir, réduire, un seul sens à la fois.
    func testResizeMatchesPillowByteForByte() {
        let cases: [(Int, Int, UInt)] = [(56, 28, 2_832_487_896), (28, 84, 3_154_702_138), (37, 56, 227_512_625),
                                         (14, 14, 2_618_449_061), (28, 23, 995_233_494),
                                         // Hauteur d'abord, puis le seuil exact où l'ordre bascule.
                                         (40, 14, 3_235_129_890), (36, 20, 1_146_205_542), (36, 21, 2_065_364_174)]
        for (w, h, expected) in cases {
            let out = PaddleImage.resize(chart, height: h, width: w)
            XCTAssertEqual([out.width, out.height, out.bytes.count], [w, h, w * h * 3])
            XCTAssertEqual(UInt(crc32(0, out.bytes, uInt(out.bytes.count))), expected, "\(w) x \(h)")
        }
    }

    /// Carreau par carreau, puis couleur, ligne, colonne. L'image a déjà la bonne taille : aucun redimensionnement.
    func testPatchOrder() throws {
        let w = 392, h = 308
        var bytes: [UInt8] = []
        for y in 0 ..< h { for x in 0 ..< w { bytes += [UInt8(x % 256), UInt8(y % 256), UInt8((x + 2 * y) % 256)] } }
        let out = try PaddleImage.patches(.init(width: w, height: h, bytes: bytes))
        XCTAssertEqual([out.gridHeight, out.gridWidth, out.values.count], [22, 28, w * h * 3])
        func value(_ gy: Int, _ gx: Int, _ c: Int, _ y: Int, _ x: Int) -> Float { out.values[(((gy * 28 + gx) * 3 + c) * 14 + y) * 14 + x] }
        for (gy, gx, y, x) in [(0, 0, 0, 0), (0, 1, 2, 3), (1, 0, 13, 0), (21, 27, 5, 11)] {
            let px = gx * 14 + x, py = gy * 14 + y
            for (c, raw) in [px % 256, py % 256, (px + 2 * py) % 256].enumerated() {
                XCTAssertEqual(value(gy, gx, c, y, x), Float(raw) / 127.5 - 1, accuracy: 1e-6)
            }
        }
    }

    /// Le haut reste en haut, les couleurs ne tournent pas, la transparence devient blanche.
    func testDrawing() throws {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 1, width: 1, height: 1))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        XCTAssertEqual(try PaddleImage.rgb(context.makeImage()!).bytes, [255, 0, 0, 255, 255, 255, 255, 255, 255, 0, 0, 255])
    }

    func testPositions() throws {
        // Deux mots, une image de 2 × 3 blocs, deux mots.
        let p = try PaddleOCRVL.positions(tokens: [1, 2, 9, 9, 9, 9, 9, 9, 3, 4], imageToken: 9, gridHeight: 4, gridWidth: 6)
        XCTAssertEqual(p.axes, [[0, 1, 2, 2, 2, 2, 2, 2, 5, 6], [0, 1, 2, 2, 2, 3, 3, 3, 5, 6], [0, 1, 2, 3, 4, 2, 3, 4, 5, 6]])
        XCTAssertEqual(p.delta, -3)
        for tokens in [[1, 2], [1, 9, 9, 2], [9, 9, 1, 9, 9, 9, 9], [9, 9, 9, 9, 9, 9, 9]] {
            XCTAssertThrowsError(try PaddleOCRVL.positions(tokens: tokens, imageToken: 9, gridHeight: 4, gridWidth: 6))
        }
    }
}
