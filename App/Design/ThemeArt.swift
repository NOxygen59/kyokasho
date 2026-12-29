// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ImageIO
import ReaderCore
import SwiftUI
import UIKit

/// Images et films des thèmes, empaquetés ensemble dans le dossier `Themes` de l'app. Absents (copie du code sans ces
/// fichiers), chaque thème garde ses couleurs, ses formes et ses motifs tracés.
enum ThemeArt {
    /// Seules les images du thème affiché restent en mémoire ; iOS vide ce cache sous pression.
    private static let cache = NSCache<NSString, UIImage>()

    static func url(_ file: String) -> URL? {
        Bundle.main.url(forResource: file, withExtension: nil, subdirectory: "Themes")
    }

    /// Image réduite à `points` de large (jamais agrandie), décodée une fois.
    static func image(_ file: String, width points: CGFloat) -> UIImage? {
        // Par paliers : une fenêtre qu'on redimensionne ne garde pas une copie par largeur.
        let pixels = (Int(points * UIScreen.main.scale) + 63) / 64 * 64
        let key = "\(file)|\(pixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = url(file), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = size[kCGImagePropertyPixelWidth] as? Int, let h = size[kCGImagePropertyPixelHeight] as? Int, w > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(pixels, pixels * h / w)] as CFDictionary) else { return nil }
        let result = UIImage(cgImage: image)
        cache.setObject(result, forKey: key)
        return result
    }

    /// Planche du thème, montrée par trois touchers ; `nil` : thème sans planche, ou copie du code sans images.
    static func board(_ theme: String, landscape: Bool) -> String? {
        // Une seule des deux présente : elle sert dans les deux sens.
        (landscape ? ["paysage", "portrait"] : ["portrait", "paysage"]).map { "\(theme)-planche-\($0).jpg" }.first { url($0) != nil }
    }

    static func clear() { cache.removeAllObjects() }
}

/// Image décorative d'un thème : ne reçoit aucun toucher, invisible pour les aides à la lecture.
struct ThemeSticker: View {
    let file: String
    let width: CGFloat
    var body: some View {
        if let image = ThemeArt.image(file, width: width) {
            Image(uiImage: image).resizable().scaledToFit().frame(width: width)
                .atelierShadow(opacity: 0.22, radius: 10, y: 8, style: AppStyle())
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Composition d'un thème illustré : ce qui change d'un thème à l'autre sur l'accueil et autour des pages. Les
/// commandes et les données restent celles de l'app ; seul leur habillage est décrit ici.
struct ThemeScene: Equatable {
    /// Image posée autour des pages, mesurée sur la maquette de 1366 × 1024 points.
    struct Placed: Equatable {
        let file: String
        let x: CGFloat, y: CGFloat, width: CGFloat
        var degrees: Double = 0
    }
    /// Image du bandeau, et sa largeur (points de la maquette).
    let banner: String
    let bannerWidth: CGFloat
    let motto: String
    /// Images des cartes « Reprendre » et « Révision ».
    let resumeArt: String
    let reviewArt: String
    let reader: [Placed]
    /// Images de la colonne de droite de l'accueil, de haut en bas : autant qu'il en tient.
    let side: [Side]
    struct Side: Equatable {
        let file: String
        /// Largeur, en part de la colonne.
        let width: CGFloat
        var degrees: Double = 0
        var alignment: HorizontalAlignment = .center
    }

    /// Texte posé sur une image : encre foncée cernée de blanc, quel que soit le thème (demande du 14/12/2026).
    static let artInk = Color(hex: 0x0E2540), artHalo = Color(hex: 0xFFFFFF)

    /// Largeur à partir de laquelle l'accueil illustré tient sans gêner les commandes.
    static let minimumWidth: CGFloat = 760
    /// Colonne de droite (images, moniteur) ; 0 si la fenêtre est trop étroite.
    static func sideWidth(_ width: CGFloat) -> CGFloat { width >= 1200 ? 230 : width >= 1000 ? 190 : 0 }
    static let patternsKey = "appearance.themePatterns"
    static let readerKey = "appearance.readerDecor"
    /// Réglage « Motifs de fond », allumé d'origine.
    static var patternsOn: Bool { UserDefaults.standard.object(forKey: patternsKey) as? Bool ?? true }

    /// Décor autour des pages : thème illustré, motifs et option actifs. Une couleur de fond choisie pour la lecture passe
    /// avant : le décor ne remplace que celle d'origine.
    static func readerActive(_ settings: ReaderSettings) -> Bool {
        return Theme.current.scene != nil && settings.background == ReaderSettings().background && patternsOn
            && UserDefaults.standard.object(forKey: readerKey) as? Bool ?? true
    }

    static let koi = ThemeScene(
        banner: "koi-koi.png", bannerWidth: 500, motto: "運 · 繁栄 · 忍耐 · 強さ",
        resumeArt: "koi-poisson.png", reviewArt: "koi-iris.png",
        // La carpe de la maquette passerait sous la barre flottante du haut : l'iris, entier, prend sa place.
        reader: [Placed(file: "koi-iris.png", x: 80, y: 130, width: 200, degrees: 3),
                 Placed(file: "koi-grue50.png", x: 60, y: 400, width: 240, degrees: -4),
                 Placed(file: "koi-poisson.png", x: 1042, y: 500, width: 296),
                 Placed(file: "koi-cygne.jpg", x: 1090, y: 700, width: 200, degrees: 3)],
        side: [Side(file: "koi-grue100.png", width: 0.9, degrees: 2, alignment: .trailing),
               Side(file: "koi-chevaux.png", width: 0.82, degrees: -2, alignment: .leading),
               Side(file: "koi-cheval.png", width: 0.96, degrees: 2),
               Side(file: "koi-grue50.png", width: 0.84, degrees: -1.5, alignment: .leading),
               Side(file: "koi-cascade.png", width: 0.7, degrees: 1.5, alignment: .trailing)])
}

extension Theme {
    var scene: ThemeScene? { id == "koi" ? .koi : nil }
}

/// Décor fixe sous la page : il ne suit ni le zoom ni le défilement, et n'est jamais dessiné dans le PDF.
struct ThemeReaderDecor: View {
    let theme: Theme
    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / 1366, geo.size.height / 1024)
            ZStack(alignment: .topLeading) {
                ThemeBackdrop(theme: theme)
                ForEach(theme.scene?.reader ?? [], id: \.file) { item in
                    // Les images de droite restent accrochées au bord droit, quelle que soit la largeur.
                    let x = item.x < 683 ? item.x * scale : geo.size.width - (1366 - item.x) * scale
                    ThemeSticker(file: item.file, width: item.width * scale).rotationEffect(.degrees(item.degrees))
                        .offset(x: x, y: item.y / 1024 * geo.size.height)
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Bord dentelé d'un timbre : demi-cercles creusés à intervalles réguliers.
struct StampShape: Shape {
    var pitch: CGFloat = 9
    func path(in rect: CGRect) -> Path {
        let radius = pitch * 0.3
        var p = Path()
        p.move(to: rect.origin)
        func edge(from a: CGPoint, to b: CGPoint) {
            let length = hypot(b.x - a.x, b.y - a.y)
            let count = max(1, Int(length / pitch)), step = length / CGFloat(count)
            let u = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length), angle = Angle(radians: atan2(u.y, u.x))
            for i in 0..<count {
                let d = (CGFloat(i) + 0.5) * step
                p.addArc(center: CGPoint(x: a.x + u.x * d, y: a.y + u.y * d), radius: radius,
                         startAngle: angle + .degrees(180), endAngle: angle, clockwise: true)
            }
            p.addLine(to: b)
        }
        guard rect.width > 0, rect.height > 0 else { return p }
        edge(from: rect.origin, to: CGPoint(x: rect.maxX, y: rect.minY))
        edge(from: CGPoint(x: rect.maxX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
        edge(from: CGPoint(x: rect.maxX, y: rect.maxY), to: CGPoint(x: rect.minX, y: rect.maxY))
        edge(from: CGPoint(x: rect.minX, y: rect.maxY), to: rect.origin)
        p.closeSubpath()
        return p
    }
}
