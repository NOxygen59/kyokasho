// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest

/// Chantier des styles, S1b : l'interface ne doit plus écrire de blanc ou de noir en dur, sinon un style clair
/// afficherait du texte blanc sur fond clair. Seuls restent les usages liés à la page ou au papier (fond de page,
/// encre des notes, furigana sur la page, exports), qui ne dépendent pas du style, et les valeurs du style lui-même.
final class StyleTokensGuardTests: XCTestCase {
    /// Changer de style ou de palette doit rafraîchir l'apparence sans remplacer la racine SwiftUI. Une nouvelle
    /// identité de racine détruit les présentations en cours et ferme notamment Réglages → Thèmes.
    func testThemeSelectionKeepsPresentedSettingsOpen() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/KyokashoApp.swift").standardizedFileURL
        let source = try String(contentsOf: app, encoding: .utf8)
        XCTAssertFalse(source.contains(".id(themes.identity)") || source.contains(".id(themes.appearanceRevision)"),
                       "Ne pas remplacer la racine au changement de thème : la feuille Réglages se fermerait")
        // Revue Claude de 41e2ba5 : sans reconstruction, des vues gardent l'ancienne palette ; elle se fait à la
        // fermeture des Réglages.
        XCTAssertTrue(source.contains(".id(themes.appliedAppearance)"), "La racine doit suivre l'apparence appliquée")
        let library = try String(contentsOf: app.deletingLastPathComponent().appendingPathComponent("Library/LibraryView.swift"), encoding: .utf8)
        XCTAssertTrue(library.contains("onDismiss: { themes.settingsClosed() }"), "Appliquer l'apparence à la fermeture des Réglages")
        let themes = try String(contentsOf: app.deletingLastPathComponent().appendingPathComponent("Design/Themes.swift"), encoding: .utf8)
        XCTAssertTrue(themes.contains("func settingsClosed() {\n        if appliedChoice == choice { applyTextSizeIfIdle() } else { applyAppearance() }"), "Un thème choisi s'applique tout de suite")
    }

    /// Revue Codex de 40952cf : un calcul de furigana annulé à la fermeture ne doit pas être publié. Contrôle du source :
    /// le contrôleur dépend de PDFKit et n'a pas de test d'exécution ici.
    func testCancelledPageFuriganaIsNotPublished() throws {
        let reader = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Reader").standardizedFileURL
        let display = try String(contentsOf: reader.appendingPathComponent("ReaderController+Display.swift"), encoding: .utf8)
        XCTAssertTrue(display.contains("guard !closed, !Task.isCancelled, furiganaGeneration[source] == generation,"))
        // Enquête furigana iPad / Mac (07/11/2026) : un seul moteur par page alimente zones et furigana ; un calcul dont
        // le moteur n'est plus retenu n'est pas publié, et le texte du PDF ne remplace pas un OCR retenu.
        XCTAssertTrue(display.contains("guard !closed, selectedEngines[source] == ocr.engine else {"))
        XCTAssertTrue(display.contains("selectedEngines[source] == engine, FuriganaLayer.purgeCount == purge else { return }"))
        // #94 (PLAN-1510-001 E2) : une lecture calculée avant une purge du cache n'est jamais publiée après elle.
        // Revue Codex de d87e048 (R1, R2) : une seule adoption gardée et versionnée change le moteur retenu ; aucune
        // écriture directe de la sélection ne subsiste dans le lecteur.
        XCTAssertTrue(display.contains("guard !closed, ocrSelection.adopt(candidate.page.engine, ticket: candidate.ticket,"))
        for file in ["ReaderController.swift", "ReaderController+OCR.swift", "ReaderController+Display.swift",
                     "ReaderController+Verification.swift", "ReaderController+PageLayout.swift"] {
            let text = try String(contentsOf: reader.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.contains("selectedEngines[source] = "), file)
            XCTAssertFalse(text.contains("pinnedEngines[source] = "), file)
            // Contre-revue Codex de 51f8a2d (F2) : chaque appel à `showOCR` est la condition d'un `guard` ou d'un `if`,
            // jamais une instruction dont le refus serait ignoré (corrections manuelles, annulation comprises).
            for line in text.split(separator: "\n") where line.contains("showOCR(") && !line.contains("func showOCR") {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                XCTAssertTrue(code.hasPrefix("guard ") || code.hasPrefix("if "), "\(file) : résultat de showOCR ignoré — \(code)")
            }
        }
        // F1 : changement de moteur détecté d'après le moteur dessiné ; échec du moteur demandé → ancienne lecture retenue.
        XCTAssertTrue(display.contains("if ocrSelection.publish(ocr.engine, source: source) != nil {"))
        let ocrFile = try String(contentsOf: reader.appendingPathComponent("ReaderController+OCR.swift"), encoding: .utf8)
        // Revue DeepSeek #9 : une lecture annulée (`URLError.cancelled`, `NSUserCancelledError`) n'est pas un échec :
        // elle ne révoque plus le moteur choisi pour la page, seule une vraie erreur le fait.
        XCTAssertTrue(ocrFile.contains("if !cancelled, let intent { self.ocrSelection.revert(intent) }"))
        // F3/F4 : la correction acceptée sur un autre moteur est réévaluée tout de suite et passe avant tout choix (D7).
        let verification = try String(contentsOf: reader.appendingPathComponent("ReaderController+Verification.swift"), encoding: .utf8)
        XCTAssertTrue(verification.contains("} else if !self.closed, let candidate = await self.candidateOCR(source: source) {"))
        // Étape 2, partie 1 : les écritures d'une relecture ou d'une suggestion portent la génération des pages capturée
        // au début du travail (pas d'écriture sous un index devenu une autre page).
        XCTAssertEqual(ocrFile.components(separatedBy: "expectedGeneration: generation").count, 4, "refineOCR, rereadDoubtful et relecture avec le kit")
        XCTAssertTrue(verification.contains("try await service.store(page, documentId: documentId, pageIndex: source, expectedGeneration: generation)"))
        // Étape 2, partie 2 : cache plus ancien refusé ; file ensureOCR à jeton ; page posée annulable ; relecture lancée
        // une fois ; autre page d'une double page rafraîchie.
        XCTAssertTrue(display.contains("fromCache: candidate.fromCache) else {"))
        XCTAssertTrue(ocrFile.contains("defer { if self?.ensureGeneration == generation { self?.ensureTask = nil; self?.ensuringPage = nil } }"))
        XCTAssertTrue(ocrFile.contains("settleOCRTask?.cancel()\n        settleOCRTask = Task {"))
        XCTAssertTrue(ocrFile.contains("if linesBefore == candidate.page.lines { self.refineOCR() }"))
        let controller = try String(contentsOf: reader.appendingPathComponent("ReaderController.swift"), encoding: .utf8)
        XCTAssertTrue(controller.contains("guard source == self.focusSource else { self.reloadShownPage(source, engine: engine); return }"))
        XCTAssertTrue(display.contains("overridingPin: OCRSelectionPolicy.isCorrected(candidate.page)"))
        XCTAssertTrue(display.contains("guard retained == nil || retained == OCREngineID.pdfText, FuriganaLayer.purgeCount == purge else { return false }"))
        XCTAssertEqual(display.components(separatedBy: "FuriganaLayer.set(").count, 3, "publication de showOCR et de scheduleFurigana, pas d'autre")
        let close = try String(contentsOf: reader.appendingPathComponent("ReaderController+OCR.swift"), encoding: .utf8)
        XCTAssertTrue(close.contains("for page in furiganaGeneration.keys { furiganaGeneration[page, default: 0] += 1 }"))
    }

    /// Optimisation du lecteur : les résultats de fond regroupent leurs redessins, et une page aux mêmes données n'est
    /// pas recalculée. Contrôle du source : ces chemins passent par PDFKit.
    func testBackgroundResultsShareOneRedrawAndSkipKnownPages() throws {
        let reader = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Reader").standardizedFileURL
        let display = try String(contentsOf: reader.appendingPathComponent("ReaderController+Display.swift"), encoding: .utf8)
        XCTAssertFalse(display.contains("await self?.pdfView.redrawVisiblePages()"))
        XCTAssertTrue(display.contains("guard FuriganaLayer.signature(for: key) != signature else { return }"))
        XCTAssertTrue(display.contains("hasher.combine(frame.box.width)"), "PDF remplacé : l'empreinte doit suivre le cadre")
        let package = try String(contentsOf: reader.appendingPathComponent("../Library/DocumentPackageService.swift").standardizedFileURL, encoding: .utf8)
        XCTAssertTrue(package.contains("FuriganaLayer.clearMemory()"))
        let layer = try String(contentsOf: reader.appendingPathComponent("FuriganaLayer.swift"), encoding: .utf8)
        XCTAssertFalse(layer.contains("CTFontCreateWithName(\"HiraginoSans-W5\" as CFString, size, nil)"), "pas de police par lecture au dessin")
        // Revue Codex de 502383c : les fils de dessin ne partagent pas de ligne Core Text, réservée à un seul fil.
        XCTAssertFalse(layer.contains("CTLineDraw("))
        XCTAssertFalse(layer.contains("(line: CTLine"), "pas de ligne gardée dans la page préparée")
    }

    /// Comics : aucune porte vers l'OCR, l'IA ou le panneau d'étude. Contrôle du source : ces chemins passent par PDFKit.
    func testComicsCannotReachOCROrAI() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        for (file, guardText) in [
            ("Reader/ReaderController+OCR.swift", "func runOCR(engine: String? = nil, force: Bool = false) {\n        guard document.capabilities.textAnalysis"),
            ("Reader/ReaderController+OCR.swift", "func ensureOCR(_ pages: [Int]) {\n        guard document.capabilities.textAnalysis"),
            ("Reader/ReaderController.swift", "tapGeneration: Int? = nil) async {\n        guard document.capabilities.textAnalysis"),
            ("Reader/ReaderController+Search.swift", "guard documentOCRTask == nil, document.capabilities.textAnalysis"),
            ("Reader/ReaderScreen.swift", "private func openStudy(_ tab: StudyPanel.Tab) {\n        guard capabilities.study"),
            ("Library/DocumentScan.swift", "guard document.capabilities.study, UserDefaults"),
            ("Reader/ReaderController+Search.swift", "func search(_ query: String) {\n        guard document.capabilities.textAnalysis"),
            ("Reader/ReaderController+OCR.swift", "if document.capabilities.textAnalysis {\n            let url = fileURL\n            let total = document.pageCount\n            let documentID = document.id\n            pageTextTask"),
            ("AppModel.swift", "capabilities.pageEditing == true else { return }"),
            ("Reader/ReaderScreen.swift", "if capabilities.pageEditing {\n                // #49"),
        ] {
            let source = try String(contentsOf: app.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains(guardText), "\(file) : \(guardText)")
        }
    }

    /// PDFKit y numérote les signes autrement sur iPad que sur Mac, où tournent ces tests : seul `textBounds` est juste partout.
    func testPDFSignsAreNeverPlacedByPDFKitIndex() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
        for folder in ["App", "Packages/KyokashoKit/Sources"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                XCTAssertNil(source.range(of: #"\.character(Bounds|Index)\(at:"#, options: .regularExpression), file.lastPathComponent)
            }
        }
    }

    /// Revue Codex : un OCR lent ne doit pas rouvrir le mot d'une page quittée. Chaque fenêtre de la recherche passe le contrôle.
    func testStaleLookupNeverPresents() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Reader/ReaderController.swift").standardizedFileURL
        let source = try String(contentsOf: app, encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "func lookup(at point: CGPoint"))
        let end = try XCTUnwrap(source.range(of: "func present(text: String, rects:"))
        let body = source[start.upperBound..<end.lowerBound]
        let presents = body.components(separatedBy: "present(text:").count - 1
        XCTAssertEqual(presents, 2)
        // Chaque garde collée à sa publication : deux gardes dans la même branche ne passeraient pas.
        let guarded = try NSRegularExpression(pattern: #"guard !isStale\(\) else \{ return \}[^\n]*\n\s*present\(text:"#)
        XCTAssertEqual(guarded.numberOfMatches(in: String(body), range: NSRange(body.startIndex..., in: body)), presents)
        XCTAssertTrue(body.contains("if let ocr, !isStale() {"))
        XCTAssertTrue(body.contains("guard let ocr, !isStale() else { return }"))
    }

    /// Une analyse OvisOCR2 doit pouvoir s'arrêter depuis la liste des IA, et sa durée être annoncée.
    func testOvisAnalysisCanBeStoppedAndAnnouncesItsDuration() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        let tasks = try String(contentsOf: app.appendingPathComponent("Reader/AITaskCenter.swift"), encoding: .utf8)
        XCTAssertTrue(tasks.contains("analysis.cancel()"))
        XCTAssertTrue(tasks.contains("confirmAnalysisStop = true }"), "L'alerte doit attendre la fermeture de la bulle")
        let root = try String(contentsOf: app.appendingPathComponent("KyokashoApp.swift"), encoding: .utf8)
        XCTAssertTrue(root.contains("AnalysisDurationBanner()"))
    }

    /// Décision de NOxygen59 (14/12/2026) : un thème choisi décide de tout, aucun style ne se règle à part.
    func testThemeIsTheOnlyAppearanceChoice() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        let themes = try String(contentsOf: app.appendingPathComponent("Design/Themes.swift"), encoding: .utf8)
        for gone in ["style.id", "select(style:", "AppStyle.all", "showa"] { XCTAssertFalse(themes.contains(gone), gone) }
        let styles = try String(contentsOf: app.appendingPathComponent("Design/Styles.swift"), encoding: .utf8)
        XCTAssertTrue(styles.contains("static var current: AppStyle { Theme.current.style }"))
        let migration = try XCTUnwrap(themes.range(of: "Self.migrateStoredThemes()"))
        let read = try XCTUnwrap(themes.range(of: "string(forKey: \"theme.id\")"))
        XCTAssertLessThan(migration.lowerBound, read.lowerBound, "Remplacer les anciens thèmes avant de lire le choix")
    }

    /// Polices et symboles des thèmes : seuls des noms vérifiés pour iOS 16.0 sont admis. Ni le compilateur ni le Mac ne
    /// signalent une police ou un symbole absent de l'iPad (Riso, recette 1.6.6).
    func testThemeFontsAndSymbolsExistOnIOS16() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Design/Themes.swift").standardizedFileURL
        let source = try String(contentsOf: file, encoding: .utf8)
        func found(_ pattern: String) throws -> Set<String> {
            let regex = try NSRegularExpression(pattern: pattern)
            return Set(regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
                Range($0.range(at: 1), in: source).map { String(source[$0]) }
            })
        }
        let fonts = try found(#"\.named\("([^"]+)"\)"#)
        XCTAssertEqual(fonts, ["HoeflerText-Black", "HoeflerText-BlackItalic", "Cochin-Bold", "Futura-Bold", "Baskerville",
                               "Rockwell-Bold", "Copperplate-Bold", "AmericanTypewriter-Bold", "BodoniSvtyTwoITCTT-Bold",
                               "Didot-Italic"])
        let symbols = try found(#"case "[a-z]+": return "([^"]+)""#)
        let known: Set<String> = ["bird", "bolt.fill", "chair.lounge", "circle.circle", "circle.grid.3x3.fill",
                                      "circle.hexagongrid", "cloud", "drop", "flame", "leaf", "leaf.fill",
                                      "moon.haze", "pencil.line", "photo.artframe", "scribble.variable", "scroll",
                                      "seal", "shield", "square.grid.3x3", "sun.max", "tram", "water.waves"]
        XCTAssertFalse(symbols.isEmpty)
        XCTAssertEqual(symbols.subtracting(known), [], "Symbole à vérifier pour iOS 16.0 avant de l'ajouter ici")
    }

    /// Recette 1.6.6 (ligne 2) : Riso invisible sur l'iPad. Un contour de glyphe n'a pas de police de secours : une police
    /// absente d'iOS (HiraginoSans-W8, présente sur Mac) ne dessine rien. Polices relevées sur l'iPad par SSH le 25/11/2026.
    func testBackdropGlyphFontsExistOnIOS() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Design/ThemeBackdropJapon.swift").standardizedFileURL
        let source = try String(contentsOf: file, encoding: .utf8)
        let onIOS: Set<String> = ["HiraginoSans-W3", "HiraginoSans-W6", "HiraginoSans-W7"]
        let used = source.components(separatedBy: "glyphPath(\"").dropFirst()
            .compactMap { $0.components(separatedBy: "font: \"").dropFirst().first?.components(separatedBy: "\"").first }
        XCTAssertFalse(used.isEmpty)
        for name in used { XCTAssertTrue(onIOS.contains(name), "\(name) n'existe pas sur iOS : le fond serait vide") }
    }

    /// Fichier → nombre d'usages permis, chacun vérifié à la main le 29/10/2026.
    private let allowed: [String: Int] = [
        "Design/AppLayers.swift": 1,         // blanc sur le bouton rouge d'une action destructrice, dans tous les thèmes
        "Review/CardFace.swift": 1,          // blanc sur le sceau rouge d'une étape passée, le même dans tous les thèmes
        "Design/Styles.swift": 3,            // voile par défaut, graisse `.black` des titres larges (SwiftUI et UIKit)
        "Design/Themes.swift": 3,            // encres par défaut des palettes nuit
        "Design/ThemeBackdrop.swift": 1,     // dessin du fond « collines », propre à ce motif
        "Reader/ResourceMonitor.swift": 2,   // masque de dégradé (opacité seulement)
        "Reader/ReaderController+Display.swift": 1, // fond de page noir choisi par l'utilisateur
        "Reader/ReaderController.swift": 6,  // papier, fonds de page, astérisque dessiné sur la page
        "Reader/InkOverlay.swift": 1,        // encre par défaut sur la page
        "Reader/NoteWindow.swift": 3,        // stylo noir et texte de la note (papier)
        "Reader/FuriganaLayer.swift": 3,     // couleur des furigana sur la page
        "Reader/ReaderStatusBadge.swift": 7, // batterie et heure : blanc sur noir translucide, lisibles sur toute page
        "Settings/SettingsView.swift": 4,    // noms des fonds de page
        "Library/DocumentExport.swift": 2,   // dessin dans le PDF exporté
        "Library/LibraryView.swift": 2,      // « ! » noir des échéances de notes (PLAN-NOTIF-001, demande de NOxygen59)
    ]

    func testInterfaceUsesStyleTokensInsteadOfWhiteOrBlack() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        let pattern = try NSRegularExpression(pattern: #"\.(white|black)\b"#)
        var found: [String: Int] = [:]
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let url as URL in walk where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let count = pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            if count > 0 { found[String(url.path.dropFirst(app.path.count + 1))] = count }
        }
        XCTAssertEqual(found, allowed, "Blanc ou noir en dur dans l'interface : utiliser Atelier.onAccentInk, shadow, scrim ou contrastInk")
    }

    /// Lot 2a : les arrondis de l'interface passent par `Atelier.corner`, `radius` ou `smallRadius`, pour qu'un style
    /// puisse les changer (angles droits, formes gonflées). Seuls les dessins posés sur la page restent en dur.
    func testInterfaceCornersUseStyleTokens() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        let pattern = try NSRegularExpression(pattern: #"cornerRadius(: | = )[0-9]"#)
        var found: [String: Int] = [:]
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let url as URL in walk where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let count = pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            if count > 0 { found[String(url.path.dropFirst(app.path.count + 1))] = count }
        }
        // Sélection OCR et repères dessinés sur la page (`Path(roundedRect:)`).
        XCTAssertEqual(found, ["Reader/ReaderScreen.swift": 2], "Arrondi en dur dans l'interface : utiliser Atelier.corner(_:)")
    }

    /// Lot 2b : ombres par `atelierShadow`, matières par `Atelier.material`, bordures par `Atelier.border`.
    func testInterfaceReliefAndBordersUseStyleTokens() throws {
        XCTAssertEqual(try count(#"\.shadow\("#), [:], "Ombre en dur : utiliser atelierShadow")
        // Sur un contenu avec du texte, l'ombre franche le dédouble : passer par atelierShapeShadow.
        XCTAssertEqual(try count(#"\.atelierShadow\("#), ["Design/Atelier.swift": 3, "Design/ThemeArt.swift": 1, "Design/ThemePreview.swift": 1,
                                                              "Library/ArchHome.swift": 1, "Library/AzurHome.swift": 1, "Library/AquarelleHome.swift": 1, "Library/ChromeHome.swift": 1, "Library/CorbeauHome.swift": 1, "Library/EstampeHome.swift": 2, "Library/HerbierHome.swift": 3, "Library/VermillonHome.swift": 2, "Library/LibraryView.swift": 1, "Library/OverdriveHome.swift": 1, "Library/RoseHome.swift": 3, "Library/TokyoHome.swift": 1])
        XCTAssertEqual(try count(#"\.background\(\.[A-Za-z]+Material"#), [:], "Matière en dur : utiliser Atelier.material")
        // Fond dessiné du thème (motifs) et trait posé sur la page.
        XCTAssertEqual(try count(#"lineWidth: [0-9]"#), ["Design/ThemeBackdrop.swift": 6, "Reader/ReaderScreen.swift": 1],
                       "Bordure en dur : utiliser Atelier.border(_:)")
    }

    /// Lot 2c : le texte latin de l'interface passe par `Atelier.font` (famille du style). Restent `.system` les
    /// textes à famille voulue (`design:` chasse fixe, arrondie). P-28 E2 : l'aperçu des réglages de police OCR (sans effet) est retiré.
    func testInterfaceFontsUseStyleToken() throws {
        XCTAssertEqual(try count(#"\.system\(size: (?:(?!design:)[^)])*\)"#), [:],
                       "Police système en dur : utiliser Atelier.font(_:weight:)")
    }

    /// Recette 69 : un arrondi UIKit n'est pas limité par le système ; il doit passer par `corner(_:height:)`.
    func testUIKitCornersAreClampedToHalfHeight() throws {
        XCTAssertEqual(try count(#"layer\.cornerRadius = (?!Atelier\.corner\([^)]*height:)"#), [:],
                       "layer.cornerRadius sans limite : utiliser Atelier.corner(_:height:)")
    }

    private func count(_ regex: String) throws -> [String: Int] {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        let pattern = try NSRegularExpression(pattern: regex)
        var found: [String: Int] = [:]
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let url as URL in walk where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let n = pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
            if n > 0 { found[String(url.path.dropFirst(app.path.count + 1))] = n }
        }
        return found
    }

    /// Lot 1.5.3 (retours de NOxygen59, 07–08/11/2026). Contrôle du source : ces vues dépendent de SwiftUI/PDFKit.
    func testLot153InterfaceRequests() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App").standardizedFileURL
        func read(_ path: String) throws -> String { try String(contentsOf: app.appendingPathComponent(path), encoding: .utf8) }
        // Panneau de gauche : outils d'étude masqués en Manga ; sections Manga puis CBZ.
        let library = try read("Library/LibraryView.swift")
        // Une seule garde dans l'écran depuis la barre commune (17/12/2026) : Images vers PDF du menu Importer. Les outils
        // d'étude sont masqués par la barre, qui reçoit `reviewCount` vide en Manga.
        XCTAssertEqual(library.components(separatedBy: "if space != .manga {").count, 2)
        XCTAssertTrue(library.contains("reviewCount: space == .manga ? nil : review.counts.total"))
        XCTAssertTrue(try read("Library/HomeControls.swift").contains("study: content.reviewCount != nil"))
        XCTAssertTrue(library.contains("return LibrarySections.groupManga(loose)")) // PLAN-T5-001 E2 : hors dossier
        // Tableau de bord : coins arrondis même pour un style à angles droits.
        XCTAssertTrue(library.contains("static var dashboardRadius: CGFloat { max(Atelier.corner(26), 18) }"))
        // Zoom animé en page unique : défilement zoomable de la page touchée.
        let navigation = try read("Reader/ReaderController+Navigation.swift")
        XCTAssertTrue(navigation.contains("let pageScroll = zoomableScrollView(at: point)"))
        // Moniteur : ouverture en deux temps, contenu découpé avant le fond (ombre gardée).
        let monitor = try read("Reader/ResourceMonitor.swift")
        XCTAssertTrue(monitor.contains("insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.2))"))
        XCTAssertTrue(monitor.contains(".clipShape(StyledPanelShape(radius: embedded ? 0 : 14, kind: AppStyle.current.panelShape))\n        .modifier(MonitorBackground(embedded: embedded))"))
        // R1 : le retour à la page entière regarde aussi le zoom du défilement de la page.
        XCTAssertTrue(navigation.contains("if !pdfView.isAtFit || pageZoomed {"))
    }
}
