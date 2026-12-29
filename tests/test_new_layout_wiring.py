# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""PLAN-REFONTE-001 : garde du câblage de la présentation (seule depuis P-28 E3) ; le rendu se vérifie sur l'iPad."""

import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parents[1] / "App"


def source(path):
    return (APP / path).read_text(encoding="utf-8")


class NewLayoutWiringTests(unittest.TestCase):
    def test_new_layout_is_the_only_one_and_never_writes_saved_appearance(self):
        # P-28 E3 (décision de NOxygen59 du 12/12/2026) : plus d'interrupteur ni d'ancienne présentation.
        for path in APP.rglob("*.swift"):
            text = path.read_text(encoding="utf-8")
            for gone in ("enum NewLayout {", "NewLayout.isEnabled", "NewLayout.storageKey", "appearance.readerRefresh",
                         "Toggle(\"Nouvelle présentation\"", "compactDocumentsKey"):
                self.assertNotIn(gone, text, f"{path.name} : {gone}")
        self.assertFalse((APP / "Reader/FloatingToolbar.swift").exists())
        self.assertFalse((APP / "Library/OpenDocumentsStrip.swift").exists())
        # La présentation lit le thème ; elle ne touche jamais aux réglages enregistrés.
        for path in ("Design/NewLayout.swift", "Reader/ReaderScreen.swift"):
            text = source(path)
            for key in ('"theme.id"', '"style.id"', "paletteKey"):
                self.assertNotIn(key, text, f"{path} ne doit pas écrire {key}")

    def test_reader_has_only_the_new_chrome(self):
        reader = source("Reader/ReaderScreen.swift")
        self.assertIn("newChrome(filmstripTrailing: trailing, width: documentWidth, webAllowed: webAllowed)", reader)
        self.assertNotIn("private func chrome(", reader)
        self.assertNotIn("FloatingToolbar(", reader)

    def test_menus_are_shared_not_duplicated(self):
        reader = source("Reader/ReaderScreen.swift")
        # Chaque commande des menus n'est écrite qu'une fois, puis utilisée par la barre (définition + appel).
        for label in ('"Fond de page"', '"Pagination et réglages de ce document"', '"Créer des cartes de cette page"'):
            self.assertEqual(reader.count(label), 1, label)
        self.assertGreaterEqual(reader.count("displayMenuItems"), 2)
        self.assertGreaterEqual(reader.count("moreMenuItems"), 2)

    def test_annotation_tools_are_exclusive(self):
        reader = source("Reader/ReaderScreen.swift")
        select = reader.split("private func selectAnnotationTool(_ tool: AnnotationTool) {", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("if tool != .pencilLookup, reader.pencilLookup { reader.pencilLookup = false }", select)
        self.assertIn("if tool != .highlight, reader.ocrHighlightMode { reader.setOCRHighlightMode(false) }", select)
        self.assertIn("if tool != .draw, reader.isDrawing { reader.setDrawing(false) }", select)

    def test_bottom_bar_targets_are_large_enough(self):
        components = source("Design/NewLayout.swift")
        self.assertIn(".frame(height: large ? 56 : 48)", components)
        # Boutons icône de la nouvelle présentation (`size: N) {` : appel suivi de son action), pas les polices.
        sizes = [int(n) for n in re.findall(r"size: (\d+)\) \{", source("Reader/ReaderScreen.swift"))]
        self.assertTrue(sizes and min(sizes) >= 48, sizes)


    def test_home_has_only_the_new_layout(self):
        home = source("Library/LibraryView.swift")
        self.assertNotIn("private var sidebarContent", home)
        self.assertNotRegex(home, r"\bnewLayout\b")
        # Recette 1.6.6 : le fond dessiné du thème est aussi celui de la nouvelle présentation.
        self.assertNotIn("Atelier.canvas.ignoresSafeArea() } else { libraryBackdrop }", home)
        self.assertIn("                libraryBackdrop\n", home)
        self.assertRegex(home, r"VStack\(alignment: \.leading, spacing: Atelier\.gap\) \{\s*if !ownHeader \{ newHeader \}\n")
        # Les outils d'import passent par le menu « Importer » de l'en-tête.
        header = home.split("private var newHeader: some View {", 1)[1].split("// MARK: Accueil illustré", 1)[0]
        for action in ("showImportOptions = true", "showDrive = true", "showMerge = true", "showImagesToPDF = true"):
            self.assertIn(action, header)

    def test_illustrated_home_keeps_every_command(self):
        # Accueil illustré (14/12/2026) : il habille les commandes, il n'en retire aucune.
        home = source("Library/LibraryView.swift")
        header = home.split("private func themedHeader(", 1)[1].split("    private var resumeItems", 1)[0]
        for command in ("filter = .all", "filter = .inProgress", "filter = .drive", "libraryTools", "LocalAIEnergyCard()"):
            self.assertIn(command, header)
        # Étroit, ou motifs coupés : l'accueil habituel.
        self.assertIn("patternsEnabled && width >= ThemeScene.minimumWidth ? themes.effectiveTheme.scene : nil", home)

    def test_illustrated_home_review_of_14_12(self):
        home, themed = source("Library/LibraryView.swift"), source("Library/ThemedHome.swift")
        # Le moniteur a sa place (colonne, ligne ou colonne à lui) : jamais posé sur le contenu.
        self.assertIn("HomeSide(scene: scene, width: side, monitor: monitorVisible)", home)
        self.assertIn("!ownHeader && width >= Self.monitorWidth + 480", home)
        self.assertIn("let monitorRow = monitorVisible && !hasSide && !monitorColumn && home == nil", home)
        self.assertNotIn("main()", home)
        selection = home.split("private var selectionBar: some View {", 1)[1].split("private var selectionCount", 1)[0]
        self.assertIn("ScrollView(.horizontal", selection)
        self.assertEqual(home.count("if monitorVisible"), 0)
        # La croix ferme le moniteur : l'interrupteur des réglages suit ce qui est affiché.
        settings = source("Settings/SettingsNavigation.swift")
        self.assertIn('Toggle("Afficher le suivi des ressources", isOn: monitorOn)', settings)
        self.assertIn("get: { monitorEnabled && monitorShown }, set: { monitorEnabled = $0; monitorShown = $0 }", settings)
        # Reprise et révision se replient séparément, et le choix est gardé.
        self.assertIn("@AppStorage(ResumeRow.collapsedKey)", themed)
        self.assertIn("@AppStorage(HomeDock.reviewCollapsedKey)", themed)
        # Corbeille : nombre partout, « 10+ » au-delà, rappel une fois par lancement.
        self.assertIn("TrashReminder.badge(content.trashCount)", source("Library/HomeControls.swift"))
        self.assertIn('count > limit ? "\\(limit)+" : "\\(count)"', themed)
        self.assertIn("guard !Self.reminded else { return }", themed)
        # Trois touchers sur les images ou le titre : la planche, dans le sens de l'écran.
        self.assertIn("onTapGesture(count: 3)", themed)
        self.assertIn("ThemeArt.board(theme, landscape: landscape)", themed)
        self.assertEqual(home.count(".mockupEgg(themes.effectiveTheme.id)"), 2)
        # Fond choisi, même celui d'origine : avant le décor, pour un livre comme pour toute l'app.
        self.assertIn("document.settingsOverride.background == nil && ThemeScene.readerActive(settings)", source("Reader/ReaderController+Display.swift"))
        self.assertIn("if reader.showsThemeDecor {", source("Reader/ReaderScreen.swift"))
        self.assertIn("UserDefaults.standard.set(false, forKey: ThemeScene.readerKey)", source("Settings/SettingsView.swift"))
        # Film : une seule échéance, en images affichées (un lancement lent ne le supprime pas).
        film = source("Design/LaunchFilm.swift")
        self.assertNotIn("asyncAfter", film)
        # Le fondu (0,2 s) part à 0,7 s de film : 0,9 s en tout, et une échéance pour un film bloqué.
        self.assertIn("player.currentTime().seconds >= 0.7 || shown > 1.5 { leave() }", film)
        self.assertIn("leave(after duration: TimeInterval = 0.2)", film)
        # Film illisible ou jamais prêt : signalé, puis retiré ; aucun chemin ne laisse la vue posée.
        self.assertIn("status == .failed || (!started && shown > 0.8) {\n            fail()", film)
        failed = film.split("private func fail() {", 1)[1].split("\n    }", 1)[0]
        self.assertIn('Diagnostics.failure("film_lancement"', failed)
        self.assertTrue(failed.rstrip().endswith("leave()"))
        # Motifs éteints : pas de film ; tout contact le passe, un glissement compris ; « Nouveautés » attend sa fin.
        self.assertIn("ThemeScene.patternsOn, let url", film)
        self.assertIn("override func touchesBegan", film)
        self.assertIn("while LaunchFilm.isShowing", source("Settings/IntroViews.swift"))
        self.assertIn("clock?.invalidate()", film.split("private func close()", 1)[1])
        bar = home.split("private var compactBar: some View {", 1)[1].split("private var compactTitle", 1)[0]
        self.assertIn("ViewThatFits(in: .horizontal) { oneRow; twoRows }", source("Reader/ResourceMonitor.swift"))
        self.assertIn("compactFilter.frame(minWidth: 200, maxWidth: 260)", bar)
        self.assertEqual(themed.count("HomeDock.reviewLabel(count)"), 2)  # « 1 carte », pas « 1 cartes »
        review = source("Review/ReviewScreen.swift")
        self.assertIn("header(full: true)\n            header(full: false)", review)
        self.assertIn("kUpperCaseNumbersSelector", source("Design/Styles.swift"))
        # Accueil Soul Eater : logos empilés en portrait, le logo officiel y tombait à 110 points de large.
        sceau = source("Library/SceauHome.swift")
        self.assertIn("SceauMasthead(stacked: !hasSide)", sceau)
        self.assertIn("stacked ? AnyLayout(VStackLayout(", sceau)
        # Ouverture directe : pas de film.
        self.assertIn(".modifier(HomeLaunch())", home)
        self.assertIn("LaunchFilm.cancel()", themed)

    def test_own_layout_homes_keep_every_command(self):
        home, controls = source("Library/LibraryView.swift"), source("Library/HomeControls.swift")
        content = home.split("private var homeContent: HomeContent {", 1)[1].split("    private var resumeItems", 1)[0]
        for command in ("reviewing = .all", "showDictionary = true", "showLexicon = true", "ChatWindow.shared.notes = true",
                        "ChatWindow.shared.listing = true", "statsTapped()", "cancelStatsBurst()", "showTrash = true",
                        "showSettings = true", "showSpace($0)", "folderNaming = .create(moving: [])", "selecting.toggle()",
                        "showImportOptions = true", "showDrive = true", "showMerge = true", "showImagesToPDF = true",
                        "showFolder($0.id)", "folderMenu($0)"):
            self.assertIn(command, content)
        # Chaque mise en page pose tous les groupes de commandes, le conseil, le moniteur et les deux blocs repliables.
        # « Azur » et « Blason » partagent leurs cartes et leur dock (ArchHome).
        # « Sceau » écrit sa révision à sa façon (« cartes à collecter »).
        for files in (("ChromeHome",), ("AzurHome", "ArchHome"), ("BlasonHome", "ArchHome"), ("RoseHome",), ("OverdriveHome",),
                      ("CorbeauHome",), ("AquarelleHome",), ("TokyoHome",), ("SceauHome",),
                      ("EstampeHome",), ("HerbierHome",), ("VermillonHome",)):
            page = "".join(source(f"Library/{name}.swift") for name in files)
            label = '"cartes à collecter"' if files == ("SceauHome",) else "HomeDock.reviewLabel(count)"
            for part in ("HomeToolbar(", "HomeFolders(",
                         "LocalAIEnergyCard(", "ResourceMonitorPanel(", "showsActivities: model.openDocumentId == nil", ".mockupEgg(", "ResumeRow.collapsedKey",
                         "HomeDock.reviewCollapsedKey", "ResumeRow.remove(", label):
                self.assertIn(part, page)
        self.assertIn("patternsEnabled && width >= ThemeScene.minimumWidth ? themes.effectiveTheme.home : nil", home)
        self.assertIn("@Binding var searching: Bool", controls)  # un `@State` s'y perdait au changement de disposition
        # Le moniteur réserve sa place : posé par-dessus, il couvrait les commandes d'un dossier.
        top = source("Library/ChromeHome.swift").split("ZStack(alignment: .topTrailing) {", 1)[1].split("toolbar.padding", 1)[0]
        self.assertIn("ResourceMonitorPanel(", top)
        # L'image d'une carte déborde de son cadre : elle ne prend aucun toucher.
        self.assertIn(".allowsHitTesting(false)", source("Library/ChromeHome.swift").split("private var art: some View", 1)[1])
        for name, part in (("ArchHome", "private var sky: some View"), ("RoseHome", "private var band: some View"),
                           ("OverdriveHome", "private var stripes: some View"), ("CorbeauHome", "struct StampImage: View"),
                           ("AquarelleHome", "struct AquarelleBackdrop: View"), ("TokyoHome", "struct TokyoBackdrop: View"),
                           ("SceauHome", "private struct SceauLogo: View"), ("SceauHome", "private struct SceauSoul: View"),
                           ("EstampeHome", "struct EstampeBackdrop: View"), ("HerbierHome", "struct HerbierBackdrop: View")):
            self.assertIn(".allowsHitTesting(false)", source(f"Library/{name}.swift").split(part, 1)[1])
        # Rang des cartes à la racine et dans un dossier (relecture Codex de 19dfd5a).
        self.assertEqual(home.count("rankedCard(item.document, index: item.index, home: home, columns: columns"), 2)
        # Dock fixé en bas (« Azur », « Blason ») : caché pendant le défilement, comme celui de Koï.
        self.assertIn("if let home, home.hasDock, showsHomeCards { homeDock(home, width: width).modifier(HidesOnScroll(scroll: homeScroll)) }", home)
        # Recette 1.8.0 : le défilement ne redessine ni la page ni les cartes du bas (saccades), il les fait glisser.
        self.assertIn("@State private var homeScroll = HomeScroll()", home)
        self.assertNotIn("homeScrolled", home)
        # Replié, l'encadré se resserre (recette 1.8.0 : il gardait la hauteur de la carte).
        for name, frame in (("EstampeHome", "estampeFrame("), ("HerbierHome", "herbierBox(")):
            text = source(f"Library/{name}.swift")
            self.assertIn("maxHeight: folded ? nil : .infinity", text)
            self.assertIn("folded: resumeCollapsed)", text)
            self.assertIn("folded: reviewCollapsed)", text)
        # Listes (« Corbeau », « Aquarelle », « Tokyo », « Sceau ») : une seule colonne ; colonne fixe en paysage.
        self.assertIn("if home.isList { return GridItem(.flexible(), spacing: 0) }", home)
        self.assertIn("guard let home, !home.isList else { return 1 }", home)
        self.assertIn("if side > 0, home.sideOnRight { SceauSide(content: homeContent, top: top) }", home)
        # Relecture Codex de e94a686 : triple appui sous le moniteur, analyse visible sur les lignes, repère hors de
        # l'icône Drive, pas de place pour un dock absent.
        corbeau = source("Library/CorbeauHome.swift")
        self.assertEqual(corbeau.count('.mockupEgg("corbeau")\n'), 2)
        for egg in corbeau.split('.mockupEgg("corbeau")')[1:]:
            self.assertIn(".overlay(alignment: .top", egg.split("\n")[1])
        self.assertIn("listRow\n                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id)", home)
        self.assertIn("drive && home?.isList != true ? 46 : base", home)
        self.assertIn("selectionMark(batch.selected.contains(document.id)).modifier(DriveMarkOffset(drive: document.driveFileId != nil, base: 0))", home)
        self.assertIn('Image(systemName: "xmark").frame(width: 44, height: 44)', source("Library/HomeControls.swift"))
        # Lot 5 : « Estampe » garde sa colonne en portrait ; la page a une largeur imposée (sinon l'en-tête la poussait
        # hors de l'écran) ; la catégorie écrite dans la carte remplace la pastille.
        controls_src = source("Library/HomeControls.swift")
        self.assertLess(controls_src.index("if self == .estampe { return Estampe.side }"), controls_src.index("guard width >= 1180 else { return 0 }"))
        self.assertIn(".frame(width: width - side)", home)
        self.assertIn(".opacity(hiddenInList && home?.writesCategory == true ? 0 : 1)", home)
        # Sans images, l'app compile : le dossier des thèmes existe toujours grâce à un fichier versionné
        # (vérifié le 15/12/2026 : sans lui, Xcode refusait de copier le dossier absent).
        self.assertTrue((APP / "Themes" / "LISEZ-MOI.md").is_file())
        gitignore = (APP.parent / ".gitignore").read_text(encoding="utf-8")
        self.assertIn("/App/Themes/*\n", gitignore)
        self.assertIn("!/App/Themes/LISEZ-MOI.md\n", gitignore)
        # Estampe : le timbre de Reprendre a sa place réservée, sans couvrir le titre ni le numéro de page.
        self.assertIn(".padding(.trailing, 210)", source("Library/EstampeHome.swift"))
        for card in ("EstampeCard(", "HerbierCard(", "VermillonCard("):
            self.assertIn("AnalysisProgressLine(", home.split(card, 1)[1].split("case .", 1)[0])
        self.assertIn("if home?.isList == true {\n                Image(systemName: \"book.fill\")", home)
        self.assertIn("!(hasSide && home.dockInSide)", home)
        # Zones touchables de 44 points.
        self.assertEqual(controls.count("minHeight: 44"), 2)
        self.assertIn("width: 44, height: 44", controls)

    def test_home_sidebar_keeps_every_command(self):
        home = source("Library/LibraryView.swift")
        new = home.split("private var newSidebarContent: some View {", 1)[1].split("private func sideRow(", 1)[0]
        for part in ("brandHeader", "libraryRows", "LocalAIEnergyCard()", "showFolder(tile.folder.id)"):
            self.assertIn(part, new)

    def test_common_bar_is_placed_once_for_every_theme(self):
        # Demande de NOxygen59 (17/12/2026) : espaces, outils d'étude et commandes de l'app au même endroit partout.
        home, controls = source("Library/LibraryView.swift"), source("Library/HomeControls.swift")
        pages = {path.name: path.read_text(encoding="utf-8") for path in (APP / "Library").glob("*.swift")}
        self.assertEqual([name for name, text in pages.items() if "HomeBar(" in text], ["LibraryView.swift"])
        self.assertEqual(home.count("HomeBar("), 1)
        for block in ("HomeSpaces", "HomeTabs", "HomeSystem"):
            self.assertIn(f"private struct {block}: View", controls)  # aucun thème ne peut en poser une copie
        # Chaque commande n'a qu'une entrée : celle de la barre.
        for command in ("ChatWindow.shared.notes = true", "ChatWindow.shared.listing = true", "showTrash = true",
                        "showSettings = true", "showDictionary = true", "showLexicon = true"):
            self.assertEqual(home.count(command), 1, command)
        # La page commence sous la barre, dans les trois sortes d'accueil.
        self.assertIn("geo.safeAreaInsets.top) + HomeBar.room", home)
        self.assertEqual(home.count(".padding(Atelier.gap).padding(.top, HomeBar.room)"), 2)

    def test_resume_row_keeps_a_stable_order(self):
        row = source("Library/ResumeRow.swift")
        logic = row.split("static func documents(", 1)[1].split("\n    }\n", 1)[0]
        # Tous les onglets ouverts (fermables d'ici, revue R2 P3) et les livres en cours de l'espace, dans un seul ordre : fermer
        # un livre ne met pas le suivant sous le doigt (recette 1.8.0).
        self.assertIn("let reserved = all.filter { tabs.contains($0.id) || ($0.id == lastClosed", logic)
        self.assertIn("doc.isInMangaSpace == manga && !reserved.contains { $0.id == doc.id }", logic)
        self.assertIn("&& doc.lastPageIndex > 0 && doc.lastPageIndex < doc.pageCount - 1", logic)
        self.assertIn("return all.filter { kept.contains($0.id) }", logic)
        self.assertIn("reserved + inProgress.prefix(max(0, limit - reserved.count))", logic)
        self.assertIn("close: { remove(document) }", row)
        self.assertIn("lastClosed = document.id; model.closeTab(document.id); return", row)


    def test_narrow_windows_keep_every_bar_on_screen(self):
        # PLAN-FENETRES-001 (Split View ½ mesuré à 678 pt : chrome de -84 à 763) : variantes choisies à la largeur.
        reader = source("Reader/ReaderScreen.swift")
        self.assertIn("ReaderBarLayout.top(width: width - Atelier.gap * 2", reader)
        self.assertIn("let narrow = geo.size.width < ReaderBarLayout.narrowWindow", reader)
        # Panneau flottant au-dessus de la barre du bas, jamais plus large que la fenêtre (AV-FENETRES-001 A).
        self.assertIn("portraitPanelShown: docked == .study && !dockable && !floatsOverBars", reader)
        # Fenêtre libre large mais étroite : ancrage seulement si la colonne laisse aux barres leur plancher.
        self.assertIn("let dockable = landscape && geo.size.width >= ReaderBarLayout.studyDockMinWindow", reader)
        self.assertIn("reservedSide == .study && dockable", reader)
        self.assertIn(".onChange(of: dockable) { _ in finishDockTransition() }", reader)
        self.assertIn(".padding(.bottom, fits ? floatingPanelBottomReserve : 0)", reader)
        self.assertIn("min(panelWidth, geo.size.width - Atelier.gap * 2)", reader)
        # Navigateur à côté : seulement s'il laisse sa place au lecteur ; fermé si la fenêtre rétrécit.
        self.assertIn(".onChange(of: webAllowed) { webAllowedNow = $0; if !$0, side == .web { side = nil } }", reader)
        # Revue Codex de P-28 E3 : même règle depuis la feuille « Page vers IA » (pas d'entrée qui l'ignore).
        self.assertIn("openWeb: webAllowedNow || side == .web ? { self.sheet = nil; side = .web } : nil", reader)
        sheets = source("Reader/ReaderSheets.swift")
        self.assertIn("var openWeb: (() -> Void)?", sheets)
        self.assertRegex(sheets, r"if let openWeb \{\s*Button \{ openWeb\(\) \}")
        # Sous le seuil, repli : le site s'ouvre dans Safari (revue Codex de P-28 E3, passage 3).
        self.assertIn('Button { openURL(url) } label: { Label("Ouvrir dans Safari", systemImage: "safari") }', sheets)
        # Boutons retirés des barres : dans « … », par le relais.
        self.assertIn("menuActions.perform?(.pageToAI)", reader)
        self.assertIn("menuActions.perform?(.toggleWeb)", reader)
        tiles = source("Reader/DocumentTabsBar.swift")
        self.assertIn("let expanded = on && showsTitle && openDocuments.count < Self.pillsOnlyFrom", tiles)
        self.assertIn(".frame(minWidth: 120, maxWidth: 260, alignment: .leading)", tiles)

    def test_reader_menus_do_not_capture_the_reader(self):
        # Revue R2 Codex (P1) : les actions des menus passent par un relais retiré à la fermeture.
        reader = source("Reader/ReaderScreen.swift")
        menus = reader.split("@ViewBuilder private var displayMenuItems: some View {", 1)[1].split(
            "private func runMenuCommand", 1)[0]
        self.assertNotIn("reader.", menus.replace("reader.isCurrentPageSplit", "").replace("reader.document.firstPageIndex", ""))
        self.assertNotIn("sheet = .", menus)
        self.assertNotIn("Binding(get:", menus)
        self.assertIn("menuActions.detach()", reader)
        relay = reader.split("final class ReaderMenuActions {", 1)[1]
        self.assertIn("func detach() { perform = nil }", relay)

    def test_lookup_button_turns_the_dictionary_on(self):
        # Revue R2 Codex (P1) : couper l'annotation avant d'activer, pas après.
        reader = source("Reader/ReaderScreen.swift")
        button = reader.split("let on = !reader.lookupMode", 1)[1].split("} label:", 1)[0]
        self.assertLess(button.index("if on { stopAnnotating() }"), button.index("reader.lookupMode = on"))


    def test_old_layout_services_kept_after_its_removal(self):
        # Revue Codex de P-28 E3, décisions de NOxygen59 du 12/12 : état OCR visible sans ouvrir Texte ; page à taper
        # pendant Dessiner (barre du bas masquée) par le menu ⋯, via le relais.
        reader = source("Reader/ReaderScreen.swift")
        chrome = reader.split("private func newChrome(", 1)[1].split("GeometryReader { area in", 1)[0]
        # Rien sur la page (demande du 13/12) : moteur dans le menu ⋯, lecture et échec dans le coin de son bouton.
        self.assertNotIn("OCRStatus", chrome)
        self.assertIn(".overlay(alignment: .topTrailing) { OCRStatusBadge(state: reader.ocrState) }", reader)
        self.assertIn("readBy: reader.ocrPage.map { OCREngineID.displayName($0.engine) }", reader)
        self.assertIn('if let engine { Text("Lu par \\(engine)").menuCaption() }', reader)
        # Pendant Dessiner, la bascule des furigana de la page passe aussi dans ⋯ (revue Opus de P-28 E3).
        self.assertIn("drawingFurigana: reader.isDrawing && capabilities.textAnalysis", reader)
        # Pendant Dessiner : IA, navigateur et flèches de page passent dans ⋯ (barre du bas masquée).
        self.assertIn("let aiAndWebInMenu = barWidth < ReaderBarLayout.aiAndWebInMenuBelow || reader.isDrawing", reader)
        self.assertIn("drawingArrows: reader.isDrawing ? reader.settings.direction == .rightToLeft : nil", reader)
        self.assertIn('menuActions.perform?(.goToPage) } label: { Label("Aller à la page…"', reader)
        self.assertIn('case .goToPage: pageField = ""; goToPageShown = true', reader)
        self.assertIn('.appAlert("Aller à la page", isPresented: $goToPageShown)', reader)
        self.assertIn('Button("Aller", action: goToTypedPage)', reader)


if __name__ == "__main__":
    unittest.main()
