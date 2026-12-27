// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import OCRKit
import PDFKit
import ReaderCore
import Combine
import SwiftUI

/// Lecteur « Atelier », pensé pour l'iPad en paysage :
/// page au centre, outils à gauche (une couleur par fonction), panneau d'étude à droite,
/// pellicule des pages en bas. Tout s'efface d'un tap au centre de la page.
struct ReaderScreen: View {
    /// Pas observé : sinon tout le lecteur se redessine à chaque changement d'`AppModel`
    /// (bibliothèque, import…). Les seules valeurs utiles arrivent par `onReceive`.
    private let model: AppModel
    @State private var showOCRBoxes = false
    @EnvironmentObject private var review: ReviewModel
    @StateObject private var reader: ReaderController
    @StateObject private var lookup: LookupSession
    @State private var sheet: Sheet?
    @State private var searchCardShown = false
    @State private var side: Side? = nil
    /// Colonne de droite **réellement réservée** à la page (Issue #69). Elle suit `docked`, mais à la fermeture
    /// elle n'est libérée qu'après l'animation de sortie du panneau : la largeur de PDFKit change une seule fois,
    /// jamais à chaque image (choix du 23/10, `5efd2ca`).
    @State private var reservedSide: Side?
    /// Contenu de la colonne visible (animé) ; faux pendant la sortie et juste avant l'entrée.
    @State private var dockedPanelShown = true
    /// Annule une étape différée devenue obsolète (appuis rapides, rotation).
    @State private var dockGeneration = 0
    @State private var autoOpenedSide = false
    /// Lecteur ouvert par un changement d'onglet : pas d'animation du panneau le temps de s'installer.
    @State private var arrivingFromTab = false
    @AppStorage(StudyPanelMotion.storageKey) private var animateTransitions = true
    /// Fenêtre texte OCR à gauche (demande de NOxygen59, 08/12/2026) : la colonne, la fenêtre posée en portrait et
    /// la place laissée par les barres changent de côté ; la page garde sa largeur.
    @AppStorage(StudyPanelMotion.leftSideKey) private var panelOnLeft = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var studyTab: StudyPanel.Tab = .text
    @AppStorage(StudyPanelMode.storageKey) private var studyMode = StudyPanelMode.docked
    @AppStorage(StudyPanelMode.restoreKey) private var studyRestore = StudyPanelMode.docked
    /// Réglage général du panneau à l'ouverture du livre, rétabli à la fermeture : la position choisie dans un livre
    /// reste à ce livre (recette 1.3.2 (61), M2).
    @State private var generalPanelMode: StudyPanelMode?
    /// Choix gardé entre les sessions. L'affichage passe par `filmstripVisible` : un changement d'`@AppStorage`
    /// arrive par la notification de `UserDefaults`, hors de la transaction `withAnimation`, et la bande apparaissait
    /// sans transition (RET-049, Issue #79).
    @AppStorage("reader.filmstripShown") private var filmstripShown = true
    @State private var filmstripVisible = UserDefaults.standard.object(forKey: "reader.filmstripShown") as? Bool ?? true
    /// Vrai dès la première ouverture : la bande reste ensuite montée, masquée, pour garder la position de défilement
    /// et ne pas recréer les miniatures à chaque ouverture.
    @State private var filmstripMounted = UserDefaults.standard.object(forKey: "reader.filmstripShown") as? Bool ?? true
    @AppStorage("reader.trackpadScrollPassThrough") private var trackpadScrollPassThrough = true
    @AppStorage("pencil.lookupOption") private var pencilOption = false
    @AppStorage(PageTone.storageKey) private var pageTone = PageTone.normal
    @State private var scanCleaning = ScanSharpening.method
    @AppStorage(FuriganaLayer.storageKey) private var furigana = false
    @AppStorage(FuriganaLayer.Tint.storageKey) private var furiganaTint = FuriganaLayer.Tint.red
    @ObservedObject private var deepl = DeepLService.shared
    @AppStorage(ResourceMonitor.enabledKey) private var monitorEnabled = false
    @AppStorage(ResourceMonitor.shownKey) private var monitorShown = false
    /// Couleur du mode « Surligner l'OCR » (#23), choisie par appui long sur son bouton.
    @AppStorage("highlight.ocrColor") private var ocrHighlightColor = HighlightColor.yellow
    @State private var pageField = ""
    /// « Aller à la page… » du menu ⋯ (revue Codex de P-28 E3, décision de NOxygen59) : utilisable pendant Dessiner,
    /// quand la barre du bas et son champ de page sont masqués.
    @State private var goToPageShown = false
    @State private var loopsShown = false
    /// Largeur courante assez grande pour le navigateur à côté (`ReaderBarLayout.webPanelMinWindow`), gardée pour la
    /// feuille « Page vers IA » qui, hors de la mesure, ne doit pas ouvrir la colonne quand la fenêtre est étroite.
    @State private var webAllowedNow = true
    /// Outils d'annotation ouverts dans la nouvelle présentation (Dessiner, Surligner le texte, Le Pencil cherche).
    @Namespace private var annotationSelection
    @Namespace private var lookupSelection
    private var toolAnimation: Animation? {
        StudyPanelMotion.animation(enabled: animateTransitions, reduceMotion: reduceMotion)
    }
    private func toolTransition(from offset: CGFloat) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: offset))
    }
    private func selectionGroup(_ namespace: Namespace.ID) -> Namespace.ID? {
        animateTransitions && !reduceMotion ? namespace : nil
    }
    @State private var annotating = false
    #if os(iOS) && !targetEnvironment(macCatalyst)
    @State private var choosingLookup = false
    @AppStorage("reader.preview.tools") private var toolOrder = ReadingTool.initial
    @AppStorage("reader.preview.iconsOnly") private var iconsOnly = false
    private var visibleTools: [ReadingTool] { ReadingTool.decode(toolOrder) }
    #endif
    /// Actions des menus Affichage et « … » (voir `ReaderMenuActions`) : aucune ne capture la vue ni le lecteur.
    @State private var menuActions = ReaderMenuActions()
    @ObservedObject private var shift = ShiftKey.shared
    @Environment(\.scenePhase) private var scenePhase

    enum Sheet: String, Identifiable {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        case toolbarEditor
        #endif
        case ai, settings, bookText, pageCards, pageGrammar, documentCards, pageOrientation, lineEditor, gestureHelp, allPages
        var id: String { rawValue }
    }

    enum Side: Equatable { case study, web }
    private var capabilities: DocumentCapabilities { reader.document.capabilities }
    /// Ce que l'aide aux gestes doit décrire pour ce document, avec ses réglages du moment (rien n'est enregistré).
    private var gestureHelpContext: ReaderGestureHelp.Context {
        ReaderGestureHelp.Context(textAnalysis: capabilities.textAnalysis, annotations: capabilities.annotations,
                                  continuousScroll: reader.settings.scrollMode == .continuous,
                                  rightToLeft: reader.settings.direction == .rightToLeft,
                                  doubleTapZoom: reader.settings.doubleTapZoom)
    }
    @State private var keyboardFreeSize = CGSize.zero

    init(document: LibraryDocument, model: AppModel) {
        self.model = model
        _reader = StateObject(wrappedValue: ReaderController(document: document, model: model))
        _lookup = StateObject(wrappedValue: LookupSession(dictionary: model.dictionary))
        // Changement d'onglet (recette 1.3.2 (64), point 1) : le panneau reprend tel quel, sans animation d'arrivée.
        if let handoff = ReaderTabHandoff.shared.take() {
            _side = State(initialValue: handoff.side)
            _studyTab = State(initialValue: handoff.studyTab)
            _autoOpenedSide = State(initialValue: true)
            _arrivingFromTab = State(initialValue: true)
        }
    }

    private var chromeVisible: Bool { reader.barsVisible || reader.isDrawing }

    /// Panneau dans la colonne de droite (navigateur, ou panneau d'étude ancré) : la page lui laisse la place.
    private var docked: Side? {
        side == .study && studyMode != .docked ? nil : side
    }

    private var panelAnimation: Animation? {
        arrivingFromTab ? nil : StudyPanelMotion.animation(enabled: animateTransitions, reduceMotion: reduceMotion)
    }

    private var panelTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: panelOnLeft ? .leading : .trailing).combined(with: .opacity)
    }

    var body: some View {
        GeometryReader { geo in
            // Taille sans le clavier : le clavier virtuel en portrait réduit la hauteur, et la page passait pour un paysage
            // (panneau recréé, fenêtre de correction fermée, disposition recalculée).
            let measured = keyboardFreeSize == .zero ? geo.size : keyboardFreeSize
            let landscape = measured.width > measured.height
            // Fenêtre étroite (Split View, fenêtre libre) : le panneau d'étude flottant laisse la barre du bas entière
            // (AV-FENETRES-001). Le navigateur à côté n'est proposé que s'il laisse au lecteur sa largeur minimale.
            let narrow = geo.size.width < ReaderBarLayout.narrowWindow
            let webAllowed = geo.size.width >= ReaderBarLayout.webPanelMinWindow
            // Fenêtre libre plus large que haute mais étroite : la colonne du panneau (462 pt) ne laisserait pas aux
            // barres leur plancher ; le panneau flotte alors au-dessus des barres, comme en Split View.
            let dockable = landscape && geo.size.width >= ReaderBarLayout.studyDockMinWindow
            let floatsOverBars = narrow || (landscape && !dockable)
            let reservesSide = reservedSide == .web || (reservedSide == .study && dockable)
            let panelWidth: CGFloat = (reservedSide ?? docked) == .web ? 440 : Atelier.panelWidth
            let inset: CGFloat = reservesSide ? Atelier.gap : 0
            let documentWidth = max(1, geo.size.width - (reservesSide ? panelWidth + Atelier.gap * 3 : 0))
            let documentHeight = max(1, geo.size.height - inset * 2)
            HStack(spacing: reservesSide ? Atelier.gap : 0) {
                if reservesSide, panelOnLeft { reservedColumn(width: panelWidth, height: documentHeight) }
                ZStack {
                    PDFViewHost(view: reader.pdfView)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { if reader.showsThemeDecor { ThemeReaderDecor(theme: Theme.current) } }
                        .clipShape(RoundedRectangle(cornerRadius: docked == nil ? 0 : Atelier.radius, style: .continuous))
                        .onAppear { reader.applyTone() }
                    LookupHighlightLayer(mark: reader.lookupMark)
                    if reader.ocrHighlightMode {
                        OCRHighlightDragLayer(reader: reader, color: ocrHighlightColor)
                        OCRHighlightControls(reader: reader, handlesEscape: !searchCardShown)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            // Juste au-dessus de la barre du bas et de la bande des pages, sans les toucher.
                            .padding(.bottom, floatingPanelBottomReserve + 24)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            // Seules les commandes passent devant le chrome, pas l’aperçu du trait.
                            .zIndex(1)
                    }
                    if chromeVisible {
                        // Portrait : la bande des pages s'arrête au bord du panneau d'étude flottant (recette 1.3.2 (59), A11).
                        let trailing = FilmstripLayout.trailingInset(
                            portraitPanelShown: docked == .study && !dockable && !floatsOverBars, panelWidth: panelWidth, gap: Atelier.gap)
                        newChrome(filmstripTrailing: trailing, width: documentWidth, webAllowed: webAllowed)
                            .transition(.opacity)
                    } else {
                        ReaderStatusBadge()
                            .transition(.opacity)
                        restoreBarsButton
                            .transition(.opacity)
                    }
                    #if os(iOS) && !targetEnvironment(macCatalyst)
                    if !reader.ocrHighlightMode {
                        CardTripPill(reader: reader)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, chromeVisible ? floatingPanelBottomReserve + 24 : 24)
                    }
                    #endif
                    if let request = reader.lookupRequest {
                        GeometryReader { area in
                            let frame = PopupPlacement.frame(for: request, in: area.size)
                            LookupPopup(session: lookup, added: review.keys, onAddCard: { term in
                                review.add(term, sentence: reader.lookupContext?.sentence, source: reader.lookupSourceLabel,
                                           image: review.settings.includeImage ? reader.lookupLineJPEG() : nil,
                                           documentId: reader.document.id, page: reader.lookupContext?.source,
                                           dictionary: model.dictionary)
                            }, library: model, close: { reader.endLookup(); lookup.clear() })
                                .frame(width: frame.width, height: frame.height)
                                .onHover { reader.hoverPlace = $0 ? .card : .away }
                                .offset(x: frame.minX, y: frame.minY)
                                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
                        }
                        // Échap ferme le popup seulement si la carte de recherche n'est pas au premier plan.
                        if !searchCardShown {
                            Button("") { reader.endLookup() }
                                .keyboardShortcut(.escape, modifiers: [])
                                .opacity(0).allowsHitTesting(false)
                        }
                    }
                    // Plus de flèches sur les bords de la page (#19) : elles sont rangées de part et d'autre du champ
                    // « page », en haut à droite. ← → au clavier : `ReaderArrowKeys` ; glisser tourne aussi les pages.
                    // Construction du document en tâche de fond (gros PDF, réglages, page coupée).
                    if reader.isBuilding {
                        HStack(spacing: 10) {
                            ProgressView().tint(Atelier.Tint.read)
                            VStack(alignment: .leading, spacing: 2) {
                                // Réglage changé, page coupée : le livre est déjà affiché, message habituel.
                                switch reader.pdf == nil ? reader.preparation : .usual {
                                case .usual: Text("Préparation des pages…")
                                case .first: Text("Première préparation de ce livre…")
                                case .reloaded:
                                    Text("Ce livre se recharge…")
                                    Text("Ses pages sont préparées à nouveau. Tes notes et tes textes lus sont intacts.").font(Atelier.font(12))
                                }
                            }
                            .font(Atelier.font(14, weight: .medium))
                            .foregroundStyle(Atelier.textSecondary)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .atelierPanel(radius: 22)
                        .allowsHitTesting(false)
                    }
                    if let error = reader.loadError {
                        Text(error).padding().atelierPanel()
                    }
                }
                .frame(width: documentWidth, height: documentHeight)
                .clipped()
                .overlay(alignment: .bottomLeading) {
                    // Moniteur fixé puis pastilles IA (#47) ; plus de moniteur flottant à déplacer.
                    // Fenêtre posée à gauche en portrait : les pastilles passent à sa droite, même règle que la bande des
                    // pages (pas en fenêtre étroite, où la fenêtre flotte au-dessus des barres ; relecture GLM 2df0ffc).
                    ActivityDock(showsMonitor: false)
                        .padding(.leading, Atelier.gap + (panelOnLeft && docked == .study && !dockable && !floatsOverBars ? panelWidth + Atelier.gap : 0))
                        .padding(.bottom, chromeVisible && filmstripVisible && !reader.isDrawing ? 120 : Atelier.gap)
                }
                .animation(.easeOut(duration: 0.18), value: chromeVisible)
                if reservesSide, !panelOnLeft { reservedColumn(width: panelWidth, height: documentHeight) }
            }
            .frame(height: documentHeight)
            .padding(inset)
            // Une seule taille finale pour PDFKit : aucune interpolation du document avec les fenêtres.
            .animation(nil, value: studyMode)
            .animation(nil, value: side)
            // Portrait : une page ; paysage : double page (affichage seulement).
            .onChange(of: landscape) {
                reader.adaptLayout(portrait: !$0)
                finishDockTransition()
            }
            .onChange(of: docked) { syncDock(to: $0) }
            .onChange(of: dockable) { _ in finishDockTransition() }
            .onAppear { webAllowedNow = webAllowed }
            .onChange(of: webAllowed) { webAllowedNow = $0; if !$0, side == .web { side = nil } }
            // Chaque livre retient sa position du panneau ; le réglage général reste celui des livres sans choix.
            .onChange(of: studyMode) { mode in
                guard mode != .minimized, generalPanelMode != nil else { return }
                reader.toolModes.update(documentId: reader.document.id) { $0.panelMode = mode.rawValue }
            }
            .onAppear {
                reservedSide = docked
                reader.adaptLayout(portrait: !landscape)
                // Paysage (taille réelle de la vue, pas l'orientation de la scène) : panneau d'étude ouvert d'office.
                if dockable, !autoOpenedSide, capabilities.study { autoOpenedSide = true; side = .study }
            }
            .overlay(alignment: panelOnLeft ? .leading : .trailing) {
                // En portrait seulement, le panneau reste flottant sur la page.
                if docked == .study, !dockable {
                    let fits = floatsOverBars
                    // Fenêtre étroite : au-dessus de la barre du bas, sous celle d'Annoter, jamais plus large que la fenêtre.
                    sidePanel(.study, fixedWidth: !fits)
                        .padding(.vertical, Atelier.gap)
                        .padding(.top, fits ? floatingPanelTopReserve : 0)
                        .padding(.bottom, fits ? floatingPanelBottomReserve : 0)
                        .frame(width: fits ? min(panelWidth, geo.size.width - Atelier.gap * 2) : panelWidth, height: documentHeight)
                        .padding(panelOnLeft ? .leading : .trailing, Atelier.gap)
                        .transition(panelTransition)
                        .animation(panelAnimation, value: docked)
                }
            }
            .overlay {
                // Panneau d'étude détaché : fenêtre, plein écran ou pastille, par-dessus la page.
                ZStack {
                    if side == .study, studyMode != .docked {
                        DetachedPanel(area: geo.size) {
                            StudyPanel(reader: reader, tab: $studyTab, openSearch: { searchCardShown = true }, openLineEditor: { [sheet = $sheet] in sheet.wrappedValue = .lineEditor },
                                       openDocumentSettings: { [sheet = $sheet] in sheet.wrappedValue = .settings }, close: { self.side = nil }, fixedWidth: false)
                        }
                        .transition(.opacity)
                    }
                }
                .animation(panelAnimation, value: side)
                .animation(panelAnimation, value: studyMode)
            }
            .overlayPreferenceValue(SearchBarBounds.self) { barBounds in
                SearchCardOverlay(reader: reader, isPresented: $searchCardShown, barBounds: barBounds,
                                  trailingPanel: panelOnLeft ? 0 : reservesSide ? panelWidth + Atelier.gap * 2
                                      : FilmstripLayout.trailingInset(
                                          portraitPanelShown: docked == .study && !dockable && !floatsOverBars,
                                          panelWidth: panelWidth, gap: Atelier.gap))
            }
        }
        .background(Atelier.canvas.ignoresSafeArea())
        // ←/→ du clavier physique, prioritaires sur le focus des champs (RET-050, Issue #81).
        .background(ReaderArrowKeysHost(reader: reader).frame(width: 0, height: 0))
        .onChange(of: side) { ReaderArrowKeys.shared.webOpen = $0 == .web }
        .onChange(of: side == .study ? studyMode : nil) { DiagnosticContext.setOCRMode($0, from: reader) }
        // État du panneau confié au prochain lecteur si l'on change d'onglet (lu une seule fois par son `init`).
        .onAppear {
            ReaderTabHandoff.shared.current = { [side, studyTab] in (side, studyTab) }
            reader.setSinglePageForChat(side == .study && studyTab == .chat)
            if arrivingFromTab {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { arrivingFromTab = false }
            }
        }
        .onChange(of: side) { new in ReaderTabHandoff.shared.current = { [studyTab] in (new, studyTab) } }
        // Document rangé en Manga (ou retiré) pendant la lecture : le lecteur garde sa copie, elle suit ici
        // (contre-revue du chantier 1.5.0, P2 8).
        .onReceive(model.$documents) { documents in
            guard let current = documents.first(where: { $0.id == reader.document.id }) else { return }
            reader.syncClassification(mangaSpace: current.settingsOverride.mangaSpace)
        }
        .onChange(of: side == .study && studyTab == .chat) { reader.setSinglePageForChat($0) }
        .onChange(of: studyTab) { new in ReaderTabHandoff.shared.current = { [side] in (side, new) } }
        .onChange(of: reader.completedNoteJump) { opening in
            guard opening == model.openRequestSerial, model.openDocumentId == reader.document.id else { return }
            showStudy(.notes)
        }
        .statusBarHidden(!chromeVisible)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .onAppear {
            // Position du panneau propre à ce livre, sinon le réglage général (recette 1.3.2 (61), M2).
            generalPanelMode = studyMode
            if let raw = reader.toolModes.modes(documentId: reader.document.id).panelMode,
               let saved = StudyPanelMode(rawValue: raw), saved != .minimized, saved != studyMode {
                studyMode = saved
            }
            reader.load()
            // AV-16-01 D : contexte du relevé CPU (mode diagnostic seulement, sans effet sinon).
            DiagnosticContext.observe(reader)
            DiagnosticContext.setOCRMode(side == .study ? studyMode : nil, from: reader)
            ReaderArrowKeys.shared.webOpen = side == .web
            ReadingTimeTracker.shared.readerOpened(document: reader.document)
        }
        .onAppear { menuActions.perform = { command in runMenuCommand(command) } }
        .onChange(of: pageTone) { reader.setPageTone($0) }
        .onChange(of: furiganaTint) { reader.setFuriganaTint($0) }
        .onChange(of: scanCleaning) { reader.setScanCleaning($0) }
        // « Terminé » (ou Échap) des commandes du surligneur : Annoter se ferme aussi s'il ne reste aucun outil.
        .onChange(of: reader.ocrHighlightMode) { on in
            if !on, !reader.isDrawing, !reader.pencilLookup { annotating = false }
        }
        .onDisappear {
            reader.close()
            lookup.clear()
            menuActions.detach()
            ReadingTimeTracker.shared.readerClosed(documentId: reader.document.id)
            // Réglage général rétabli pour les autres livres ; `nil` d'abord, pour ne pas l'enregistrer dans celui-ci.
            if let general = generalPanelMode {
                generalPanelMode = nil
                if studyMode != general { studyMode = general }
            }
        }
        // Temps de lecture active (accueil) : pause en arrière-plan ou iPad verrouillé (RET-037, #52).
        .onChange(of: scenePhase) { ReadingTimeTracker.shared.scenePhaseChanged($0) }
        .task { await deepl.refreshUsage() }
        .onChange(of: reader.lookupRequest) { request in
            if let request {
                lookup.isPointerOnWord = { [weak reader] in reader?.pointerOnWord ?? false }
                lookup.start(request.text, hover: request.hover)
            } else { lookup.clear() }
        }
        .onChange(of: lookup.presenting) { reader.lookupHeld = $0 }
        .onChange(of: lookup.held) { reader.hoverHeld = $0 }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // Livre déjà affiché : aller à la page de la carte. Un livre qui s'ouvre part déjà d'elle (`ReaderTabsHost`).
        .onReceive(CardTrip.shared.$trip.dropFirst()) { trip in
            // `@Published` prévient avant d'écrire : attendre que le trajet soit posé pour ne rien enregistrer.
            guard let trip, trip.documentId == reader.document.id else { return }
            DispatchQueue.main.async { if CardTrip.shared.trip == trip { reader.go(toSource: trip.page) } }
        }
        #endif
        .onChange(of: lookup.match) { if let match = $0 { reader.setLookupMatchLength(match.length) } }
        .onChange(of: shift.pressed) { pressed in
            // Maj relâchée pendant l'attente ou la recherche : la fiche ne s'ouvre pas après coup.
            if !pressed, !reader.hoverLookup { reader.hoverTask?.cancel() }
            // Bulle ouverte au survol avec Maj seule : relâcher Maj la ferme, comme dans le panneau Texte (RET-021, #24).
            if !pressed, !lookup.held, !lookup.presenting, HoverLookupMode.closesOnShiftRelease(toggleOn: reader.hoverLookup,
                                                             openedByShiftOnly: reader.lookupOpenedByShiftOnly,
                                                             bubbleOpen: reader.lookupRequest != nil) {
                reader.endLookup()
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: reader.lookupRequest)
        .onReceive(model.$readerDefaults.removeDuplicates().dropFirst()) { defaults in
            reader.update(settings: defaults.applying(reader.document.settingsOverride))
        }
        .onReceive(model.$appSettings.map(\.showOCRBoxes).removeDuplicates()) { showOCRBoxes = $0 }
        .onChange(of: trackpadScrollPassThrough) { enabled in
            for swipe in [reader.swipeLeft, reader.swipeRight] {
                swipe?.allowedTouchTypes = enabled
                    ? [NSNumber(value: UITouch.TouchType.direct.rawValue)]
                    : [NSNumber(value: UITouch.TouchType.direct.rawValue),
                       NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            }
        }
        .background {
            GeometryReader { Color.clear.preference(key: KeyboardFreeSizeKey.self, value: $0.size) }
                .ignoresSafeArea(.keyboard)
        }
        .onPreferenceChange(KeyboardFreeSizeKey.self) { keyboardFreeSize = $0 }
        .overlay {
            GeometryReader { geo in
                if loopsShown { OvisLoopsWindow(document: reader.document, area: geo.size) { loopsShown = false } }
            }
        }
        .alert("Aller à la page", isPresented: $goToPageShown) {
            TextField(reader.document.pageLabel(reader.currentSourcePage), text: $pageField)
                .keyboardType(.numbersAndPunctuation)
            Button("Aller", action: goToTypedPage)
            Button("Annuler", role: .cancel) { pageField = "" }
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .ai: AIPageSheet(reader: reader, openWeb: webAllowedNow || side == .web ? { self.sheet = nil; side = .web } : nil)
                #if os(iOS) && !targetEnvironment(macCatalyst)
                case .toolbarEditor:
                    ReadingToolbarEditor(value: toolOrder, iconsOnly: iconsOnly) { order, icons in
                        toolOrder = order
                        iconsOnly = icons
                        choosingLookup = false
                    }
                #endif
                case .settings: DocumentSettingsSheet(reader: reader)
                case .bookText:
                    // Le lecteur garde sa copie du document : le moteur passe par lui, jamais par la base à côté.
                    DocumentAnalysisSheet(document: reader.document, setEngine: { await reader.setBookEngine($0) })
                case .lineEditor: OCRLineEditor(reader: reader)
                case .gestureHelp: ReaderGestureHelpSheet(context: gestureHelpContext, close: { self.sheet = nil })
                case .pageCards: PageCardsView(reader: reader)
                case .pageGrammar: GrammarPageSheet(reader: reader)
                case .allPages:
                    PageGridSheet(document: reader.document, current: reader.currentSourcePage,
                                  canDelete: capabilities.pageEditing, close: { self.sheet = nil }) { [weak reader] source in
                        reader?.go(toSource: source)
                    } deletePages: { [model, documentId = reader.document.id, page = reader.focusSource] in
                        model.requestPageEdit(documentId: documentId, page: page)
                    }
                // PLAN-CARTES-001, E1 : sans export ici (l'export se fait depuis l'accueil, livre fermé).
                case .documentCards: DocumentCardsView(document: reader.document)
                case .pageOrientation:
                    PageOrientationView(document: reader.document, selectedPage: reader.currentSourcePage,
                                        rotations: reader.pageRotations) {
                        try await reader.applyPageRotations($0, rereading: $1)
                    }
                }
            }
            .environmentObject(model).environmentObject(model.dictionary).environmentObject(model.review)
            .preferredColorScheme(Theme.current.colorScheme)
            .atelierSheet()
        }
        .confirmationDialog("Surlignage", isPresented: Binding(get: { reader.tappedHighlight != nil },
                                                               set: { if !$0 { reader.tappedHighlight = nil } })) {
            Button("Copier le texte") { UIPasteboard.general.string = reader.tappedHighlight?.text }
            Button("Supprimer le surlignage", role: .destructive) {
                if let h = reader.tappedHighlight { reader.deleteHighlight(h) }
            }
        } message: {
            Text(reader.tappedHighlight?.text ?? "")
        }
    }

    // MARK: Chrome flottant

    /// Toute petite flèche, toujours là quand les barres sont cachées : un chemin de retour qui ne dépend d'aucun geste
    /// sur la page (recette iPad 1.4.7). Discrète à l'œil, mais assez grande au doigt ; le reste de l'écran reste à PDFKit.
    private var restoreBarsButton: some View {
        Button { reader.barsVisible = true } label: {
            Image(systemName: "chevron.down").font(Atelier.font(11, weight: .bold))
                .frame(width: 24, height: 24)
                .foregroundStyle(Atelier.textPrimary.opacity(0.75))
                .background(Atelier.surfaceHigh.opacity(0.65), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Afficher les barres")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    /// Ouvre ou ferme la bande des pages avec l'animation des fenêtres (mêmes réglages que la fenêtre OCR :
    /// « Animer les changements de fenêtre », « Réduire les animations »), puis garde le choix. La bande est en
    /// surimpression : le PDF n'est pas redimensionné, seule la pastille des tâches IA suit. Un appui pendant
    /// l'animation la reprend depuis l'état courant.
    private func setFilmstrip(_ shown: Bool) {
        withAnimation(StudyPanelMotion.animation(enabled: animateTransitions, reduceMotion: reduceMotion)) {
            if shown { filmstripMounted = true }
            filmstripVisible = shown
        }
        filmstripShown = shown
    }

    /// Panneau d'étude : le bouton le rouvre s'il est réduit en pastille, sinon l'ouvre ou le ferme.
    private func toggleStudyPanel() {
        if studyMode == .minimized {
            studyMode = studyRestore == .minimized ? .docked : studyRestore
            side = .study
        } else {
            side = side == .study ? nil : .study
        }
    }

    /// Menu Affichage (pour tous les livres) : fond de page, couleur des furigana, nettoyage, zones OCR.
    @ViewBuilder private var displayMenuItems: some View {
                    // Liaisons seules ; le lecteur suit par `.onChange` (voir `ReaderMenuActions`).
                    Picker(selection: $pageTone) {
                        ForEach(PageTone.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    } label: {
                        Label("Fond de page", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.menu)
                    if capabilities.textAnalysis {
                        Picker(selection: $furiganaTint) {
                            ForEach(FuriganaLayer.Tint.allCases) { Text($0.title).tag($0) }
                        } label: {
                            Label("Couleur des furigana", systemImage: "paintpalette")
                        }
                        .pickerStyle(.menu)
                        Picker(selection: $scanCleaning) {
                            ForEach(ScanSharpening.Method.allCases) {
                                Text($0.title).tag($0)
                            }
                        } label: {
                            Label("Nettoyage des scans", systemImage: "wand.and.stars")
                        }
                        .pickerStyle(.menu)
                        Button { [menuActions] in menuActions.perform?(.toggleOCRBoxes) } label: {
                            Label(showOCRBoxes ? String(localized: "Masquer les zones OCR") : String(localized: "Montrer les zones OCR"),
                                  systemImage: "rectangle.dashed")
                        }
                    }
    }

    /// Menu « … » : cette page, ce livre, notes, moniteur, DeepL, aide. En fenêtre étroite, il reçoit aussi
    /// les boutons retirés des barres (PLAN-FENETRES-001, DEC-02 et DEC-03) : mêmes libellés, mêmes commandes.
    /// `drawingArrows` : pendant Dessiner (flèches de la barre du bas masquées), sens de lecture droite → gauche ou non ;
    /// `nil` hors dessin. Calculé par l'appelant : les menus ne lisent pas le lecteur.
    /// `drawingFurigana` : pendant Dessiner, furigana de la page affichés ou non (bascule de la barre du bas masquée) ;
    /// `nil` hors dessin ou sans analyse de texte (revue Opus de P-28 E3).
    /// `readBy` : nom du moteur qui a lu la page, s'il y en a un.
    @ViewBuilder private func moreMenuItems(searchAndBookmark: Bool = false, aiAndWeb: Bool = false, webAllowed: Bool = true,
                                            drawingArrows rightToLeft: Bool? = nil, drawingFurigana: Bool? = nil,
                                            readBy engine: String? = nil, hoverActive: Bool, hasText: Bool, webOpen: Bool) -> some View {
                if let engine { Text("Lu par \(engine)") }
                Button { [menuActions] in menuActions.perform?(.goToPage) } label: { Label("Aller à la page…", systemImage: "number") }
                if let rightToLeft {
                    // Même règle que `runMenuCommand(.pageArrow)` : avance quand (droite → gauche) == flèche gauche.
                    Button { [menuActions] in menuActions.perform?(.pageArrow(left: rightToLeft)) } label: {
                        Label("Page suivante", systemImage: "arrow.forward")
                    }
                    Button { [menuActions] in menuActions.perform?(.pageArrow(left: !rightToLeft)) } label: {
                        Label("Page précédente", systemImage: "arrow.backward")
                    }
                }
                if let drawingFurigana {
                    Button { [menuActions] in menuActions.perform?(.furigana) } label: {
                        Label(drawingFurigana ? "Masquer les furigana de la page" : "Afficher les furigana de la page",
                              systemImage: "character.ja")
                    }
                }
                if searchAndBookmark {
                    if capabilities.textAnalysis {
                        Button { [menuActions] in menuActions.perform?(.openSearch) } label: { Label("Rechercher", systemImage: "magnifyingglass") }
                    }
                    Button { [menuActions] in menuActions.perform?(.bookmark) } label: {
                        Label("Signet", systemImage: "bookmark")
                    }
                }
                #if os(iOS) && !targetEnvironment(macCatalyst)
                Button { [menuActions] in menuActions.perform?(.toolbarEditor) } label: {
                    Label("Personnaliser la barre", systemImage: "slider.horizontal.3")
                }
                if capabilities.textAnalysis && !visibleTools.contains(.furigana) && drawingFurigana == nil {
                    Button { [menuActions] in menuActions.perform?(.furigana) } label: { Label("Furigana", systemImage: "character.ja") }
                }
                if capabilities.annotations {
                    if !visibleTools.contains(.read) {
                        Button { [menuActions] in menuActions.perform?(.read) } label: { Label("Lire", systemImage: "hand.point.up.left") }
                    }
                    if !visibleTools.contains(.dictionary) && rightToLeft == nil {
                        Button { [menuActions] in menuActions.perform?(.chooseLookup) } label: { Label("Dictionnaire", systemImage: "character.book.closed.ja") }
                    }
                    if !visibleTools.contains(.annotate) {
                        Button { [menuActions] in menuActions.perform?(.annotate) } label: { Label("Annoter", systemImage: "pencil.tip") }
                    }
                    if aiAndWeb || !visibleTools.contains(.ai) {
                        Button { [menuActions] in menuActions.perform?(.pageToAI) } label: { Label("Page vers IA", systemImage: "sparkles") }
                    }
                    if webOpen || webAllowed {
                        Button { [menuActions] in menuActions.perform?(.toggleWeb) } label: {
                            Label(webOpen ? "Fermer le navigateur" : "Navigateur à côté", systemImage: "globe")
                        }
                    }
                    Button { [menuActions] in menuActions.perform?(.hover) } label: {
                        Label("Dictionnaire au survol (curseur)", systemImage: hoverActive ? "checkmark" : "cursorarrow.rays")
                    }
                    .disabled(!hasText && !hoverActive)
                }
                if searchAndBookmark || capabilities.annotations { Divider() }
                #else
                if aiAndWeb && capabilities.annotations {
                    Button { [menuActions] in menuActions.perform?(.pageToAI) } label: { Label("Page vers IA", systemImage: "sparkles") }
                    if webOpen || webAllowed {
                        Button { [menuActions] in menuActions.perform?(.toggleWeb) } label: { Label("Navigateur à côté", systemImage: "globe") }
                    }
                }
                if searchAndBookmark || (aiAndWeb && capabilities.annotations) { Divider() }
                #endif
                if capabilities.pageEditing {
                    Menu {
                        Button { [menuActions] in menuActions.perform?(.pageCards) } label: {
                            Label("Créer des cartes de cette page", systemImage: "rectangle.stack.badge.plus")
                        }
                        Button { [menuActions] in menuActions.perform?(.pageGrammar) } label: {
                            Label("Grammaire de la page", systemImage: "puzzlepiece")
                        }
                        Button { [menuActions] in menuActions.perform?(.toggleSplit) } label: {
                            Label(reader.isCurrentPageSplit ? String(localized: "Ne plus couper la page") : String(localized: "Couper la page en deux"),
                                  systemImage: "rectangle.split.2x1")
                        }
                        Button { [menuActions] in menuActions.perform?(.firstPageHere) } label: {
                            Label("Cette page est la page 1", systemImage: "1.circle")
                        }
                        if reader.document.firstPageIndex != 0 {
                            Button { [menuActions] in menuActions.perform?(.firstPageReset) } label: {
                                Label("Numéros du PDF (page 1 = début)", systemImage: "arrow.uturn.backward")
                            }
                        }
                    } label: {
                        Label("Cette page", systemImage: "doc")
                    }
                }
                // P-28 E4 : ce qui porte sur tout le livre, séparé de la page affichée. Un CBZ n'a que ses réglages.
                if capabilities.study || capabilities.pageEditing {
                    Menu {
                        if capabilities.study {
                            Button { [menuActions] in menuActions.perform?(.bookText) } label: {
                                Label("Texte du livre", systemImage: "doc.text.magnifyingglass")
                            }
                            Button { [menuActions] in menuActions.perform?(.bookLoops) } label: {
                                Label("Pages en boucle", systemImage: "repeat")
                            }
                        }
                        if capabilities.pageEditing {
                            Button { [menuActions] in menuActions.perform?(.documentCards) } label: {
                                Label("Cartes de ce document", systemImage: "rectangle.stack")
                            }
                            Button { [menuActions] in menuActions.perform?(.pageOrientation) } label: {
                                Label("Orientation des pages…", systemImage: "rotate.right")
                            }
                        }
                        documentSettingsItem
                    } label: {
                        Label("Ce livre", systemImage: "book.closed")
                    }
                }
                if capabilities.study && capabilities.textAnalysis {
                    Button { [menuActions] in menuActions.perform?(.textTab) } label: { Label("Texte de la page", systemImage: "character.ja") }
                    Button { [menuActions] in menuActions.perform?(.vocabTab) } label: { Label("Dictionnaire", systemImage: "character.book.closed.ja") }
                }
                if capabilities.annotations {
                    Button { [menuActions] in menuActions.perform?(.notes) } label: { Label("Notes de la page", systemImage: "text.bubble") }
                    Button { [menuActions] in menuActions.perform?(.newNote) } label: { Label("Nouvelle note flottante", systemImage: "note.text.badge.plus") }
                }
                if monitorEnabled {
                    Toggle(isOn: $monitorShown) { Label("Moniteur de ressources", systemImage: "gauge.medium") }
                }
                if deepl.hasKey {
                    // Information seulement (mise à jour à l'ouverture du livre et après chaque traduction).
                    Button { Task { await DeepLService.shared.refreshUsage() } } label: {
                        Label(deepl.usageText.map { String(localized: "DeepL : \($0)") } ?? String(localized: "DeepL : quota inconnu (toucher pour actualiser)"),
                              systemImage: "character.bubble")
                    }
                }
                Divider()
                // Aide aux gestes (FEAT-AIDE) : dans le menu, pour ne rien ajouter à une barre déjà pleine en portrait.
                Button { [menuActions] in menuActions.perform?(.gestureHelp) } label: {
                    Label("Aide : gestes de lecture", systemImage: "questionmark.circle")
                }
                if !capabilities.study && !capabilities.pageEditing { documentSettingsItem }
    }

    private var documentSettingsItem: some View {
        Button { [menuActions] in menuActions.perform?(.settings) } label: {
            Label("Pagination et réglages de ce document", systemImage: "slider.horizontal.3")
        }
    }

    /// Exécute une commande des menus partagés (appelée par le relais tant que le lecteur est affiché).
    private func runMenuCommand(_ command: ReaderMenuActions.Command) {
        switch command {
        case .pageCards: sheet = .pageCards
        case .pageGrammar: sheet = .pageGrammar
        case .documentCards: sheet = .documentCards
        case .pageOrientation: sheet = .pageOrientation
        case .toggleSplit: reader.toggleSplitCurrentPage()
        case .firstPageHere: reader.setFirstPage(reader.currentSourcePage)
        case .firstPageReset: reader.setFirstPage(0)
        case .notes: openStudy(.notes)
        case .newNote: reader.newNote()
        case .gestureHelp: sheet = .gestureHelp
        case .settings: sheet = .settings
        case .bookText: sheet = .bookText
        case .bookLoops: loopsShown = true
        case .toggleOCRBoxes: reader.setShowOCRBoxes(!showOCRBoxes)
        case .textTab: openStudy(.text)
        case .vocabTab: openStudy(.vocab)
        #if os(iOS) && !targetEnvironment(macCatalyst)
        case .toolbarEditor: sheet = .toolbarEditor
        case .chooseLookup: choosingLookup = true
        case .lookupPencil:
            let enable = !reader.pencilLookup
            stopAnnotating()
            reader.endLookup()
            if enable {
                // Le lecteur ne rétablit ce mode que si son bouton Pencil est disponible.
                pencilOption = true
                reader.pencilLookup = true
            }
        #endif
        case .read: stopAnnotating()
        case .annotate: annotationToolsShown ? stopAnnotating() : startAnnotating()
        case .lookup:
            // Couper d'abord les outils d'annotation (qui coupent aussi le dictionnaire), puis basculer.
            let on = !reader.lookupMode
            if on { stopAnnotating() }
            reader.lookupMode = on
            if !on { reader.endLookup() }
        case .hover:
            reader.hoverLookup.toggle()
            if !reader.hoverLookup { reader.endLookup() }
        case .furigana:
            if reader.document.isInMangaSpace {
                reader.setFurigana(!reader.pageFuriganaOn)
            } else {
                furigana.toggle()
                reader.setFurigana(furigana)
            }
        case .pageArrow(let left):
            reader.keepBarsForPageChange()
            (reader.settings.direction == .rightToLeft) == left ? reader.next() : reader.previous()
        case .openSearch: searchCardShown = true
        case .bookmark: reader.toggleBookmark()
        case .goToPage: pageField = ""; goToPageShown = true
        case .study: toggleStudyPanel()
        case .drawTool: selectAnnotationTool(.draw)
        case .highlightTool: selectAnnotationTool(.highlight)
        case .pencilTool: selectAnnotationTool(.pencilLookup)
        case .pageToAI: sheet = .ai
        case .toggleWeb: side = side == .web ? nil : .web
        }
    }

    // MARK: Barres du lecteur (PLAN-REFONTE-001, E1 ; seule présentation depuis P-28 E3)

    /// Barre du haut (bibliothèque, onglets, actions, Étudier) et grande barre du bas (Lire, Annoter, 辞, ふりがな,
    /// pages, IA, navigateur).
    private func newChrome(filmstripTrailing: CGFloat, width: CGFloat, webAllowed: Bool) -> some View {
        // Largeur offerte aux barres : la variante (libellés ou icônes) est choisie d'après elle, sans `ViewThatFits`.
        let barWidth = width - filmstripTrailing - Atelier.gap * 2
        // Barre du haut : onglets, titre et capsule d'après la largeur (PLAN-FENETRES-001, DEC-01 et DEC-02).
        let top = ReaderBarLayout.top(width: width - Atelier.gap * 2, openTabs: model.tabs.ids.count,
                                      pillsOnlyFrom: DocumentTileBar.pillsOnlyFrom)
        // Pendant Dessiner, la barre du bas est masquée : « Page vers IA » et le navigateur passent dans ⋯ (revue Codex).
        let aiAndWebInMenu = barWidth < ReaderBarLayout.aiAndWebInMenuBelow || reader.isDrawing
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: top.slim ? 6 : 10) {
                NewLayoutRoundButton(icon: "books.vertical", label: String(localized: "Bibliothèque")) { model.openDocumentId = nil }
                    .modifier(TopBarReach(reader: reader, name: "bibliotheque"))
                DocumentTileBar(current: reader.document.id, currentPageLabel: reader.document.pageLabel(reader.currentSourcePage),
                                visible: top.visibleTabs, showsTitle: top.currentTitle, showsNewTab: top.newTabButton)
                    .modifier(TopBarReach(reader: reader, name: "onglets"))
                Spacer(minLength: top.slim ? 0 : 8)
                if reader.hasSelection {
                    HighlightMenu { reader.highlightSelection(color: $0) }
                        .transition(.scale.combined(with: .opacity))
                }
                // Relecture finale Codex : repli quand la place manque (Split View, navigateur à côté) — « Étudier »
                // en icône, puis capsule défilante ; rien n'est rogné.
                // « Étudier » en icône quand le panneau ou le navigateur est ouvert, ou si la place manque.
                newActionsCapsule(compact: side != nil || barWidth < Self.wideTopBar, slim: top.slim,
                                  aiAndWebInMenu: aiAndWebInMenu, webAllowed: webAllowed).fixedSize()
                .modifier(TopBarReach(reader: reader, name: "outils"))
                // Le moniteur prolonge la capsule sans pousser le reste ; avec la barre d'Annoter, sa hauteur compte,
                // sinon il la recouvrait (retour de NOxygen59, 14/12/2026).
                .frame(height: annotationToolsShown && capabilities.annotations ? nil : 56, alignment: .top)
                .zIndex(1)
            }
            .padding(.horizontal, Atelier.gap)
            .padding(.top, 8)
            .anchorPreference(key: SearchBarBounds.self, value: .bounds) { $0 }
            .zIndex(1)
            // Sous la barre du haut, jamais en bas : la palette d'outils d'iOS s'y pose et recouvrait « Terminé ».
            VStack(spacing: 0) {
                if annotationToolsShown && capabilities.annotations {
                    annotationBar(width: barWidth)
                        .padding(.top, 8)
                        .padding(.horizontal, Atelier.gap)
                        .padding(panelOnLeft ? .leading : .trailing, filmstripTrailing)
                        .transition(toolTransition(from: -12))
                }
            }
            .animation(toolAnimation, value: annotationToolsShown)
            GeometryReader { area in
                ZStack(alignment: .topLeading) {
                    if let note = reader.openNote {
                        NoteWindow(reader: reader, note: note, area: area.size)
                    }
                    if reader.placingAnchorFor != nil {
                        HStack(spacing: 10) {
                            Text("Touche le mot de la page où ancrer la note").font(Atelier.font(14, weight: .semibold))
                            Button("Annuler") { reader.placingAnchorFor = nil }.fontWeight(.bold)
                                .buttonStyle(.bordered).tint(Atelier.onAccentInk)
                        }
                        .foregroundStyle(Atelier.onAccentInk.opacity(0.85))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Atelier.Tint.annotate, in: Capsule())
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
            .padding(Atelier.gap)
            VStack(spacing: 10) {
                if filmstripMounted && !reader.isDrawing {
                    PageFilmstrip(reader: reader) { filmstripCommands }
                        .offset(y: filmstripVisible || reduceMotion ? 0 : 24)
                        .opacity(filmstripVisible ? 1 : 0)
                        .allowsHitTesting(filmstripVisible)
                        .accessibilityHidden(!filmstripVisible)
                        .frame(height: filmstripVisible ? nil : 0)
                        .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 24)))
                }
                // Pendant le dessin, la palette d'outils d'iOS occupe le bas.
                if !reader.isDrawing {
                    bottomBar(width: barWidth, aiAndWebInMenu: aiAndWebInMenu, webAllowed: webAllowed)
                        .background {
                            GeometryReader { bar in
                                let frame = bar.frame(in: .global)
                                Color.clear.onAppear { reader.bottomBarFrame = frame }
                                    .onChange(of: frame) { reader.bottomBarFrame = $0 }
                            }
                        }
                        .transition(toolTransition(from: 12))
                }
            }
            .padding(.horizontal, Atelier.gap)
            .padding(.bottom, 12)
            .padding(panelOnLeft ? .leading : .trailing, filmstripTrailing)
            .animation(panelAnimation, value: filmstripTrailing)
            .animation(toolAnimation, value: reader.isDrawing)
            .animation(toolAnimation, value: annotationToolsShown)
        }
    }

    /// Commandes fixes de la bande des pages, à côté des vignettes (posées dessus, elles cachaient les deux premières).
    private var filmstripCommands: some View {
        VStack(spacing: 0) {
            // Maquette E0 : toutes les pages en grille, dans le lecteur.
            Button { sheet = .allPages } label: {
                Image(systemName: "square.grid.3x3").font(Atelier.font(13, weight: .bold))
                    .frame(width: 34, height: 34).foregroundStyle(NewLayoutInk.accent)
                    .background(Atelier.surfaceHigh, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Voir toutes les pages")
            if capabilities.pageEditing {
                // #49 : supprimer des pages ferme le lecteur, puis ouvre « Pages du document » sur la page.
                Button { model.requestPageEdit(documentId: reader.document.id, page: reader.focusSource) } label: {
                    Image(systemName: "trash").font(Atelier.font(13, weight: .bold))
                        .frame(width: 34, height: 34).foregroundStyle(Atelier.Tint.japanese)
                        .background(Atelier.surfaceHigh, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Supprimer des pages")
            }
        }
        .padding(.leading, 6)
    }

    /// Capsule du haut : Rechercher, Signet, Affichage (Aa), « … », puis Étudier ; le moniteur la prolonge vers le bas.
    private func newActionsCapsule(compact: Bool, slim: Bool, aiAndWebInMenu: Bool, webAllowed: Bool) -> some View {
        // Contenu des menus construit hors des fermetures `Menu { }`, gardées en vie par iOS 16 : seuls les relais et
        // liaisons y restent (recette 1.6.4, point 13).
        let display = displayMenuItems, more = moreMenuItems(searchAndBookmark: slim, aiAndWeb: aiAndWebInMenu, webAllowed: webAllowed,
                                                           drawingArrows: reader.isDrawing ? reader.settings.direction == .rightToLeft : nil,
                                                           drawingFurigana: reader.isDrawing && capabilities.textAnalysis
                                                               ? (reader.document.isInMangaSpace ? reader.pageFuriganaOn : furigana) : nil,
                                                           readBy: reader.ocrPage.map { OCREngineID.displayName($0.engine) },
                                                           hoverActive: reader.hoverLookup, hasText: reader.pageHasText, webOpen: side == .web)
        let moreLabel: String
        switch reader.ocrState {
        case .running: moreLabel = String(localized: "Plus, lecture en cours")
        case .failed: moreLabel = String(localized: "Plus, échec de la lecture")
        case .idle: moreLabel = String(localized: "Plus")
        }
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                if capabilities.textAnalysis && !slim {
                    NewLayoutIconButton(icon: "magnifyingglass", label: String(localized: "Rechercher")) { [menuActions] in menuActions.perform?(.openSearch) }
                }
                if !slim {
                    NewLayoutIconButton(icon: reader.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark",
                                        label: String(localized: "Signet"), active: reader.isCurrentPageBookmarked,
                                        tint: Atelier.Tint.annotate) { [menuActions] in menuActions.perform?(.bookmark) }
                }
                Menu { display } label: {
                    Text(verbatim: "Aa").font(Atelier.font(17, weight: .semibold))
                        .frame(width: 48, height: 48).foregroundStyle(Atelier.textPrimary)
                }
                .accessibilityLabel("Affichage")
                Menu { more } label: {
                    Image(systemName: "ellipsis").font(Atelier.font(17, weight: .semibold))
                        .frame(width: 48, height: 48).foregroundStyle(Atelier.textPrimary)
                }
                .overlay(alignment: .topTrailing) { OCRStatusBadge(state: reader.ocrState) }
                .accessibilityLabel(moreLabel)
                if capabilities.study {
                    Rectangle().fill(Atelier.hairline).frame(width: 1, height: 26).padding(.horizontal, 4)
                    NewLayoutPillButton(icon: "sidebar.trailing", title: String(localized: "Étudier"),
                                        active: side == .study, compact: compact) { [menuActions] in menuActions.perform?(.study) }
                }
            }
            if monitorEnabled && monitorShown {
                Rectangle().fill(Atelier.hairline).frame(height: 1).padding(.horizontal, 10)
                    .transition(.opacity)
                ResourceMonitorPanel(expandsDown: true, fillsWidth: true, embedded: true, showsActivities: true, activitiesHeight: 84,
                                     fixedActivitiesHeight: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(4)
        .newLayoutBar(radius: 28)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.9),
                   value: monitorEnabled && monitorShown)
    }

    /// Grande barre du bas : cibles de 56 pt, libellés visibles.
    /// Grande barre du bas. Seuls les outils de gauche ont plusieurs versions (libellés retirés si la place manque :
    /// panneau ouvert, navigateur à côté, Split View) ; le compteur de pages et la droite n'existent qu'en un exemplaire.
    /// Version choisie d'après la largeur (voir `bottomBarWidths`), jamais par `ViewThatFits`.
    private func bottomBar(width: CGFloat, aiAndWebInMenu: Bool, webAllowed: Bool) -> some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let tools = visibleTools.filter { tool in
            switch tool {
            case .furigana: return capabilities.textAnalysis
            case .ai: return capabilities.annotations && !aiAndWebInMenu
            case .web: return capabilities.annotations && !aiAndWebInMenu && (webAllowed || side == .web)
            default: return capabilities.annotations
            }
        }
        return HStack(spacing: 8) {
            if !choosingLookup || width >= 940 {
                HStack(spacing: 2) {
                    newPageArrow(left: true)
                    pageCounter
                    newPageArrow(left: false)
                }
                .fixedSize()
                .padding(6)
                .newLayoutBar(radius: 34)
            }
            if choosingLookup {
                lookupSelector(width: width)
                    .padding(6)
                    .newLayoutBar(radius: 34)
                    .transition(toolTransition(from: 10))
            } else if !tools.isEmpty {
                if width < 720 || (tools.count > 5 && width < 820) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        readingActions(tools, compact: true).fixedSize()
                    }
                    .padding(6)
                    .newLayoutBar(radius: 34)
                    .transition(toolTransition(from: -10))
                } else {
                    readingActions(tools, compact: iconsOnly || width < (tools.contains(.web) ? 1200 : 1070))
                        .fixedSize()
                        .padding(6)
                        .newLayoutBar(radius: 34)
                        .transition(toolTransition(from: -10))
                }
            }
        }
        .animation(toolAnimation, value: choosingLookup)
        #else
        HStack(spacing: 6) {
            if width >= Self.bottomBarWidths.full {
                bottomTools(compact: false).fixedSize()
            } else if width >= Self.bottomBarWidths.annotate {
                // Recette 1.6.4 (point 5) : « Annoter » garde son nom tant que la place le permet.
                bottomTools(compact: true, annotateLabel: true).fixedSize()
            } else if width >= Self.bottomBarWidths.compact {
                bottomTools(compact: true).fixedSize()
            } else {
                // Dernier repli (navigateur à côté sur un écran étroit) : les outils défilent, rien n'est coupé.
                ScrollView(.horizontal, showsIndicators: false) { bottomTools(compact: true).fixedSize() }
            }
            bottomTail(aiAndWebInMenu: aiAndWebInMenu, webAllowed: webAllowed).fixedSize()
        }
        .padding(6)
        .newLayoutBar(radius: 34)
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    // Même emplacement et même hauteur que les outils de lecture, y compris avec le panneau d’étude.
    private func lookupSelector(width: CGFloat) -> some View {
        HStack(spacing: 4) {
            if width < 600 {
                ScrollView(.horizontal, showsIndicators: false) {
                    lookupChoices.fixedSize()
                }
            } else {
                lookupChoices.fixedSize()
            }
            NewLayoutIconButton(icon: "checkmark", label: "Terminé", size: 56) {
                choosingLookup = false
            }
        }
    }

    private var lookupChoices: some View {
        HStack(spacing: 4) {
            NewLayoutPillButton(icon: "hand.tap", title: "Doigt", active: reader.lookupMode, large: true,
                                selectionGroup: selectionGroup(lookupSelection)) {
                [menuActions] in menuActions.perform?(.lookup)
            }
            NewLayoutPillButton(icon: "applepencil", title: "Apple Pencil", active: reader.pencilLookup, large: true,
                                selectionGroup: selectionGroup(lookupSelection)) {
                [menuActions] in menuActions.perform?(.lookupPencil)
            }
            Rectangle().fill(Atelier.hairline).frame(width: 1, height: 30)
            NewLayoutPillButton(icon: "cursorarrow.rays", title: "Survol", active: reader.hoverLookup, large: true) {
                [menuActions] in menuActions.perform?(.hover)
            }
            .disabled(!reader.pageHasText && !reader.hoverLookup)
            .accessibilityHint("Active ou désactive la recherche au survol du curseur, indépendamment du doigt et du Pencil.")
        }
        .animation(toolAnimation, value: reader.lookupMode)
        .animation(toolAnimation, value: reader.pencilLookup)
        .animation(toolAnimation, value: reader.hoverLookup)
    }

    private func readingActions(_ tools: [ReadingTool], compact: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(tools, id: \.self) { tool in
                switch tool {
                case .read:
                    NewLayoutPillButton(icon: tool.icon, title: tool.title,
                                        active: !annotationToolsShown && !reader.lookupMode && !reader.pencilLookup,
                                        large: true, compact: compact) { [menuActions] in menuActions.perform?(.read) }
                case .dictionary:
                    NewLayoutPillButton(icon: reader.pencilLookup ? "applepencil" : nil,
                                        title: compact ? "辞" : "辞  Dictionnaire  ⌃",
                                        active: reader.lookupMode || reader.pencilLookup, large: true, accessibility: tool.title) {
                        [menuActions] in menuActions.perform?(.chooseLookup)
                    }
                    .accessibilityHint("Choisir le doigt, l’Apple Pencil ou le survol.")
                case .furigana:
                    let enabled = reader.document.isInMangaSpace ? reader.pageFuriganaOn : furigana
                    NewLayoutPillButton(icon: nil, title: compact ? "ふ" : "ふ  Furigana",
                                        active: enabled, large: true,
                                        accessibility: enabled ? "Masquer les furigana de la page" : "Afficher les furigana de la page") {
                        [menuActions] in menuActions.perform?(.furigana)
                    }
                case .annotate:
                    NewLayoutPillButton(icon: tool.icon, title: tool.title, active: annotationToolsShown,
                                        large: true, compact: compact) { [menuActions] in menuActions.perform?(.annotate) }
                case .ai:
                    if tools.first != .ai { Rectangle().fill(Atelier.hairline).frame(width: 1, height: 30) }
                    NewLayoutPillButton(icon: tool.icon, title: "IA", large: true, accessibility: tool.title,
                                        compact: compact, selectable: false) { [menuActions] in menuActions.perform?(.pageToAI) }
                case .web:
                    NewLayoutPillButton(icon: tool.icon, title: "Navigateur", active: side == .web,
                                        large: true, accessibility: tool.title, compact: compact) {
                        [menuActions] in menuActions.perform?(.toggleWeb)
                    }
                }
            }
        }
    }
    #endif

    /// Seuils de largeur des barres (pt), pris avec de la marge sur leur taille réelle. Recette 1.6.4 (point 13,
    /// bissection sur l'iPad, paquets 119-122) : `ViewThatFits` gardait en vie les lecteurs fermés dès que la version
    /// large ne tenait pas (panneau ouvert) ; sans lui, 7 lecteurs sur 7 libérés. Le choix se fait donc à la largeur.
    static let bottomBarWidths = (full: CGFloat(960), annotate: CGFloat(860), compact: CGFloat(780))
    static let wideTopBar: CGFloat = 1100
    /// Hauteur laissée sous le panneau d'étude flottant en fenêtre étroite : barre du bas (56 + 2 × 6) et sa marge
    /// basse (12), plus la bande des pages (96 + 10) quand elle est affichée ; rien quand les barres sont masquées. À tenir
    /// à jour avec `.padding(6)` des barres, `VStack(spacing: 10)` et `.frame(height: 96)` de `PageFilmstrip`.
    private var floatingPanelBottomReserve: CGFloat {
        guard chromeVisible else { return 0 }
        let filmstrip: CGFloat = filmstripMounted && filmstripVisible && !reader.isDrawing ? 106 : 0
        return (reader.isDrawing ? 0 : 80) + filmstrip
    }
    /// Même panneau : place laissée en haut pour la barre d'Annoter ouverte (« Terminé » reste visible), soit la barre du
    /// haut (8 + 56) puis celle d'Annoter (8 + 60).
    private var floatingPanelTopReserve: CGFloat {
        chromeVisible && annotationToolsShown && capabilities.annotations ? 132 : 0
    }
    static let wideAnnotationBar: CGFloat = 820
    static let compactAnnotationBar: CGFloat = 420

    /// Outils de gauche de la barre du bas : page précédente, Lire, Annoter, 辞, survol, ふりがな.
    private func bottomTools(compact: Bool, annotateLabel: Bool = false) -> some View {
        HStack(spacing: 6) {
            newPageArrow(left: true)
            if capabilities.annotations {
                NewLayoutPillButton(icon: "hand.point.up.left", title: String(localized: "Lire"),
                                    active: !annotationToolsShown && !reader.lookupMode, large: true, compact: compact) { [menuActions] in menuActions.perform?(.read) }
                NewLayoutPillButton(icon: "pencil.tip", title: String(localized: "Annoter"), active: annotationToolsShown,
                                    large: true, compact: compact && !annotateLabel) { [menuActions] in menuActions.perform?(.annotate) }
                Button { [menuActions] in menuActions.perform?(.lookup) } label: {
                    Text("辞").font(.custom("HiraMinProN-W6", size: 22))
                        .frame(width: 56, height: 56)
                        .foregroundStyle(reader.lookupMode ? Atelier.onAccentInk : Atelier.textPrimary)
                        .background(reader.lookupMode ? Atelier.Tint.cloud : Color.clear, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Dictionnaire au toucher")
                .accessibilityAddTraits(reader.lookupMode ? .isSelected : [])
                // Survol au curseur : visible dès que la page a du texte, comme dans l'ancienne barre d'outils. Sa place
                // reste réservée sinon : la largeur de la barre ne change plus en tournant la page, donc le choix des
                // libellés non plus (recette 1.6.4, point 5 : « Annoter » apparaissait une demi-seconde puis disparaissait).
                NewLayoutIconButton(icon: "cursorarrow.rays", label: String(localized: "Dictionnaire au survol (curseur)"),
                                    active: reader.hoverLookup, size: 56) { [menuActions] in menuActions.perform?(.hover) }
                .opacity(reader.pageHasText ? 1 : 0)
                .disabled(!reader.pageHasText)
                .accessibilityHidden(!reader.pageHasText)
            }
            if capabilities.textAnalysis {
                let pageFurigana = reader.document.isInMangaSpace ? reader.pageFuriganaOn : furigana
                NewLayoutPillButton(icon: nil, title: compact ? "ふ" : "ふりがな", active: pageFurigana, large: true,
                                    accessibility: pageFurigana ? String(localized: "Masquer les furigana de la page")
                                                                : String(localized: "Afficher les furigana de la page")) { [menuActions] in menuActions.perform?(.furigana) }
            }
        }
    }

    /// Droite de la barre du bas, en un seul exemplaire : compteur de pages, page suivante, IA, navigateur.
    /// Barre étroite : IA et navigateur passent dans « … » (DEC-03) ; navigateur absent s'il ne laisse pas de place.
    private func bottomTail(aiAndWebInMenu: Bool, webAllowed: Bool) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(Atelier.hairline).frame(width: 1, height: 30).padding(.horizontal, 2)
            pageCounter
            newPageArrow(left: false)
            if capabilities.annotations && !aiAndWebInMenu {
                Rectangle().fill(Atelier.hairline).frame(width: 1, height: 30).padding(.horizontal, 2)
                NewLayoutIconButton(icon: "sparkles", label: String(localized: "Page vers IA"), tint: Atelier.Tint.ai, size: 56) {
                    [menuActions] in menuActions.perform?(.pageToAI)
                }
                if side == .web || webAllowed {
                    NewLayoutIconButton(icon: "globe", label: String(localized: "Navigateur à côté"), active: side == .web,
                                        tint: Atelier.Tint.ai, size: 56) { [menuActions] in menuActions.perform?(.toggleWeb) }
                }
            }
        }
    }

    /// Bouton des vignettes (aperçu de toutes les pages) et champ « page » : même saisie que l'ancienne capsule.
    private var pageCounter: some View {
        HStack(spacing: 6) {
            NewLayoutIconButton(icon: "square.grid.3x2", label: String(localized: "Aperçu des pages"),
                                active: filmstripVisible, size: 48) { setFilmstrip(!filmstripVisible) }
            TextField(reader.document.pageLabel(reader.currentSourcePage), text: $pageField)
                .font(Atelier.font(16, weight: .semibold).monospacedDigit())
                .multilineTextAlignment(.center)
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.go)
                .onSubmit(goToTypedPage)
                .frame(width: 56)
                .padding(.vertical, 8)
                .background(Atelier.surfaceHigh, in: Capsule())
                .accessibilityLabel("Aller à la page")
            Text(verbatim: "/ \(reader.document.pageLabel(reader.document.pageCount - 1))")
                .font(Atelier.font(15, weight: .semibold).monospacedDigit())
                .foregroundStyle(Atelier.textSecondary)
                .padding(.trailing, 6)
        }
    }

    /// Outils d'Annoter : un seul actif à la fois (dessiner, surligner le texte, Pencil-dictionnaire), puis Terminé.
    /// Relecture finale Codex : « Terminé » reste toujours visible ; les outils passent en icônes, puis défilent, quand
    /// la place manque (Split View étroite, navigateur à côté).
    private func annotationBar(width: CGFloat) -> some View {
        HStack(spacing: 6) {
            if width >= Self.wideAnnotationBar {
                annotationTools(compact: false)
            } else if width >= Self.compactAnnotationBar {
                annotationTools(compact: true)
            } else {
                ScrollView(.horizontal, showsIndicators: false) { annotationTools(compact: true) }
            }
            Rectangle().fill(Atelier.hairline).frame(width: 1, height: 26).padding(.horizontal, 2)
            NewLayoutPillButton(icon: nil, title: String(localized: "Terminé"), active: true, selectable: false) { stopAnnotating() }
                .fixedSize()
        }
        .padding(6)
        .newLayoutBar(radius: 28)
    }

    private func annotationTools(compact: Bool) -> some View {
        HStack(spacing: 6) {
            NewLayoutPillButton(icon: "pencil.tip", title: String(localized: "Dessiner"), active: reader.isDrawing,
                                compact: compact, selectionGroup: selectionGroup(annotationSelection)) { [menuActions] in menuActions.perform?(.drawTool) }
            NewLayoutPillButton(icon: "highlighter", title: String(localized: "Surligner le texte"),
                                active: reader.ocrHighlightMode, compact: compact, selectionGroup: selectionGroup(annotationSelection)) { [menuActions] in menuActions.perform?(.highlightTool) }
                .contextMenu {
                    Picker("Couleur", selection: $ocrHighlightColor) {
                        ForEach(HighlightColor.allCases, id: \.self) { Text(Self.colorName($0)).tag($0) }
                    }
                }
            // Pencil → dictionnaire : seulement si l'option est activée dans les réglages.
            if pencilOption {
                NewLayoutPillButton(icon: "applepencil", title: String(localized: "Le Pencil cherche"),
                                    active: reader.pencilLookup, compact: compact, selectionGroup: selectionGroup(annotationSelection)) { [menuActions] in menuActions.perform?(.pencilTool) }
            }
        }
        .fixedSize()
        .animation(toolAnimation, value: reader.isDrawing)
        .animation(toolAnimation, value: reader.ocrHighlightMode)
        .animation(toolAnimation, value: reader.pencilLookup)
    }

    private enum AnnotationTool { case draw, highlight, pencilLookup }

    /// Barre d'annotation visible dès qu'un outil est actif, même lancé ailleurs (dessin rétabli après une
    /// reconstruction du document) : sans elle, le bas resterait vide pendant le dessin, sans « Terminé ».
    private var annotationToolsShown: Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        annotating || reader.isDrawing || reader.ocrHighlightMode
        #else
        annotating || reader.isDrawing || reader.ocrHighlightMode || reader.pencilLookup
        #endif
    }

    /// Un seul outil à la fois : en choisir un coupe les deux autres (comme l'ancienne barre d'outils).
    private func selectAnnotationTool(_ tool: AnnotationTool) {
        if tool != .pencilLookup, reader.pencilLookup { reader.pencilLookup = false }
        if tool != .highlight, reader.ocrHighlightMode { reader.setOCRHighlightMode(false) }
        if tool != .draw, reader.isDrawing { reader.setDrawing(false) }
        switch tool {
        case .draw: if !reader.isDrawing { reader.setDrawing(true) }
        case .highlight: if !reader.ocrHighlightMode { reader.setOCRHighlightMode(true) }
        case .pencilLookup: reader.pencilLookup = true
        }
    }

    private func startAnnotating() {
        if reader.lookupMode { reader.lookupMode = false; reader.endLookup() }
        annotating = true
        selectAnnotationTool(.draw)
    }

    private func stopAnnotating() {
        if reader.isDrawing { reader.setDrawing(false) }
        if reader.ocrHighlightMode { reader.setOCRHighlightMode(false) }
        if reader.pencilLookup {
            reader.pencilLookup = false
            #if os(iOS) && !targetEnvironment(macCatalyst)
            reader.endLookup()
            #endif
        }
        if reader.lookupMode { reader.lookupMode = false; reader.endLookup() }
        annotating = false
    }

    /// Flèche de la grande barre ; même sens de lecture que `runMenuCommand(.pageArrow)`.
    private func newPageArrow(left: Bool) -> some View {
        let forward = (reader.settings.direction == .rightToLeft) == left
        return NewLayoutIconButton(icon: left ? "chevron.left" : "chevron.right",
                                   label: forward ? String(localized: "Page suivante") : String(localized: "Page précédente"),
                                   filled: true, size: 56, reach: 16) { [menuActions] in menuActions.perform?(.pageArrow(left: left)) }
    }

    static func colorName(_ color: HighlightColor) -> String {
        switch color {
        case .yellow: return String(localized: "Jaune")
        case .green: return String(localized: "Vert")
        case .blue: return String(localized: "Bleu")
        case .pink: return String(localized: "Rose")
        case .orange: return String(localized: "Orange")
        }
    }

    /// Champ « page » : numéro imprimé (ou chiffre romain des pages d'avant).
    private func goToTypedPage() {
        let typed = pageField.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        pageField = ""
        guard !typed.isEmpty else { return }
        reader.keepBarsForPageChange()
        let doc = reader.document
        if let index = (0..<doc.pageCount).first(where: { doc.pageLabel($0) == typed }) {
            reader.go(toSource: index)
        } else if let n = Int(typed) {
            reader.go(toSource: doc.sourceIndex(forPrintedPage: n))
        }
    }

    private func openStudy(_ tab: StudyPanel.Tab) {
        guard capabilities.study else { return } // Lecture visuelle : ni panneau de texte, ni étude.
        if side == .study && studyTab == tab {
            side = nil
        } else {
            showStudy(tab)
        }
        if tab == .text, reader.ocrPage == nil, reader.ocrState != .running { reader.runOCR() }
    }

    /// Un saut impose l'onglet sans basculer le panneau s'il est déjà ouvert.
    private func showStudy(_ tab: StudyPanel.Tab) {
        guard capabilities.study else { return }
        studyTab = tab
        side = .study
        // Panneau réduit : l'ouvrir sur un onglet le rouvre comme avant.
        if studyMode == .minimized { studyMode = studyRestore == .minimized ? .docked : studyRestore }
    }

    // MARK: Colonne de droite animée (Issue #69)

    /// Ouverture : la colonne est réservée d'abord (un seul relayout de PDFKit), puis le panneau glisse et apparaît.
    /// Fermeture : le panneau glisse et s'efface dans sa colonne, puis la colonne est libérée en une fois.
    /// iOS 16 n'a pas `withAnimation(_:completion:)` : la libération attend la durée de l'animation.
    private func syncDock(to new: Side?) {
        dockGeneration &+= 1
        let generation = dockGeneration
        guard let animation = panelAnimation else {
            setReserved(new)
            dockedPanelShown = true
            return
        }
        if let new {
            if reservedSide == new {
                // Réouverture pendant une sortie : la colonne n'a pas bougé.
                withAnimation(animation) { dockedPanelShown = true }
            } else if reservedSide != nil {
                // Navigateur ↔ panneau d'étude : remplacement immédiat.
                setReserved(new)
                dockedPanelShown = true
            } else {
                dockedPanelShown = false
                setReserved(new)
                DispatchQueue.main.async {
                    guard generation == dockGeneration else { return }
                    withAnimation(animation) { dockedPanelShown = true }
                }
            }
        } else {
            guard reservedSide != nil else { return }
            withAnimation(animation) { dockedPanelShown = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + StudyPanelMotion.duration(reduceMotion: reduceMotion)) {
                guard generation == dockGeneration else { return }
                finishDockTransition()
            }
        }
    }

    /// Termine tout de suite une transition en cours (fin d'animation, rotation).
    private func finishDockTransition() {
        dockGeneration &+= 1
        setReserved(docked)
        dockedPanelShown = true
    }

    /// Change la colonne réservée sans animation : la largeur de PDFKit passe directement à sa valeur finale.
    private func setReserved(_ side: Side?) {
        guard reservedSide != side else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { reservedSide = side }
        Diagnostics.log("Colonne \(panelOnLeft ? "de gauche" : "de droite") : \(side.map { "\($0)" } ?? "libérée") (relayout PDFKit)", "panneau")
    }

    /// Le panneau possède réellement sa colonne : PDFKit ne peut pas le recouvrir lors d'une navigation par la
    /// pellicule ou d'un changement de mise en page. À gauche ou à droite de la page selon le réglage.
    @ViewBuilder
    private func reservedColumn(width: CGFloat, height: CGFloat) -> some View {
        if let reservedSide {
            sidePanel(reservedSide).frame(width: width, height: height)
                // Seul le contenu s'anime ; la colonne garde sa largeur pendant l'animation, depuis le bord extérieur.
                .offset(x: dockedPanelShown || reduceMotion ? 0 : width * (panelOnLeft ? -0.35 : 0.35))
                .opacity(dockedPanelShown ? 1 : 0)
                .allowsHitTesting(dockedPanelShown)
        }
    }

    @ViewBuilder
    private func sidePanel(_ side: Side, fixedWidth: Bool = true) -> some View {
        switch side {
        case .study:
            StudyPanel(reader: reader, tab: $studyTab, openSearch: { searchCardShown = true }, openLineEditor: { [sheet = $sheet] in sheet.wrappedValue = .lineEditor },
                       openDocumentSettings: { [sheet = $sheet] in sheet.wrappedValue = .settings }, close: { self.side = nil }, fixedWidth: fixedWidth)
        case .web:
            WebPanel(onClose: { self.side = nil })
                .frame(width: 440)
                .clipShape(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous))
                .atelierPanel()
        }
    }
}

// MARK: - Pellicule des pages

/// Bande de miniatures (comme une planche contact) : touche pour aller à la page.
struct PageFilmstrip<Commands: View>: View {
    @ObservedObject var reader: ReaderController
    /// Boutons fixes à gauche des vignettes ; ils ne défilent pas et n'en cachent aucune.
    @ViewBuilder var commands: Commands

    var body: some View {
        // Pages réellement à l'écran : une en page simple, la planche en double page (recette 1.3.2 (59), A2).
        let visible = FilmstripLayout.highlightedPages(current: reader.currentSourcePage, shown: reader.shownSources,
                                                       isDouble: reader.settings.layout == .double)
        HStack(spacing: 0) {
            commands
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(0..<reader.document.pageCount, id: \.self) { page in
                            FilmstripCell(thumbnails: reader.model.thumbnails, documentId: reader.document.id, fileURL: reader.fileURL, page: page,
                                          label: reader.document.pageLabel(page),
                                          visible: visible.contains(page))
                                .id(page)
                                .onTapGesture { reader.go(toSource: page) }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .environment(\.layoutDirection, reader.settings.direction == .rightToLeft ? .rightToLeft : .leftToRight)
                .onAppear { proxy.scrollTo(reader.currentSourcePage, anchor: .center) }
                .onChange(of: reader.currentSourcePage) { page in
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(page, anchor: .center) }
                }
            }
        }
        .frame(height: 96)
        .atelierPanel(radius: 20)
    }
}

struct FilmstripCell: View {
    let thumbnails: ThumbnailCache
    let documentId: String
    let fileURL: URL
    let page: Int
    let label: String
    let visible: Bool
    @State private var image: UIImage?

    /// Repère des pages à l'écran : bleu vif fixe, lisible sur tous les thèmes, là où la teinte « lecture »
    /// (pastel, jaune pâle selon le thème) se voyait mal sur les miniatures (recette 1.3.2 (59), A2).
    static let visibleMark = Color(hex: 0x0A84FF)

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: Atelier.corner(5)).fill(Atelier.surfaceHigh)
                if let image { Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Atelier.corner(4))) }
            }
            .frame(width: 46, height: 62)
            .overlay(RoundedRectangle(cornerRadius: Atelier.corner(5)).strokeBorder(visible ? Self.visibleMark : .clear, lineWidth: Atelier.border(3)))
            Text(label).font(.system(size: 10, weight: visible ? .bold : .semibold, design: .monospaced))
                .foregroundStyle(visible ? Self.visibleMark : Atelier.textTertiary)
        }
        .onAppear(perform: load)
    }

    private func load() {
        if let cached = thumbnails.cached(documentId: documentId, page: page, width: 120) {
            image = cached
        } else {
            thumbnails.thumbnail(documentId: documentId, fileURL: fileURL, page: page, width: 120) { image = $0 }
        }
    }
}

struct PDFViewHost: UIViewRepresentable {
    let view: ReaderPDFView
    func makeUIView(context: Context) -> ReaderPDFContainer { ReaderPDFContainer(pdfView: view) }
    func updateUIView(_ uiView: ReaderPDFContainer, context: Context) {}
}

/// Conteneur sans taille intrinsèque de PDF : il respecte la place réservée par SwiftUI.
/// La vue PDF est conservée et son point de lecture est capturé AVANT de changer ses dimensions.
final class ReaderPDFContainer: UIView {
    let pdfView: ReaderPDFView
    private var transitionSnapshot: UIView?

    init(pdfView: ReaderPDFView) {
        self.pdfView = pdfView
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(pdfView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non pris en charge") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, pdfView.frame != bounds else { return }
        transitionSnapshot?.removeFromSuperview()
        transitionSnapshot = nil
        let enabled = UserDefaults.standard.object(forKey: StudyPanelMotion.storageKey) as? Bool ?? true
        let oldSize = pdfView.bounds.size
        // Feuilles de papier devant : la photo montrerait par-dessus elles la page qu'on vient de quitter.
        let snapshot = enabled && !pdfView.isUnderPaper && window != nil && pdfView.document != nil && oldSize.width > 0 && oldSize.height > 0
            ? pdfView.snapshotView(afterScreenUpdates: false) : nil
        pdfView.resizeViewport(to: bounds)
        guard let snapshot else { return }
        snapshot.isUserInteractionEnabled = false
        snapshot.accessibilityElementsHidden = true
        snapshot.frame = CGRect(x: bounds.midX - oldSize.width / 2, y: bounds.midY - oldSize.height / 2,
                                width: oldSize.width, height: oldSize.height)
        addSubview(snapshot)
        transitionSnapshot = snapshot
        // Le recalage du zoom est déjà en file sur le fil principal : démarrer le fondu après lui.
        DispatchQueue.main.async { [weak self, weak snapshot] in
            guard let self, let snapshot, self.transitionSnapshot === snapshot else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.14 : 0.24,
                           delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
                snapshot.alpha = 0
            } completion: { [weak self, weak snapshot] _ in
                snapshot?.removeFromSuperview()
                if self?.transitionSnapshot === snapshot { self?.transitionSnapshot = nil }
            }
        }
    }
}

struct HighlightMenu: View {
    var onPick: (HighlightColor) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "highlighter").foregroundStyle(Atelier.Tint.annotate)
            ForEach(HighlightColor.allCases, id: \.self) { color in
                Button { onPick(color) } label: {
                    Circle().fill(Color(color.uiColor)).frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Atelier.contrastInk.opacity(0.5), lineWidth: Atelier.border(1)))
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("Surligner en \(color.frenchName)")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .atelierPanel(radius: 26)
    }
}

extension HighlightColor {
    var frenchName: String {
        switch self {
        case .yellow: return String(localized: "jaune")
        case .green: return String(localized: "vert")
        case .blue: return String(localized: "bleu")
        case .pink: return String(localized: "rose")
        case .orange: return String(localized: "orange")
        }
    }
}

/// Surlignage du mot touché (dans le repère de la vue PDF).
struct LookupHighlightLayer: View {
    @ObservedObject var mark: ReaderController.LookupHighlight

    var body: some View {
        Canvas { context, _ in
            for r in mark.rects where r.width > 0 {
                context.fill(Path(roundedRect: r.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 3),
                             with: .color(Atelier.Tint.japanese.opacity(0.32)))
                context.stroke(Path(CGRect(x: r.minX, y: r.maxY + 1, width: r.width, height: 0)).strokedPath(.init(lineWidth: 2)),
                               with: .color(Atelier.Tint.japanese))
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.12), value: mark.rects)
    }
}

/// Où poser le popup du dictionnaire sans cacher le mot ni la suite du texte, comme Yomitan :
/// texte horizontal → sous la ligne (au-dessus s'il n'y a pas la place) ;
/// texte vertical → à droite de la colonne (déjà lue), sinon à gauche.
enum PopupPlacement {
    static func frame(for request: ReaderController.LookupRequest, in size: CGSize) -> CGRect {
        let margin: CGFloat = 16, gap: CGFloat = 10
        let word = request.wordRect.isEmpty ? CGRect(origin: request.anchor, size: CGSize(width: 1, height: 1)) : request.wordRect
        let w = min(440, size.width - 2 * margin)
        if request.vertical {
            let h = min(560, size.height - 2 * margin)
            let rightX = word.maxX + gap
            let x = rightX + w <= size.width - margin ? rightX : max(margin, word.minX - gap - w)
            let y = min(max(margin, word.minY - 40), size.height - h - margin)
            return CGRect(x: x, y: y, width: w, height: h)
        }
        let below = size.height - margin - (word.maxY + gap)
        let above = word.minY - gap - margin
        // Le côté où la fenêtre tient entière, sinon le plus grand.
        let useBelow = below >= min(600, above)
        let h = max(200, min(600, useBelow ? below : above))
        let x = min(max(margin, word.minX - 30), size.width - w - margin)
        let y = useBelow ? word.maxY + gap : max(margin, word.minY - gap - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

/// Mode « Surligner l'OCR » (#23) : capte le glisser (doigt, Pencil, souris ou trackpad cliqué) au-dessus de la page
/// et montre l'aperçu ; le défilement à un doigt est suspendu tant que le mode est actif (‹ › et ← → tournent les
/// pages). Repère : celui de la vue PDF (même `ZStack`, comme `LookupHighlightLayer`).
struct OCRHighlightDragLayer: View {
    @ObservedObject var reader: ReaderController
    let color: HighlightColor

    var body: some View {
        // Dessin seul : les gestes sont sur la vue PDF (`handleHighlightPan`), pour garder le zoom à deux doigts.
        Canvas { context, _ in
            for r in reader.ocrHighlightPreview where r.width > 0 {
                context.fill(Path(roundedRect: r.insetBy(dx: -1, dy: -1), cornerRadius: 2),
                             with: .color(Color(color.uiColor).opacity(0.45)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Commandes du mode « Surligner l'OCR » (recette 1.3.2 (62), L5) : surligner ou gommer, annuler (⌘Z), terminer.
struct OCRHighlightControls: View {
    @ObservedObject var reader: ReaderController
    let handlesEscape: Bool

    var body: some View {
        HStack(spacing: 12) {
            Picker("Outil", selection: $reader.ocrHighlightErasing) {
                Label("Surligner", systemImage: "highlighter").tag(false)
                Label("Gomme", systemImage: "eraser").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            Button { reader.undoHighlight() } label: { Image(systemName: "arrow.uturn.backward") }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(reader.highlightUndo.isEmpty)
                .accessibilityLabel("Annuler (⌘ Z)")
            Button("Terminé") { reader.setOCRHighlightMode(false) }
                .buttonStyle(.bordered)
                .fontWeight(.semibold)
                .keyboardShortcut(handlesEscape ? KeyboardShortcut(.escape, modifiers: []) : nil)
        }
        .font(Atelier.font(14))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .atelierPanel(radius: 20)
    }
}

/// Passage d'un lecteur à l'autre par les onglets (recette 1.3.2 (64), point 1) : le panneau d'étude (ouvert ou non,
/// onglet Texte, Notes…) est repris tel quel par le lecteur suivant, sans animation d'arrivée. `prepare()` est appelé
/// juste avant le changement d'onglet ; le `init` du nouveau lecteur le consomme avec `take()`.
@MainActor
final class ReaderTabHandoff {
    static let shared = ReaderTabHandoff()
    struct State { let side: ReaderScreen.Side?; let studyTab: StudyPanel.Tab }

    /// Lecture de l'état du lecteur affiché (fournie par lui).
    var current: (() -> (ReaderScreen.Side?, StudyPanel.Tab))?
    private var pending: State?

    func prepare() {
        guard let (side, tab) = current?() else { return }
        pending = State(side: side, studyTab: tab)
    }

    func take() -> State? {
        defer { pending = nil }
        return pending
    }
}

/// Taille du lecteur en ignorant le clavier (voir `ReaderScreen.body`).
private struct KeyboardFreeSizeKey: PreferenceKey {
    static var defaultValue: CGSize { .zero }
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// Relais des actions des menus Affichage et « … » du lecteur (revue R2 Codex de la refonte, P1). iOS 16 garde en
/// vie les actions d'un `Menu` SwiftUI après la disparition de sa vue ; si elles capturaient la vue ou le lecteur,
/// le lecteur fermé restait en mémoire (gel de la 1.6.1-1.6.2, voir `StudyMenuActions`). Les menus ne tiennent que ce
/// relais ; sa commande, posée à l'apparition du lecteur, est retirée à sa disparition.
@MainActor
final class ReaderMenuActions {
    enum Command {
        case bookText, bookLoops, pageCards, pageGrammar, documentCards, pageOrientation, toggleSplit, firstPageHere, firstPageReset
        case notes, newNote, gestureHelp, settings, toggleOCRBoxes, textTab, vocabTab
        // Boutons des barres de la nouvelle présentation : ils ne tiennent que ce relais, jamais l'écran (recette 1.6.4,
        // point 13 ; précaution en plus du retrait de `ViewThatFits`).
        #if os(iOS) && !targetEnvironment(macCatalyst)
        case lookupPencil, toolbarEditor, chooseLookup
        #endif
        case read, annotate, lookup, hover, furigana, pageArrow(left: Bool), openSearch, bookmark, study, goToPage
        case drawTool, highlightTool, pencilTool
        case pageToAI, toggleWeb
    }
    var perform: ((Command) -> Void)?
    func detach() { perform = nil }
}

/// Lecture OCR en cours ou en échec, dans le coin du bouton « … » (rien au repos). Le moteur qui a lu la page est la première
/// ligne de ce menu (demande de NOxygen59 du 13/12/2026 : sa pastille gênait, posée sur la page).
struct OCRStatusBadge: View {
    let state: ReaderController.OCRState

    var body: some View {
        Group {
            switch state {
            case .running: ProgressView().controlSize(.mini).tint(Atelier.Tint.japanese)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").font(Atelier.font(11)).foregroundStyle(.orange)
            case .idle: EmptyView()
            }
        }
        .padding(5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
private enum ReadingTool: String, CaseIterable {
    case read, dictionary, furigana, annotate, ai, web

    var title: String {
        switch self {
        case .read: return "Lire"
        case .dictionary: return "Dictionnaire"
        case .furigana: return "Furigana"
        case .annotate: return "Annoter"
        case .ai: return "Page vers IA"
        case .web: return "Navigateur à côté"
        }
    }

    var icon: String {
        switch self {
        case .read: return "hand.point.up.left"
        case .dictionary: return "character.book.closed.ja"
        case .furigana: return "character.ja"
        case .annotate: return "pencil.tip"
        case .ai: return "sparkles"
        case .web: return "globe"
        }
    }

    static let initial = "read,dictionary,furigana,annotate,ai"
    static func decode(_ value: String) -> [ReadingTool] {
        var seen = Set<ReadingTool>()
        return value.split(separator: ",").compactMap { ReadingTool(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
    }
}

private struct ReadingToolbarEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var order: [ReadingTool]
    @State private var enabled: Set<ReadingTool>
    @State private var iconsOnly: Bool
    @State private var sorting = false
    let save: (String, Bool) -> Void

    init(value: String, iconsOnly: Bool, save: @escaping (String, Bool) -> Void) {
        let tools = ReadingTool.decode(value)
        _order = State(initialValue: tools + ReadingTool.allCases.filter { !tools.contains($0) })
        _enabled = State(initialValue: Set(tools))
        _iconsOnly = State(initialValue: iconsOnly)
        self.save = save
    }

    private func row(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon).foregroundStyle(.primary)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(selected ? "Activé" : "Désactivé")
    }

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    row("Icônes seules", icon: "square.grid.2x2", selected: iconsOnly) { iconsOnly.toggle() }
                }
                Section {
                    ForEach(order, id: \.self) { tool in
                        if sorting {
                            Label(tool.title, systemImage: tool.icon)
                        } else {
                            row(tool.title, icon: tool.icon, selected: enabled.contains(tool)) {
                                if enabled.contains(tool) { enabled.remove(tool) } else { enabled.insert(tool) }
                            }
                        }
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    HStack {
                        Text("Outils du lecteur")
                        Spacer()
                        Button(sorting ? "Afficher les boutons" : "Réorganiser") { sorting.toggle() }
                            .textCase(nil).font(.subheadline.bold())
                    }
                } footer: {
                    Text(sorting ? "Glisse les poignées pour changer l’ordre." : "Les outils masqués restent dans le menu •••. La navigation entre les pages reste visible.")
                }
                Section {
                    Button("Rétablir la barre par défaut") {
                        order = ReadingTool.allCases
                        enabled = Set(ReadingTool.decode(ReadingTool.initial))
                        iconsOnly = false
                    }
                }
            }
            .environment(\.editMode, .constant(sorting ? .active : .inactive))
            .navigationTitle("Personnaliser la barre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Terminé") {
                        save(order.filter { enabled.contains($0) }.map(\.rawValue).joined(separator: ","), iconsOnly)
                        dismiss()
                    }
                }
            }
        }
    }
}
#endif

/// Donne au lecteur la place d'un groupe de boutons du haut (`ReaderController.topBarFrames`).
private struct TopBarReach: ViewModifier {
    let reader: ReaderController
    let name: String

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { bar in
                let frame = bar.frame(in: .global)
                Color.clear.onAppear { reader.topBarFrames[name] = frame }.onChange(of: frame) { reader.topBarFrames[name] = $0 }
            }
        }
    }
}
