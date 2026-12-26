// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Réglages du lecteur. Les valeurs globales servent de défaut ; chaque document peut en
/// remplacer une partie (`ReaderSettingsOverride`).
public struct ReaderSettings: Codable, Equatable, Sendable {
    /// `auto` : une page en portrait, double page en paysage (résolu par le lecteur).
    public enum PageLayout: String, Codable, CaseIterable, Sendable { case single, double, auto }
    public enum ScrollMode: String, Codable, CaseIterable, Sendable { case paginated, continuous }
    public enum Direction: String, Codable, CaseIterable, Sendable { case leftToRight, rightToLeft }
    /// Le glissement était le choix d'origine, enregistré « slide » dans tous les réglages. Demande du 26/12/2026 (« je la veux pour
    /// tous mes lecteurs de doc ») : ce nom enregistré ouvre maintenant le papier, livres déjà réglés compris.
    public enum Transition: String, Codable, CaseIterable, Sendable { case paper = "slide", slide = "glide", none }
    public enum Background: String, Codable, CaseIterable, Sendable { case black, darkGray, gray, white, sepia }

    public var layout: PageLayout = .auto
    public var scrollMode: ScrollMode = .paginated
    public var direction: Direction = .leftToRight
    /// En double page, la première page est affichée seule (couverture).
    public var firstPageAlone: Bool = true
    /// Rognage automatique des marges blanches.
    public var autoCrop: Bool = false
    /// Coupe en deux les pages plus larges que hautes (scans de double page).
    public var splitWidePages: Bool = false
    public var background: Background = .darkGray
    public var transition: Transition = .paper
    /// Nombre de pages préparées à l'avance de chaque côté (0…10).
    public var preloadCount: Int = 2
    public var tapZonesEnabled: Bool = true
    public var invertTapZones: Bool = false
    public var doubleTapZoom: Bool = true
    public var hideBarsOnScroll: Bool = true
    /// Texte intégré au PDF utilisé quand il existe. Seul choix qui reste, propre à un livre dont ce texte est faux : plus
    /// aucun moteur ne se choisit (PLAN-KITS-OCR-001), un ancien moteur général est ignoré.
    public var usesPDFText = true

    public init() {}

    /// La page se plie sous le doigt ; en défilement continu, il n'y a pas de page à tourner.
    public var turnsLikePaper: Bool { scrollMode == .paginated && transition == .paper }

    public static let `default` = ReaderSettings()

    // Décodage tolérant : une clé absente (ancienne version) prend sa valeur par défaut.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReaderSettings.default
        layout = try c.decodeIfPresent(PageLayout.self, forKey: .layout) ?? d.layout
        scrollMode = try c.decodeIfPresent(ScrollMode.self, forKey: .scrollMode) ?? d.scrollMode
        direction = try c.decodeIfPresent(Direction.self, forKey: .direction) ?? d.direction
        firstPageAlone = try c.decodeIfPresent(Bool.self, forKey: .firstPageAlone) ?? d.firstPageAlone
        autoCrop = try c.decodeIfPresent(Bool.self, forKey: .autoCrop) ?? d.autoCrop
        splitWidePages = try c.decodeIfPresent(Bool.self, forKey: .splitWidePages) ?? d.splitWidePages
        background = try c.decodeIfPresent(Background.self, forKey: .background) ?? d.background
        transition = try c.decodeIfPresent(Transition.self, forKey: .transition) ?? d.transition
        preloadCount = min(10, max(0, try c.decodeIfPresent(Int.self, forKey: .preloadCount) ?? d.preloadCount))
        tapZonesEnabled = try c.decodeIfPresent(Bool.self, forKey: .tapZonesEnabled) ?? d.tapZonesEnabled
        invertTapZones = try c.decodeIfPresent(Bool.self, forKey: .invertTapZones) ?? d.invertTapZones
        doubleTapZoom = try c.decodeIfPresent(Bool.self, forKey: .doubleTapZoom) ?? d.doubleTapZoom
        hideBarsOnScroll = try c.decodeIfPresent(Bool.self, forKey: .hideBarsOnScroll) ?? d.hideBarsOnScroll
    }

    public func applying(_ override: ReaderSettingsOverride) -> ReaderSettings {
        var s = self
        if let v = override.layout { s.layout = v }
        if let v = override.scrollMode { s.scrollMode = v }
        if let v = override.direction { s.direction = v }
        if let v = override.firstPageAlone { s.firstPageAlone = v }
        if let v = override.autoCrop { s.autoCrop = v }
        if let v = override.splitWidePages { s.splitWidePages = v }
        if let v = override.background { s.background = v }
        if let v = override.transition { s.transition = v }
        if let v = override.preloadCount { s.preloadCount = min(10, max(0, v)) }
        if let v = override.tapZonesEnabled { s.tapZonesEnabled = v }
        if let v = override.invertTapZones { s.invertTapZones = v }
        if let v = override.doubleTapZoom { s.doubleTapZoom = v }
        if let v = override.hideBarsOnScroll { s.hideBarsOnScroll = v }
        s.usesPDFText = override.usesPDFText
        return s
    }
}

/// Réglages propres à un document : `nil` = valeur globale.
public struct ReaderSettingsOverride: Codable, Equatable, Sendable {
    public var layout: ReaderSettings.PageLayout?
    public var scrollMode: ReaderSettings.ScrollMode?
    public var direction: ReaderSettings.Direction?
    public var firstPageAlone: Bool?
    public var autoCrop: Bool?
    public var splitWidePages: Bool?
    public var background: ReaderSettings.Background?
    public var transition: ReaderSettings.Transition?
    public var preloadCount: Int?
    public var tapZonesEnabled: Bool?
    public var invertTapZones: Bool?
    public var doubleTapZoom: Bool?
    public var hideBarsOnScroll: Bool?
    /// Ancien choix de moteur, gardé pour les livres et sauvegardes existants : seul `usesPDFText` le lit.
    public var ocrEngine: OCREngineChoice?
    /// Rangé dans l'espace Manga. Dans ce JSON : il suit le document dans ses paquets, et une version plus ancienne
    /// de l'app l'ignore sans rien casser.
    public var mangaSpace: Bool?
    /// Furigana ajoutés sur la page d'un manga : masqués par défaut (`nil`), affichés seulement par choix (décision de
    /// NOxygen59 du 06/11/2026). Les lectures restent dans le panneau Texte. Sans effet hors de l'espace Manga.
    public var pageFurigana: Bool?

    public init() {}

    public var isEmpty: Bool { self == ReaderSettingsOverride() }

    /// Faux : ce livre lisait ses pages avec un moteur de scan malgré le texte du PDF, le kit prend la suite.
    public var usesPDFText: Bool {
        get { ocrEngine == nil || ocrEngine == .auto || ocrEngine == .pdfText }
        set { ocrEngine = newValue ? nil : .ndlocr }
    }

    /// Clés dont la valeur diffère de `old` ; `NSNull` : revenue au réglage général.
    func changes(from old: ReaderSettingsOverride) throws -> [String: NSObject] {
        func keys(_ value: ReaderSettingsOverride) throws -> [String: NSObject] {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: NSObject] ?? [:]
        }
        let before = try keys(old), after = try keys(self)
        return Set(before.keys).union(after.keys).reduce(into: [:]) { changes, key in
            if before[key] != after[key] { changes[key] = after[key] ?? NSNull() }
        }
    }

    /// Y a-t-il un choix de lecture à réinitialiser ? L'espace Manga est un rangement, pas un réglage.
    public var hasReaderOverrides: Bool {
        var settings = self
        settings.mangaSpace = nil
        settings.pageFurigana = nil
        return !settings.isEmpty
    }
}

extension ReaderSettingsOverride {
    /// Clé par clé : une valeur inconnue de cette version suit le réglage général, sans emporter les autres réglages du
    /// livre ni son classement Manga (revue Codex de P-28 E4). Elle reste dans le JSON, voir `LibraryDocument.patchSettings`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys) -> T? { try? container.decode(T.self, forKey: key) }
        self.init()
        layout = value(.layout)
        scrollMode = value(.scrollMode)
        direction = value(.direction)
        firstPageAlone = value(.firstPageAlone)
        autoCrop = value(.autoCrop)
        splitWidePages = value(.splitWidePages)
        background = value(.background)
        transition = value(.transition)
        preloadCount = value(.preloadCount)
        tapZonesEnabled = value(.tapZonesEnabled)
        invertTapZones = value(.invertTapZones)
        doubleTapZoom = value(.doubleTapZoom)
        hideBarsOnScroll = value(.hideBarsOnScroll)
        ocrEngine = value(.ocrEngine)
        mangaSpace = value(.mangaSpace)
        pageFurigana = value(.pageFurigana)
    }
}

/// Thème de l'interface.
public enum AppTheme: String, Codable, CaseIterable, Sendable {
    case dark, light, system
}

/// Anciens choix du moteur OCR, encore présents dans les réglages des livres (`ReaderSettingsOverride.usesPDFText`).
public enum OCREngineChoice: String, Codable, CaseIterable, Sendable {
    case auto, pdfText, vision, ndlocr, ppocr5, glmocr
}

/// Style du lecteur de texte (texte OCR d'une page), inspiré du « lecteur de texte » d'Aidoku.
/// P-28 E2 (décision de NOxygen59 du 12/12/2026) : plus aucun écran ne le règle ni ne le lit (il n'avait pas d'effet
/// sur le texte affiché). Gardé dans `AppSettings` pour relire sans perte les réglages et sauvegardes existants.
public struct TextReaderSettings: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable { case scroll, pages }
    public enum Font: String, Codable, CaseIterable, Sendable { case gothic, mincho, system }

    public var style: Style = .scroll
    public var font: Font = .gothic
    public var fontSize: Double = 22
    public var lineSpacing: Double = 0.6   // en fraction de la taille du texte
    public var horizontalMargin: Double = 48

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TextReaderSettings()
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? d.style
        font = try c.decodeIfPresent(Font.self, forKey: .font) ?? d.font
        fontSize = min(48, max(12, try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? d.fontSize))
        lineSpacing = min(2, max(0, try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? d.lineSpacing))
        horizontalMargin = min(200, max(0, try c.decodeIfPresent(Double.self, forKey: .horizontalMargin) ?? d.horizontalMargin))
    }
}

/// Réglages généraux de l'app (hors lecteur).
public struct AppSettings: Codable, Equatable, Sendable {
    public var theme: AppTheme = .dark
    /// OCR automatique de la page lue (en tâche de fond, résultat en cache).
    public var ocrAutoCurrentPage: Bool = false
    /// Affiche les zones reconnues par l'OCR sur la page (lignes et caractères).
    public var showOCRBoxes: Bool = false
    public var textReader = TextReaderSettings()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .dark
        ocrAutoCurrentPage = try c.decodeIfPresent(Bool.self, forKey: .ocrAutoCurrentPage) ?? false
        showOCRBoxes = try c.decodeIfPresent(Bool.self, forKey: .showOCRBoxes) ?? false
        textReader = try c.decodeIfPresent(TextReaderSettings.self, forKey: .textReader) ?? TextReaderSettings()
    }
}
