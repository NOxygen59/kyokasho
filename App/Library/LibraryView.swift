// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI
import UIKit

/// Bibliothèque « Atelier » : barre latérale (sources, dossiers) + planche de documents sur fond
/// quadrillé. Pensée pour le paysage ; en portrait la barre latérale se replie en haut.
struct LibraryView: View {
    enum Filter: String, CaseIterable { case all, inProgress, drive }

    @EnvironmentObject private var model: AppModel
    @State private var filter: Filter = .all
    @State private var showImportOptions = false
    /// Paquet Kyōkasho ouvert et vérifié, en attente d'accord (document déjà présent) ou de résultat.
    @State private var pendingPackage: DocumentPackageService.Pending?
    @State private var packageMessage: String?
    @State private var showSettings = false
    @State private var showDrive = false
    @State private var showMerge = false
    @State private var showImagesToPDF = false
    // Moniteur ancré à droite, sous « Sélectionner » et « Importer » (recette 1.3.2 (63), point 15).
    @AppStorage(ResourceMonitor.enabledKey) private var monitorEnabled = false
    @AppStorage(ResourceMonitor.shownKey) private var monitorShown = false
    @AppStorage("monitor.detailed") private var monitorDetailed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showTrash = false
    @State private var analyzing: LibraryDocument?
    @State private var exporting: LibraryDocument?
    /// Documents choisis avec « Sélectionner », à exporter ensemble.
    @State private var exportingBatch: ExportBatch?
    /// P-28 : lectures OvisOCR2 du livre, à côté d'« Exporter… » (venait de Réglages › Diagnostic).
    @State private var exportingOvis: LibraryDocument?
    @State private var addingPages: LibraryDocument?
    @State private var editingPages: PageEditTarget?
    @State private var showDictionary = false
    /// Catégorie « Lexique » (PLAN-LEX-001, E2) : Livres & Manuels seulement, comme le dictionnaire.
    @State private var showLexicon = false
    @State private var showTranslator = false
    @State private var showStudy = false
    /// Séance demandée depuis « Étudier » : ouverte une fois cet écran fermé.
    @State private var nextReview: Reviewing?
    @State private var showDashboard = false
    /// Mode propriétaire (PLAN-MODLOC-001, E1) : rafale de touchers sur « Temps de lecture ».
    @AppStorage(OwnerMode.unlockedKey) private var ownerUnlocked = false
    @State private var statsTaps = TapBurst()
    @State private var statsDecision: Task<Void, Never>?
    /// Retour visuel bref de la bascule (revue D-07 MODLOC E1, n°2 : l'iPad n'a pas de vibreur) : cadenas ouvert ou
    /// fermé à la place de l'icône du tableau de bord pendant ~1,2 s, sans texte (DEC-01).
    @State private var ownerFlash: Bool?
    @State private var renaming: LibraryDocument?
    @EnvironmentObject private var review: ReviewModel
    @EnvironmentObject private var themes: ThemeManager
    @ObservedObject private var readingTime = ReadingTimeTracker.shared
    /// Séance ouverte : toutes les cartes depuis l'accueil ou depuis « Étudier », ou celles de grammaire seulement.
    private enum Reviewing: Identifiable { case all, study, grammar; var id: Self { self } }
    @State private var reviewing: Reviewing?
    @State private var settingPageOne: LibraryDocument?
    @State private var pageOneText = ""
    @State private var newTitle = ""
    @State private var deleting: LibraryDocument?
    /// Suppression de plusieurs documents, avec double confirmation (recette 1.3.2 (61)).
    @State private var selecting = false
    @State private var batch = BatchDeletion()
    @State private var showBatchFirst = false
    @State private var showBatchSecond = false
    @State private var search = ""

    /// Espace affiché : Livres & Manuels ou Manga. Simple filtre : il ne réécrit ni document ni progression.
    @AppStorage(LibrarySpace.storageKey) private var space = LibrarySpace.study
    @State private var scrollAnchors: [LibrarySpace: String] = [:]
    /// Place libre de chaque côté de la grille : marge de l'écran (`Atelier.gap`) et retrait du contenu (6).
    static let shadowRoom = Atelier.gap + 6
    /// Place de la grille entière parmi celles des cartes (jamais l'identifiant d'un document).
    private static let gridPosition = "grid"
    @State private var snapshot: UIView?
    @AppStorage(ThemeScene.patternsKey) private var patternsEnabled = true
    /// Accueil illustré : livres retirés de « Reprendre », et liste descendue (les cartes du bas se rangent).
    @AppStorage(ResumeRow.dismissedKey) private var resumeDismissed = ""
    /// Non observé ici : le défilement ne redessine que les cartes du bas, jamais toute la page (saccades, recette 1.8.0).
    @State private var homeScroll = HomeScroll()
    @AppStorage(ResumeRow.collapsedKey) private var resumeCollapsed = false
    @AppStorage(HomeDock.reviewCollapsedKey) private var reviewCollapsed = false
    private static let pagePosition = "page"
    @State private var convertingComics: [LibraryDocument] = []
    @State private var showConvertConfirmation = false
    /// Dossier ouvert dans son panneau, par-dessus l'accueil ; `nil` : aucun. Remis à `nil` au changement d'espace.
    @State private var openFolderId: String?
    /// Fenêtre « nom du dossier » : création (avec documents à ranger) ou renommage.
    @State private var folderNaming: FolderNaming?
    @State private var folderName = ""
    @State private var deletingFolder: LibraryFolder?
    /// « Cartes de ce document » (PLAN-CARTES-001, E1).
    @State private var cardsDocument: LibraryDocument?
    @State private var exportAfterCards: LibraryDocument?

    private var spaceDocuments: [LibraryDocument] {
        model.documents.filter { $0.isInMangaSpace == (space == .manga) }
    }

    /// Livres et Manuels : sections par catégorie. Manga : « Manga » (PDF) puis « CBZ » (demande de NOxygen59, 07/11/2026).
    /// Filtre autre que « Tous » ou recherche en cours : les dossiers sans document filtré sont masqués (DEC-T5-09).
    private var isFiltering: Bool {
        filter != .all || !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Dossiers en tête et documents hors dossier (PLAN-T5-001, E2 ; calcul pur testé : `LibraryFolderLayout`).
    private var folderLayout: LibraryFolderLayout.Result {
        LibraryFolderLayout.layout(documents: filtered, folders: model.folders, space: space, filtering: isFiltering)
    }

    /// Dossier ouvert, s'il existe encore dans l'espace affiché (supprimé ailleurs : le panneau se ferme).
    private var currentFolder: LibraryFolder? {
        guard let openFolderId else { return nil }
        return model.folders.folders(in: space.rawValue).first { $0.id == openFolderId }
    }

    /// Documents du dossier ouvert qui passent le filtre.
    private var currentFolderDocuments: [LibraryDocument] {
        guard let currentFolder else { return [] }
        return folderLayout.tiles.first { $0.folder.id == currentFolder.id }?.documents ?? []
    }

    /// Sélection en cours sur l'accueil. Dossier ouvert, elle appartient au panneau : l'accueil dessous ne change pas.
    private var selectingHome: Bool { selecting && currentFolder == nil }

    /// Sections habituelles, pour les seuls documents hors dossier.
    private var sections: [LibrarySections.Section] {
        let loose = folderLayout.loose
        guard space == .manga else { return LibrarySections.group(loose) }
        return LibrarySections.groupManga(loose)
    }

    /// Documents affichés (« Tout sélectionner » ne prend que ceux-là). Revue DeepSeek n°1 : à l'accueil, les
    /// documents rangés dans un dossier ne sont pas affichés, donc jamais sélectionnés en bloc sans être vus.
    private var visibleDocuments: [LibraryDocument] {
        currentFolder != nil ? currentFolderDocuments : folderLayout.loose
    }

    private var selectedComics: [LibraryDocument] {
        batch.order.compactMap { id in model.documents.first { $0.id == id && $0.isComicArchive } }
    }

    private var conversionSizeText: String {
        ByteCountFormatter.string(fromByteCount: convertingComics.reduce(0) { $0 + $1.fileSize }, countStyle: .file)
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = model.notice {
            Text(ui: notice).font(Atelier.font(14, weight: .medium)).foregroundStyle(Atelier.textPrimary)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Atelier.material(.regularMaterial), in: Capsule())
                .atelierShapeShadow(Capsule(), opacity: 0.3, radius: 12, y: 4)
                .padding(.top, HomeBar.room + 12) // sous la barre commune
                .transition(.opacity)
        }
    }

    private var spaceTitle: String { space == .manga ? "Aidoku (2)" : "Kyōkasho" }

    private var filtered: [LibraryDocument] {
        var docs = spaceDocuments
        switch filter {
        case .all: break
        case .inProgress: docs = docs.filter { $0.lastPageIndex > 0 && $0.lastPageIndex < $0.pageCount - 1 }
        case .drive: docs = docs.filter { $0.driveFileId != nil }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { docs = docs.filter { $0.title.localizedCaseInsensitiveContains(query) } }
        return docs
    }

    /// Paquet choisi : vérifié d'abord ; nouveau document installé tout de suite, document existant après accord.
    private func openPackage(_ url: URL) {
        Task {
            do {
                let pending = try await model.openPackage(url)
                if pending.exists { pendingPackage = pending } else { install(pending, replacing: false) }
            } catch {
                packageMessage = String(localized: "Paquet refusé : \(error.localizedDescription)")
            }
            // Copie déposée par iOS dans Inbox (« Ouvrir dans ») : à nous, effacée une fois lue. Un fichier ouvert
            // sur place depuis Fichiers n'est jamais touché.
            if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// Paquet touché dans Fichiers (`AppModel.incomingPackage`), au lancement comme app ouverte.
    private func takeIncomingPackage() {
        guard let url = model.incomingPackage else { return }
        model.incomingPackage = nil
        openPackage(url)
    }

    private func install(_ pending: DocumentPackageService.Pending, replacing: Bool) {
        pendingPackage = nil
        Task {
            do {
                let safety = try await model.installPackage(pending, replacing: replacing)
                var text = String(localized: "« \(pending.contents.manifest.title) » importé avec ses notes, OCR, lectures IA, traductions et analyse.")
                if let safety { text += String(localized: " Ancienne version gardée : Paquets de sécurité/\(safety.deletingLastPathComponent().lastPathComponent).") }
                if !pending.missingDictionaries.isEmpty {
                    text += String(localized: " Dictionnaires à télécharger (Réglages → Japonais et révision → Dictionnaires → Catalogue) : ") + pending.missingDictionaries.joined(separator: ", ") + "."
                }
                packageMessage = text
            } catch {
                Diagnostics.failure("paquet_installation", zone: .importation, error: error,
                                    documentId: pending.contents.manifest.documentId)
                packageMessage = String(localized: "Import impossible : \(error.localizedDescription)")
            }
        }
    }

    var body: some View {
        // Hors de `screen` : sa chaîne est à la limite de ce que le compilateur vérifie.
        screen
            #if !targetEnvironment(macCatalyst)
            .onReceive(NotificationCenter.default.publisher(for: .introImportRequested)) { _ in showImportOptions = true }
            #endif
            .background {
                Color.clear.modifier(ComicConversionAlerts(comics: convertingComics, sizeText: conversionSizeText, confirming: $showConvertConfirmation) {
                    selecting = false
                    batch = BatchDeletion()
                })
            }
            .modifier(ChatWindowLayer())
            .modifier(HomeLaunch())
            .modifier(CacheCleaning())
            .overlay(alignment: .top) { noticeBanner }
            // Ici aussi : une pile de navigation applique le clavier à son contenu malgré la protection posée autour d'elle.
            .appScreenRoot()
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    @AppStorage("home.session.compact") private var compactSession = true
    @State private var sessionFits = false
    // Affiche rose conserve sa reprise sur la planche et la révision latérale.
    private var offersSession: Bool {
        themes.effectiveTheme.id != "rose" && sessionFits && space == .study && showsHomeCards && !resumeItems.isEmpty
    }
    private var usesSession: Bool { compactSession && offersSession }
    #else
    private var usesSession: Bool { false }
    #endif

    /// Phrases des livres dans les fiches ouvertes d'ici : aller à une page ferme d'abord l'écran qui la montre.
    private var shelf: BookShelf {
        BookShelf(app: model) { documentId, page in
            CardTrip.shared.start(documentId: documentId, page: page, from: .home)
            (showLexicon, showDictionary, showTranslator) = (false, false, false)
        }
    }

    private func openVisitedPage() {
        if let id = CardTrip.shared.trip?.documentId { model.openDocumentId = id }
    }

    private var screen: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                // Fond dessiné du thème aussi dans la nouvelle présentation (recette 1.6.6 : les fonds des nouveaux
                // thèmes n'apparaissaient pas, la refonte E3 peignait un fond uni). Coupé par le réglage des motifs.
                libraryBackdrop
                // La barre commune a sa place en haut de chaque accueil ; elle est posée par-dessus, la liste passe dessous.
                let top = max(HomeBar.top - 4, geo.safeAreaInsets.top) + HomeBar.room
                Group {
                    if let scene = homeScene(width: geo.size.width) {
                        // Le timbre du bandeau part du bord de l'écran ; le texte reste sous l'heure et les bannières.
                        let side = ThemeScene.sideWidth(geo.size.width)
                        HStack(alignment: .top, spacing: 18) {
                            main(scene: scene, width: geo.size.width - 40 - (side > 0 ? side + 18 : 0), top: top, hasSide: side > 0)
                            if side > 0 {
                                HomeSide(scene: scene, width: side, monitor: monitorVisible).padding(.top, top + 8).padding(.bottom, 34)
                            }
                        }
                        .padding(.horizontal, 20).ignoresSafeArea(.container, edges: [.top, .bottom])
                    } else if let home = homeLook(width: geo.size.width) {
                        // Mise en page propre au thème : elle va d'un bord à l'autre, la marge est dans la page.
                        homePage(home, width: geo.size.width, top: top)
                    } else if landscape {
                        HStack(alignment: .top, spacing: Atelier.gap) {
                            // Au-dessus du panneau compact (110 + marges), qui couvrait la carte « Aujourd'hui ».
                            sidebar.frame(width: 248).padding(.bottom, usesSession ? 135 : 0)
                            main(width: geo.size.width - 248 - Atelier.gap * 3)
                        }
                        .padding(Atelier.gap).padding(.top, HomeBar.room)
                    } else {
                        VStack(spacing: Atelier.gap) {
                            compactBar
                            main(width: geo.size.width - Atelier.gap * 2)
                        }
                        .padding(Atelier.gap).padding(.top, HomeBar.room)
                    }
                }
                #if os(iOS) && !targetEnvironment(macCatalyst)
                // Accueil complet : une bande sous toute la page pour « Personnaliser », qui ne couvre alors aucune carte.
                .padding(.bottom, offersSession && !compactSession ? 56 : 0)
                #endif
                #if os(iOS) && !targetEnvironment(macCatalyst)
                if offersSession {
                    let look = homeLook(width: geo.size.width)
                    SessionPreview(content: sessionContent, width: geo.size.width, skin: look?.skin ?? .current,
                                   botanical: look == .herbier, compactSession: $compactSession)
                        .padding(.horizontal, 42).padding(.bottom, compactSession ? 16 : 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                #endif
                HomeBar(content: sessionContent, skin: homeLook(width: geo.size.width)?.skin ?? .current, reviews: review.counts.total)
                    .padding(.top, max(4, HomeBar.top - geo.safeAreaInsets.top)).frame(maxHeight: .infinity, alignment: .top)
                folderLayer(home: homeLook(width: geo.size.width), width: geo.size.width, top: top - geo.safeAreaInsets.top)
            }
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .background {
            GeometryReader { bounds in
                Color.clear.onAppear { sessionFits = bounds.size.width >= 760 && bounds.size.height >= 620 }
                    .onChange(of: bounds.size) { sessionFits = $0.width >= 760 && $0.height >= 620 }
            }
        }
        #endif
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if let progress = model.importProgress {
                ImportBanner(progress: progress, cancel: { model.cancelConversion() }).padding(.bottom, 28)
            }
        }
        .background { homeWindows }
        .background { bookWindows }
        // Pastille des notes relue au retour sur l'accueil (une échéance a pu passer, une note a pu être supprimée),
        // au retour dans l'app (changement de jour) et quand la corbeille change (revue DeepSeek F4).
        .onAppear { model.refreshNotesToReview() }
        .onChange(of: model.openDocumentId) {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            CardTrip.shared.opened($0)
            if $0 == nil, CardTrip.shared.reopensReview {
                CardTrip.shared.reopensReview = false
                reviewing = CardTrip.shared.session?.grammarOnly == true ? .grammar : CardTrip.shared.session?.isFromStudy == true ? .study : .all
            }
            if $0 == nil, CardTrip.shared.reopensStudy {
                CardTrip.shared.reopensStudy = false
                showStudy = true
            }
            #endif
            if $0 == nil {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                if themes.effectiveTheme.id == "sceau" { SceauCollection.shared.advance() }
                #endif
                model.refreshNotesToReview()
                model.noteJump = nil   // jamais une demande de saut pendante au retour sur l'accueil (F2)
            }
        }
        .onChange(of: model.trashedDocuments.count) { _ in model.refreshNotesToReview() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.refreshNotesToReview()
        }
        // Fenêtre posée sur l'accueil, pas une page plein écran (recette iPad 1.5.1, point 5.1) : l'accueil reste visible
        // autour, sous un voile ; toucher le voile ou « OK » referme.
        .overlay {
            if showDashboard {
                ZStack {
                    Atelier.scrim.opacity(0.35).ignoresSafeArea()
                        .onTapGesture { showDashboard = false }
                        .accessibilityLabel(Text("Fermer le tableau de bord"))
                        .accessibilityAddTraits(.isButton)
                    DashboardView(onClose: { showDashboard = false }, onReview: { showDashboard = false; reviewing = .all })
                        .environmentObject(model).environmentObject(model.review)
                        .frame(maxWidth: 1040, maxHeight: 860)
                        // Coins toujours arrondis, même avec un style à angles droits (demande de NOxygen59, 07/11/2026).
                        .clipShape(RoundedRectangle(cornerRadius: Self.dashboardRadius, style: .continuous))
                        .atelierShapeShadow(RoundedRectangle(cornerRadius: Self.dashboardRadius, style: .continuous),
                                            opacity: 0.35, radius: 30, y: 12)
                        .padding(.horizontal, 36).padding(.vertical, 28)
                        .accessibilityAddTraits(.isModal)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.9), value: showDashboard)
        .onAppear { review.refresh(); takeIncomingPackage(); RetiredModelCleanup.run() }
        // Un manuel arrive déjà analysé par le Mac : ses leçons sont prêtes sans ouvrir « Étudier ».
        .task { await StudyLibrary.shared.load() }
        .onChange(of: model.documents.map(\.id)) { _ in Task { await StudyLibrary.shared.refresh(model, onlyNew: true) } }
        .onChange(of: model.incomingPackage) { _ in takeIncomingPackage() }
        .onReceive(model.$pageEditRequest) { request in
            guard let request, let document = model.documents.first(where: { $0.id == request.documentId }) else { return }
            model.pageEditRequest = nil
            // Le lecteur (plein écran) finit de se fermer avant d'ouvrir la fenêtre.
            let serial = model.openRequestSerial
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                // Un autre livre ouvert entre-temps l'emporte.
                guard model.openDocumentId == nil, model.openRequestSerial == serial else { return }
                editingPages = PageEditTarget(document: document, page: request.page)
            }
        }
    }

    /// Fenêtres et écrans ouverts depuis l'accueil. Posés sur un fond vide, pas sur la page : enchaînés sur elle, ils faisaient recalculer
    /// toute sa mise en page à chaque mise à jour, même fermés (0,58 s au lieu de 0,12 s, mesuré le 29/12/2026).
    private var homeWindows: some View {
        Color.clear
            .appSheet(isPresented: $showImportOptions, size: .compact) {
                ImportOptionsView(onImport: { urls, language in model.importFiles(urls, language: language) },
                                  onPackage: { url in openPackage(url) })
                    .preferredColorScheme(Theme.current.colorScheme)
            }
            .appAlert("Remplacer « \(pendingPackage?.contents.manifest.title ?? "") » ?",
                   isPresented: Binding(get: { pendingPackage?.exists == true }, set: { if !$0, let p = pendingPackage { model.discardPackage(p); pendingPackage = nil } })) {
                Button("Annuler", role: .cancel) {}
                Button("Remplacer", role: .destructive) { if let p = pendingPackage { install(p, replacing: true) } }
            } message: {
                Text("Ce document est déjà dans ta bibliothèque. Sa version actuelle (notes, OCR, lectures IA…) sera d'abord enregistrée dans Fichiers → Kyōkasho → Paquets de sécurité, puis remplacée par celle du paquet. Les pages retirées ne pourront plus être remises.")
            }
            .appAlert("Paquet Kyōkasho", isPresented: Binding(get: { packageMessage != nil }, set: { if !$0 { packageMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(packageMessage ?? "") }
            .appSheet(isPresented: $showMerge) {
                PDFMergeView().environmentObject(model).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(isPresented: $showImagesToPDF) {
                ImagesToPDFView().environmentObject(model).preferredColorScheme(Theme.current.colorScheme)
            }
            // Fermeture des Réglages : la palette ou le style choisis s'appliquent à toute l'app (reconstruction).
            .appSheet(isPresented: $showSettings, size: .wide, onDismiss: { themes.applyAppearance() }) {
                SettingsView().environmentObject(themes).environmentObject(model).environmentObject(model.dictionary).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(isPresented: $showDrive) {
                DriveBrowserView().environmentObject(model).environmentObject(model.dictionary).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appScreen(isPresented: $showDictionary, onDismiss: openVisitedPage) {
                NavigationStack {
                    DictionarySearchView(dictionary: model.dictionary, added: model.review.keys, books: shelf) { term in
                        model.review.add(term, sentence: nil, source: nil, image: nil, documentId: nil, page: nil,
                                         dictionary: model.dictionary)
                    }
                        .navigationTitle("Mes mots")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { showDictionary = false } } }
                }
                .environmentObject(model).environmentObject(model.dictionary).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appScreen(isPresented: $showLexicon, onDismiss: openVisitedPage) {
                LexiconView(dictionary: model.dictionary, shelf: shelf) { term in
                    model.review.add(term, sentence: nil, source: nil, image: nil, documentId: nil, page: nil,
                                     dictionary: model.dictionary)
                }
                .environmentObject(model).environmentObject(model.dictionary).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appScreen(isPresented: $showTranslator, onDismiss: openVisitedPage) {
                TranslatorView(dictionary: model.dictionary, shelf: shelf) { term in
                    model.review.add(term, sentence: nil, source: nil, image: nil, documentId: nil, page: nil,
                                     dictionary: model.dictionary)
                }
                .environmentObject(model.dictionary).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appScreen(isPresented: $showStudy, onDismiss: {
                if let next = nextReview {
                    nextReview = nil
                    reviewing = next
                } else { openVisitedPage() }
            }) {
                StudyView(onReview: { nextReview = $0 ? .grammar : .study; showStudy = false }, onOpenPage: { documentId, page in
                    CardTrip.shared.start(documentId: documentId, page: page, from: .study)
                    showStudy = false
                }, onAddCard: { term in
                    model.review.add(term, sentence: nil, source: nil, image: nil, documentId: nil, page: nil, dictionary: model.dictionary)
                })
                .environmentObject(model).environmentObject(model.dictionary).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appScreen(item: $reviewing, onDismiss: {
                review.refresh()
                #if os(iOS) && !targetEnvironment(macCatalyst)
                if let id = CardTrip.shared.trip?.documentId { model.openDocumentId = id } else if CardTrip.shared.reopensStudy {
                    CardTrip.shared.reopensStudy = false
                    showStudy = true
                }
                #endif
            }) { kind in
                ReviewScreen(grammarOnly: kind == .grammar, isFromStudy: kind != .all).environmentObject(model).environmentObject(review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(isPresented: $showTrash) { TrashView().environmentObject(model).preferredColorScheme(Theme.current.colorScheme) }
    }

    /// Fenêtres d'un livre ou d'une sélection de livres ; même raison que `homeWindows`.
    private var bookWindows: some View {
        Color.clear
            .appSheet(item: $analyzing) { document in
                DocumentAnalysisSheet(document: document, setEngine: { [model] in await model.setOCREngine(document.id, $0) })
                    .environmentObject(model).preferredColorScheme(Theme.current.colorScheme)
            }
            .appAlert("Renommer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Titre", text: $newTitle)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") {
                    // Fiche relue maintenant : `rename` l'enregistre entière, réglages compris.
                    if let id = renaming?.id, let document = model.documents.first(where: { $0.id == id }) { model.rename(document, to: newTitle) }
                }
            }
            .appSheet(item: $addingPages) { document in
                AddPagesView(document: document).environmentObject(model).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(item: $editingPages) { target in
                RemovePagesView(target: target).environmentObject(model).preferredColorScheme(Theme.current.colorScheme)
            }
            // Export Anki demandé depuis l'écran des cartes : la feuille d'export s'ouvre à la fermeture de celui-ci
            // (`onDismiss`, revue DeepSeek n°12), sans délai arbitraire.
            .appSheet(item: $cardsDocument, onDismiss: {
                if let exportAfterCards { exporting = exportAfterCards }
                exportAfterCards = nil
            }) { document in
                DocumentCardsView(document: document) {
                    exportAfterCards = document
                    cardsDocument = nil
                }
                .environmentObject(model).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(item: $exporting) { document in
                // Les explications sont en « secondaire » de la teinte : avec le rouge du thème Suisse, du rose pâle sur blanc.
                DocumentExportSheet(document: document).tint(Atelier.textPrimary)
                    .environmentObject(model).environmentObject(model.review).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(item: $exportingBatch) { batch in
                BatchExportSheet(documents: batch.documents, skipped: batch.skipped).tint(Atelier.textPrimary)
                    .environmentObject(model).preferredColorScheme(Theme.current.colorScheme)
            }
            .appSheet(item: $exportingOvis) { document in
                OvisReadingExportSheet(document: document).preferredColorScheme(Theme.current.colorScheme)
            }
            .appAlert("Où est la page 1 ?", isPresented: Binding(get: { settingPageOne != nil },
                                                               set: { if !$0 { settingPageOne = nil } })) {
                TextField("Page du PDF", text: $pageOneText).keyboardType(.numberPad)
                Button("Annuler", role: .cancel) {}
                Button("OK") {
                    if let settingPageOne, let n = Int(pageOneText) { model.setFirstPage(settingPageOne, pdfPage: n) }
                }
                .disabled((Int(pageOneText) ?? 0) < 1)
            } message: {
                Text("Numéro de la page du fichier PDF où ton manuel imprime « 1 ». Plus simple : ouvre le livre sur cette page, puis menu « … » → Cette page → « Cette page est la page 1 ».")
            }
            // Double confirmation de la suppression multiple : rien n'est effacé avant « Effacer » (`BatchDeletion`).
            .appAlert("Supprimer \(batch.selected.count) document\(batch.selected.count > 1 ? "s" : "") ?", isPresented: $showBatchFirst) {
                Button("Annuler", role: .cancel) { batch.cancel() }
                Button("Continuer", role: .destructive) {
                    batch.confirmFirst()
                    // La première alerte doit finir de se fermer, sinon iOS ignore la seconde.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showBatchSecond = batch.step == .secondConfirmation }
                }
            } message: {
                Text(batchTitles)
            }
            .appAlert("Mettre à la corbeille ?", isPresented: $showBatchSecond) {
                Button("Annuler", role: .cancel) { batch.cancel() }
                Button("Mettre \(batch.selected.count) à la corbeille", role: .destructive) {
                    let ids = batch.confirmSecond(existing: Set(model.documents.map(\.id)))
                    for document in model.documents where ids.contains(document.id) { model.moveToTrash(document) }
                    selecting = false
                }
            } message: {
                if batch.selected.count == 1 {
                    Text("Il quitte la bibliothèque mais garde son PDF, ses notes, surlignages, dessins et son texte OCR. Restaurable pendant 30 jours depuis la Corbeille.")
                } else {
                    Text("Ces \(batch.selected.count) documents quittent la bibliothèque, avec tout ce qu'ils contiennent. Ils restent 30 jours dans la Corbeille, d'où on peut les restaurer.")
                }
            }
            .appAlert("Mettre « \(deleting?.title ?? "") » à la corbeille ?",
                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Annuler", role: .cancel) {}
                Button("Mettre à la corbeille", role: .destructive) { if let deleting { model.moveToTrash(deleting) } }
            } message: {
                Text("Il quitte la bibliothèque mais garde son PDF, ses notes, surlignages, dessins et son texte OCR. Restaurable pendant 30 jours depuis la Corbeille.")
            }
    }

    /// Accueil illustré du thème affiché, si la fenêtre est assez large et les motifs actifs.
    private func homeScene(width: CGFloat) -> ThemeScene? {
        patternsEnabled && width >= ThemeScene.minimumWidth ? themes.effectiveTheme.scene : nil
    }

    /// Accueil à mise en page propre du thème affiché, aux mêmes conditions.
    /// Colonnes et lignes de la grille ; à part, sans quoi le compilateur renonce à vérifier `main`.
    private static func gridItem(_ home: HomeLook?) -> GridItem {
        guard let home else { return GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 22) }
        if home.isList { return GridItem(.flexible(), spacing: 0) }
        return GridItem(.adaptive(minimum: home.cardWidth, maximum: home.cardMaxWidth), spacing: home.cardGap)
    }

    /// Cartes par ligne d'un accueil à mise en page propre, pour faire onduler « Azur ».
    private static func columns(_ home: HomeLook?, width: CGFloat) -> Int {
        guard let home, !home.isList else { return 1 }
        return Int((width - 2 * HomeLook.margin + home.cardGap) / (home.cardWidth + home.cardGap))
    }

    private static func rowSpacing(_ home: HomeLook?) -> CGFloat { home == nil ? 26 : home?.isList == true ? 0 : home?.hasDock == true ? 40 : 14 }

    /// Carte avec son rang dans la section, et son décalage sur la ligne (« Azur »).
    private func rankedCard(_ document: LibraryDocument, index: Int, home: HomeLook?, columns: Int, folderId: String? = nil) -> some View {
        documentCard(document, folderId: folderId).environment(\.homeCardIndex, index).offset(y: home?.wave(index, columns: columns) ?? 0)
    }

    /// Place sous le dernier livre : les cartes fixées en bas (Koï, « Azur ») ne le cachent pas.
    private func bottomRoom(scene: ThemeScene?, home: HomeLook?, hasSide: Bool) -> CGFloat {
        // Le panneau compact flotte sur la page : la liste passe derrière et finit au-dessus de lui.
        if usesSession { return 214 }
        if scene != nil && showsHomeCards {
            return HomeDock.height(resume: !resumeItems.isEmpty && !resumeCollapsed, review: space != .manga && !reviewCollapsed) + 58
        }
        if let home, home.hasDock, showsHomeCards, !(hasSide && home.dockInSide) { return home.dockHeight + 60 }
        return scene != nil || home != nil ? 34 : 0
    }

    /// Accueil à mise en page propre : la colonne fixe du thème s'il en a une, puis la page qui défile.
    private func homePage(_ home: HomeLook, width: CGFloat, top: CGFloat) -> some View {
        let side = home.sideWidth(for: width)
        return HStack(spacing: 0) {
            if side > 0, !home.sideOnRight { homeSide(home, top: top) }
            // Largeur imposée : un en-tête trop large poussait la page hors de l'écran (Estampe en portrait).
            main(home: home, width: width - side, top: top, hasSide: side > 0).padding(.horizontal, HomeLook.margin - 6)
                .frame(width: width - side)
            if side > 0, home.sideOnRight { SceauSide(content: homeContent, top: top) }
        }
        .environment(\.homeHasSide, side > 0)
        .environment(\.homeWide, width >= 1180)
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .background { home.backdrop }
    }

    /// Colonne fixe de gauche du thème.
    @ViewBuilder
    private func homeSide(_ home: HomeLook, top: CGFloat) -> some View {
        switch home {
        case .tokyo: TokyoSide(content: homeContent, top: top)
        case .estampe: EstampeSide(content: homeContent, top: top)
        default: CorbeauSide(content: homeContent, top: top)
        }
    }

    @ViewBuilder
    private func homeHeader(_ home: HomeLook, width: CGFloat, top: CGFloat) -> some View {
        switch home {
        case .chrome: ChromeHeader(content: homeContent, width: width, top: top)
        case .azur: AzurHeader(content: homeContent, width: width, top: top)
        case .blason: BlasonHeader(content: homeContent, width: width, top: top)
        case .rose: RoseHeader(content: homeContent, width: width, top: top)
        case .overdrive: OverdriveHeader(content: homeContent, width: width, top: top)
        case .corbeau: CorbeauHeader(content: homeContent, width: width, top: top)
        case .aquarelle: AquarelleHeader(content: homeContent, width: width, top: top)
        case .tokyo: TokyoHeader(content: homeContent, width: width, top: top)
        case .sceau: SceauHeader(content: homeContent, width: width, top: top)
        case .estampe: EstampeHeader(content: homeContent, width: width, top: top)
        case .herbier: HerbierHeader(content: homeContent, width: width, top: top)
        case .vermillon: VermillonHeader(content: homeContent, width: width, top: top)
        }
    }

    private func homeDock(_ home: HomeLook, width: CGFloat) -> some View {
        Group {
            if home == .corbeau { CorbeauDock(content: homeContent, width: width).padding(.horizontal, 6) } else if home == .tokyo { TokyoDock(content: homeContent).padding(.horizontal, 6) } else if home == .sceau { SceauDock(content: homeContent).padding(.horizontal, 6) } else if home == .estampe { EstampeDock(content: homeContent, width: width).padding(.horizontal, 6) } else if home == .herbier { HerbierDock(content: homeContent, width: width).padding(.horizontal, 6) } else { ArchDock(look: home, content: homeContent, width: width) }
        }
            .padding(.horizontal, 6).padding(.bottom, 34)
    }

    private func homeLook(width: CGFloat) -> HomeLook? {
        patternsEnabled && width >= ThemeScene.minimumWidth ? themes.effectiveTheme.home : nil
    }

    @ViewBuilder
    private var libraryBackdrop: some View {
        if PersonalPadLibrary.isAvailable {
            ThemeBackdrop(theme: themes.effectiveTheme)
                .id(themes.effectiveRevision)
                .ignoresSafeArea()
        } else {
            GridBackground()
        }
    }

    /// Rayon de la fenêtre du tableau de bord : celui du style, jamais moins de 18 pt.
    static var dashboardRadius: CGFloat { max(Atelier.corner(26), 18) }

    // MARK: Barre latérale

    /// Colonne de gauche. Trop haute pour l'écran (outils ajoutés, carte de l'IA), elle étirait toute la page,
    /// poussait la barre de sélection multiple hors de l'écran et coupait la carte du temps de lecture (recette
    /// 1.3.2 (66)). Les outils défilent quand ils ne tiennent pas ; le temps de lecture reste fixé en bas, entier.
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .vertical) {
                newSidebarContent
                ScrollView(showsIndicators: false) { newSidebarContent }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            statsCard
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .atelierPanel()
    }

    private var brandHeader: some View {
            HStack(spacing: 10) {
                Text(verbatim: space == .manga ? "漫" : "教").font(.custom("HiraMinProN-W6", size: 26))
                    .frame(width: 42, height: 42)
                    .foregroundStyle(Atelier.onAccentInk.opacity(0.85))
                    .background(Atelier.Tint.japanese, in: RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: spaceTitle).font(Atelier.display(19)).foregroundStyle(Atelier.textPrimary)
                    Text(space == .manga ? "漫画 · lecture de manga" : "教科書 · atelier de lecture").font(Atelier.font(11)).foregroundStyle(Atelier.textTertiary)
                }
            }
            .mockupEgg(themes.effectiveTheme.id)
    }

    private var libraryRows: some View {
            VStack(alignment: .leading, spacing: 4) {
                AtelierLabel(String(localized: "Bibliothèque")).padding(.bottom, 4)
                sideRow(.all, icon: "square.grid.2x2", title: String(localized: "Tous les documents"), count: spaceDocuments.count)
                sideRow(.inProgress, icon: "book", title: String(localized: "En cours"),
                        count: spaceDocuments.filter { $0.lastPageIndex > 0 && $0.lastPageIndex < $0.pageCount - 1 }.count)
                sideRow(.drive, icon: "externaldrive.badge.icloud", title: String(localized: "Depuis Drive"),
                        count: spaceDocuments.filter { $0.driveFileId != nil }.count)
            }
    }

    /// Colonne de navigation (PLAN-REFONTE-001, E3) : importer et convertir passent dans le bouton « Importer » du haut ;
    /// les dossiers y sont listés. Seule présentation depuis
    /// P-28 E3 (décision de NOxygen59 du 12/12/2026).
    private var newSidebarContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            brandHeader
            libraryRows
            if !folderLayout.tiles.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    AtelierLabel(String(localized: "Dossiers")).padding(.bottom, 4)
                    ForEach(folderLayout.tiles) { tile in
                        Button { showFolder(tile.folder.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder").font(Atelier.font(15, weight: .semibold))
                                    .foregroundStyle(NewLayoutInk.accent).frame(width: 22)
                                Text(verbatim: tile.folder.name).font(Atelier.font(15, weight: .medium)).lineLimit(1)
                                    .foregroundStyle(Atelier.textPrimary)
                                Spacer(minLength: 4)
                                Text("\(tile.documents.count)").font(Atelier.font(13).monospacedDigit())
                                    .foregroundStyle(Atelier.textSecondary)
                            }
                            .padding(.horizontal, 10).frame(height: 44)
                            .background(openFolderId == tile.folder.id ? Atelier.surfaceHigh : Color.clear,
                                        in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel(Text("Dossier \(tile.folder.name), \(tile.documents.count) documents"))
                        .accessibilityAddTraits(openFolderId == tile.folder.id ? .isSelected : [])
                    }
                }
            }
            LocalAIEnergyCard()
        }
    }

    private func sideRow(_ value: Filter, icon: String, title: String, count: Int) -> some View {
        let on = filter == value
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { filter = value }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 22)
                Text(ui: title)
                Spacer()
                Text("\(count)").font(Atelier.mono).foregroundStyle(on ? Atelier.onAccentInk.opacity(0.6) : Atelier.textTertiary)
            }
            .font(Atelier.font(15, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 9)
            .foregroundStyle(on ? Atelier.onAccentInk.opacity(0.85) : Atelier.textPrimary)
            .background(on ? Atelier.Tint.read : Color.clear, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// « ! » des échéances de notes : noir dans les 7 jours, rouge aujourd'hui ou en retard (PLAN-NOTIF-001, E1).
    @ViewBuilder
    private func dueMark(_ due: NoteDueBadge) -> some View {
        if due != .none {
            Text(verbatim: "!").font(Atelier.font(13, weight: .heavy)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                // Noir demandé par NOxygen59 (recette 1.5.8, 1.9), quel que soit le thème.
                .background(due == .urgent ? Color.red : Color.black, in: Circle())
                .accessibilityLabel(due == .urgent ? String(localized: "Échéance aujourd'hui ou dépassée")
                                    : String(localized: "Échéance dans les 7 jours"))
        }
    }

    /// Ouvre un dossier dans son panneau, ou le ferme avec `nil`. La sélection repart de zéro : jamais de document choisi
    /// hors de vue. Fermer quitte aussi le mode « Sélectionner », qui passerait sinon à l'accueil.
    private func showFolder(_ id: String?) {
        batch = BatchDeletion()
        if id == nil {
            selecting = false
        } else {
            // Le clavier de la recherche resterait ouvert sous le voile.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        openFolderId = id
    }

    /// Temps de lecture active, à la place de « Progression XX/XX pages » (RET-037, #52).
    private var statsCard: some View {
        Button { statsTapped() } label: { statsCardContent }
            .buttonStyle(PressScale())
            // Revue D-07 (n°5) : une décision en attente ne survit pas à l'écran.
            .onDisappear { cancelStatsBurst() }
            .accessibilityHint(Text("Ouvre le tableau de bord"))
    }

    /// DEC-01 = A : on attend la fin de la rafale ; 3 touchers basculent le mode propriétaire, sinon le tableau de bord.
    private func statsTapped() {
        statsTaps.tap(at: Date())
        statsDecision?.cancel()
        statsDecision = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(TapBurst.window * 1_000_000_000))
            guard !Task.isCancelled, let outcome = statsTaps.outcome(at: Date()) else { return }
            statsTaps = TapBurst()
            switch outcome {
            case .single: showDashboard = true
            case .toggleOwnerMode:
                OwnerMode.toggle()
                ownerFlash = UserDefaults.standard.bool(forKey: OwnerMode.unlockedKey)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                ownerFlash = nil
            }
        }
    }

    private func cancelStatsBurst() {
        statsDecision?.cancel()
        statsTaps = TapBurst()
        ownerFlash = nil
    }

    /// Icône du tableau de bord, ou cadenas pendant le retour de la bascule.
    private var dashboardIcon: String { ownerFlash.map { $0 ? "lock.open.fill" : "lock.fill" } ?? "chart.bar.fill" }

    private var readingFilter: ReadingStats.Filter { space == .manga ? .manga : .study }

    private func readToday(at now: Date) -> TimeInterval {
        ReadingStats.time(on: now, sessions: readingTime.log.sessions, filter: readingFilter, now: now)
    }

    /// Nouvelle présentation (maquette E3) : carte « Aujourd'hui » — minutes lues aujourd'hui, série en cours (mêmes
    /// calculs que le tableau de bord, `ReadingStats` sur 7 jours, espace affiché), puis le total d'avant.
    private var statsCardContent: some View {
        let now = Date()
        let stats = ReadingStats(sessions: readingTime.log.sessions, studyDays: readingTime.studyDays, period: .week, filter: readingFilter)
        let today = readToday(at: now)
        let time = readingTime.breakdown(documents: model.documents + model.trashedDocuments, at: now)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                AtelierLabel(String(localized: "Aujourd'hui"))
                Spacer()
                Image(systemName: dashboardIcon).font(Atelier.font(12)).foregroundStyle(Atelier.textTertiary)
            }
            // Recette 1.6.4 : seulement les minutes et les jours de série, avec une flamme (les mots « lues » et « de série »
            // se coupaient lettre par lettre dans une colonne étroite) ; VoiceOver lit la phrase complète (plus bas).
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(verbatim: "\(Int(today / 60)) min").font(Atelier.font(26, weight: .bold)).foregroundStyle(Atelier.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "flame.fill").font(Atelier.font(18, weight: .semibold)).foregroundStyle(.orange)
                    Text(verbatim: "\(stats.currentStreak) j").font(Atelier.font(26, weight: .bold)).foregroundStyle(Atelier.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            Text("Total \(ReadingClock.format(space == .manga ? time.manga : time.study(total: readingTime.clock.elapsed(at: now))))")
                .font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Aujourd'hui : \(Int(today / 60)) minutes lues, série de \(stats.currentStreak) jours"))
    }

    /// Portrait : titre et filtre. Slide Over (375 pt) : ils se partagent la place, sinon la barre dépasse à droite.
    private var compactBar: some View {
        HStack(spacing: 12) {
            compactTitle.minimumScaleFactor(0.7).frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
            compactFilter.frame(minWidth: 200, maxWidth: 260)
        }
        .padding(10)
        .atelierPanel()
    }

    private var compactTitle: some View {
        Text(verbatim: spaceTitle).font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary).lineLimit(1)
            .mockupEgg(themes.effectiveTheme.id)
    }

    private var compactFilter: some View {
        Picker("", selection: $filter) {
            Text("Tous").tag(Filter.all)
            Text("En cours").tag(Filter.inProgress)
            Text("Drive").tag(Filter.drive)
        }
        .pickerStyle(.segmented)
    }

    // MARK: Planche

    private static let monitorWidth: CGFloat = 300

    static func monitorAnimation(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.6, dampingFraction: 1)
    }
    private var monitorVisible: Bool { monitorEnabled && monitorShown }

    /// En-tête de la nouvelle présentation : recherche, Nouveau dossier, Sélectionner, Importer (avec les
    /// outils de conversion), puis « Reprendre » et le titre de la liste.
    private var newHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            libraryTools
            if filter == .all && search.isEmpty {
                if !usesSession { ResumeRow(space: space) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(ui: filterTitle).font(Atelier.font(28, weight: .bold)).foregroundStyle(Atelier.textPrimary)
                Text("\(filtered.count) document\(filtered.count > 1 ? "s" : "")")
                    .font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
            }
        }
    }

    /// Recherche, Nouveau dossier, Sélectionner, Importer.
    /// Sans place pour une recherche lisible, elle passe sur sa propre ligne.
    private var libraryTools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { searchField; libraryCommands }
            VStack(alignment: .leading, spacing: 10) {
                searchField
                HStack(spacing: 10) { libraryCommands }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Atelier.textTertiary)
            TextField("Rechercher", text: $search).foregroundStyle(Atelier.textPrimary)
        }
        .padding(.horizontal, 16).frame(height: 52)
        .frame(minWidth: 200, idealWidth: 200, maxWidth: .infinity)
        .newLayoutBar(radius: 26)
    }

    @ViewBuilder
    private var libraryCommands: some View {
        NewLayoutIconButton(icon: "folder.badge.plus", label: String(localized: "Nouveau dossier"), size: 52) {
            folderName = ""
            folderNaming = .create(moving: [])
        }
        .newLayoutBar(radius: 26)
        if !model.documents.isEmpty {
            let title = selectingHome ? String(localized: "Terminé") : String(localized: "Sélectionner")
            let icon = selectingHome ? "checkmark" : "checklist"
            // Texte agrandi d'iOS (P-2) : sans place pour le titre entier, l'icône seule plutôt que « Sélection… ».
            ViewThatFits(in: .horizontal) {
                NewLayoutPillButton(icon: icon, title: title, active: selectingHome, action: toggleSelecting)
                    .fixedSize()
                    .newLayoutBar(radius: 24)
                NewLayoutIconButton(icon: icon, label: title, active: selectingHome, size: 52, action: toggleSelecting)
                    .newLayoutBar(radius: 26)
            }
        }
        Menu {
            Button { showImportOptions = true } label: { Label("Fichiers", systemImage: "folder") }
            Button { showDrive = true } label: { Label("Google Drive", systemImage: "externaldrive.badge.icloud") }
            Divider()
            Button { showMerge = true } label: { Label("Fusionner des PDF", systemImage: "doc.on.doc") }
            if space != .manga {
                Button { showImagesToPDF = true } label: { Label("Images vers PDF", systemImage: "photo.on.rectangle.angled") }
            }
        } label: {
            Label("Importer", systemImage: "plus")
                .font(Atelier.font(15, weight: .bold))
                .padding(.horizontal, 18).frame(height: 52)
                .foregroundStyle(NewLayoutInk.onAccent)
                .background(NewLayoutInk.accent, in: Capsule())
                .fixedSize() // jamais « Impo… » en texte agrandi : la recherche cède la place (P-2)
        }
    }

    // MARK: Accueil illustré (Koï et suivants)

    /// Décor, commandes et données du même accueil : la colonne devient des onglets, « Reprendre » et les révisions
    /// deviennent deux cartes posées en bas, rangées dès que la liste défile.
    private func themedHeader(_ scene: ThemeScene, width: CGFloat, top: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HomeBanner(scene: scene, title: spaceTitle, listTitle: String(localized: "Mes documents") + " — \(filtered.count)", width: width, top: top) {
                HStack(spacing: 2) {
                    HomeTab(title: String(localized: "Tous"), selected: filter == .all) { filter = .all }
                    HomeTab(title: String(localized: "En cours"), selected: filter == .inProgress) { filter = .inProgress }
                    HomeTab(title: String(localized: "Drive"), selected: filter == .drive) { filter = .drive }
                }
            }
            libraryTools
            LocalAIEnergyCard()
        }
    }

    /// Les mêmes commandes, pour les accueils à mise en page propre (`HomeLook`).
    private var homeContent: HomeContent { buildHomeContent(hideSession: usesSession) }
    private var sessionContent: HomeContent { buildHomeContent(hideSession: false) }
    private func buildHomeContent(hideSession: Bool) -> HomeContent {
        let study = model.documents.filter { !$0.isInMangaSpace }.count
        return HomeContent(
            space: space, count: filtered.count, studyCount: study, mangaCount: model.documents.count - study,
            filter: $filter, search: $search, selecting: selectingHome,
            reviewCount: space == .manga || hideSession ? nil : review.counts.total, trashCount: model.trashedDocuments.count,
            notesCount: model.notesToReview, notesMark: AnyView(dueMark(model.noteDueBadge)),
            resume: hideSession ? [] : resumeItems, folders: folderLayout.tiles, monitor: monitorVisible,
            full: search.isEmpty, dashboardIcon: dashboardIcon, readToday: ReadingClock.format(readToday(at: Date())),
            review: { reviewing = .all }, dictionary: { showDictionary = true },
            lexicon: space == .study ? { showLexicon = true } : nil,
            translator: space == .study ? { showTranslator = true } : nil, study: space == .study ? { showStudy = true } : nil, notes: { ChatWindow.shared.notes = true },
            conversations: ownerUnlocked ? { ChatWindow.shared.listing = true } : nil,
            dashboard: { statsTapped() }, dashboardGone: { cancelStatsBurst() },
            trash: { showTrash = true }, settings: { showSettings = true }, show: { showSpace($0) },
            newFolder: { folderName = ""; folderNaming = .create(moving: []) },
            toggleSelecting: model.documents.isEmpty ? nil : toggleSelecting,
            importFiles: { showImportOptions = true }, importDrive: { showDrive = true }, merge: { showMerge = true },
            imagesToPDF: space == .manga ? nil : { showImagesToPDF = true },
            openFolder: { showFolder($0.id) }, folderMenu: { AnyView(folderMenu($0)) })
    }

    private func toggleSelecting() {
        selecting.toggle()
        if !selecting { batch = BatchDeletion() }
    }

    private var resumeItems: [LibraryDocument] {
        ResumeRow.documents(tabs: model.tabs.ids, all: model.documents, manga: space == .manga, dismissed: ResumeRow.dismissed(resumeDismissed))
    }

    /// Cartes du bas : accueil complet seulement, comme la rangée « Reprendre ».
    private var showsHomeCards: Bool {
        filter == .all && search.isEmpty && !selectingHome && (space != .manga || !resumeItems.isEmpty)
    }

    private func showSpace(_ value: LibrarySpace) {
        guard space != value else { return }
        showFolder(nil)
        captureAppearance()
        space = value
        themes.showLibrarySpace(value)
    }

    // Un seul cliché au-dessus de l’interface, sans dupliquer les listes ni leurs miniatures.
    private func captureAppearance() {
        guard PersonalPadLibrary.isAvailable, !reduceMotion,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return }
        snapshot?.removeFromSuperview()
        guard let image = window.snapshotView(afterScreenUpdates: false) else { return }
        image.frame = window.bounds
        image.isUserInteractionEnabled = false
        image.accessibilityElementsHidden = true
        window.addSubview(image)
        snapshot = image
        UIView.animate(withDuration: 0.25, delay: 0.05, options: [.curveEaseInOut]) {
            image.alpha = 0
        } completion: { _ in
            image.removeFromSuperview()
            if snapshot === image { snapshot = nil }
        }
    }

    private func main(scene: ThemeScene? = nil, home: HomeLook? = nil, width: CGFloat = 0, top: CGFloat = 0, hasSide: Bool = false) -> some View {
        // Le moniteur a toujours sa place, jamais posé sur le contenu : colonne de droite de l'accueil illustré
        // (`HomeSide`), colonne à lui quand il est déroulé, sinon sa ligne en haut de la liste.
        // Fenêtre étroite : la ligne, même déroulée ; une colonne de 300 pt y cacherait des commandes.
        let ownHeader = scene != nil || home != nil
        let monitorColumn = monitorVisible && monitorDetailed && !ownHeader && width >= Self.monitorWidth + 480
        let monitorRow = monitorVisible && !hasSide && !monitorColumn && home == nil
        let room = home == nil ? Self.shadowRoom : HomeLook.margin
        // Koï et « Azur » cachent leurs cartes du bas pendant qu'on fait défiler.
        let tracksScroll = scene != nil || home?.hasDock == true
        let columns = Self.columns(home, width: width)
        return VStack(alignment: .leading, spacing: Atelier.gap) {
            if !ownHeader { newHeader }
            if monitorRow {
                ResourceMonitorPanel(expandsDown: true, fillsWidth: true, showsActivities: model.openDocumentId == nil)
                    .padding(.top, top).transition(.opacity)
            }
            ZStack(alignment: .topTrailing) {
                VStack(alignment: .leading, spacing: Atelier.gap) {
                    let empty = filtered.isEmpty && folderLayout.tiles.isEmpty
                    if empty && !ownHeader {
                        emptyState
                    } else {
                        ScrollViewReader { proxy in
                            let displayedSpace = space
                            ScrollView {
                                VStack(alignment: .leading, spacing: 18) {
                                // Accueil illustré : le bandeau défile avec la liste ; la recherche y reste même sans résultat.
                                if let scene { themedHeader(scene, width: width, top: monitorRow ? 0 : top) }
                                if let home { homeHeader(home, width: width, top: top).padding(.bottom, -8) }
                                if empty { emptyState.frame(minHeight: 320) }
                                // Sections « Manuels », « Livres », « Non classés » (recette 1.3.2 (61), E5) : chacune s'allonge
                                // avec ses documents, les suivantes descendent d'autant.
                                // À gauche, sous les titres : centrée (défaut), la grille s'en décalait dès que les colonnes
                                // atteignaient 220 pt (portrait ; NOxygen59, 13/12/2026).
                                LazyVGrid(columns: [Self.gridItem(home)], alignment: .leading, spacing: Self.rowSpacing(home)) {
                                    if home == nil, !folderLayout.tiles.isEmpty {
                                        // Dossiers en tête de l'espace (DEC-T5-08 : ordre alphabétique de la base).
                                        Section {
                                            ForEach(folderLayout.tiles) { tile in
                                                Button {
                                                    // Revue DeepSeek n°2 et n°13 : on entre aussi en mode sélection.
                                                    showFolder(tile.folder.id)
                                                } label: {
                                                    FolderCard(name: tile.folder.name, documents: tile.documents)
                                                }
                                                .buttonStyle(PressScale())
                                                .appContextMenu(isEnabled: !selectingHome) { folderMenu(tile.folder) }
                                                // Revue DeepSeek n°14 : gérer le dossier sans appui long (VoiceOver).
                                                .accessibilityAction(named: Text("Renommer")) { askRename(tile.folder) }
                                                .accessibilityAction(named: Text("Supprimer le dossier")) { deletingFolder = tile.folder }
                                            }
                                        } header: {
                                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                                AtelierLabel(String(localized: "Dossiers"), tint: Atelier.Tint.read)
                                                Text("\(folderLayout.tiles.count)").font(Atelier.mono).foregroundStyle(Atelier.textTertiary)
                                                Spacer()
                                            }
                                            .padding(.top, 8)
                                        }
                                    }
                                    ForEach(sections, id: \.title) { section in
                                        Section {
                                            ForEach(section.documents.ranked) { item in
                                                rankedCard(item.document, index: item.index, home: home, columns: columns)
                                            }
                                        } header: {
                                            // Une seule catégorie : le titre de la liste suffit aux accueils à mise en page propre.
                                            if home == nil || sections.count > 1 {
                                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                                AtelierLabel(section.title, tint: space == .manga ? Atelier.Tint.japanese : section.category == .textbook ? Atelier.Tint.read
                                                             : section.category == .book ? Atelier.Tint.annotate : Atelier.textTertiary)
                                                Text("\(section.documents.count)").font(Atelier.mono).foregroundStyle(Atelier.textTertiary)
                                                Spacer()
                                            }
                                            .padding(.top, 8)
                                            }
                                        }
                                    }
                                }
                                .environment(\.homeLook, home)
                                .modifier(HomeGridRoom(home: home))
                                .padding(.vertical, 6)
                                .background(GeometryReader { grid in
                                    Color.clear.preference(key: LibraryCardPositions.self,
                                        value: [Self.gridPosition: grid.frame(in: .named("library-grid"))])
                                })
                                }
                                // Place des cartes du bas sous le dernier livre.
                                .padding(.bottom, bottomRoom(scene: scene, home: home, hasSide: hasSide))
                                .background(GeometryReader { page in
                                    Color.clear.preference(key: LibraryCardPositions.self,
                                        value: [Self.pagePosition: page.frame(in: .named("library-grid"))])
                                })
                                // Le défilement coupe à son bord : place pour l'ombre des couvertures, reprise dehors.
                                .padding(.horizontal, room)
                            }
                            .coordinateSpace(name: "library-grid")
                            .padding(.horizontal, -room)
                            .id(PersonalPadLibrary.isAvailable ? displayedSpace.rawValue : "")
                            .onAppear {
                                if let anchor = scrollAnchors[displayedSpace], filtered.contains(where: { $0.id == anchor }) {
                                    proxy.scrollTo(LibraryCardRenderIdentity(
                                        documentId: anchor,
                                        category: filtered.first(where: { $0.id == anchor })?.category,
                                        selecting: selectingHome, manga: displayedSpace == .manga,
                                        selected: selectingHome && batch.selected.contains(anchor)), anchor: .top)
                                }
                            }
                            .onPreferenceChange(LibraryCardPositions.self) { frames in
                                guard space == displayedSpace else { return }
                                if tracksScroll, let page = frames[Self.pagePosition] {
                                    let scrolled = page.minY < -30
                                    if scrolled != homeScroll.hidden { homeScroll.hidden = scrolled }
                                }
                                // Tout en haut : rien à retrouver. Revenir sur la première carte cacherait son titre de section.
                                if let grid = frames[Self.gridPosition], grid.minY > -1 {
                                    scrollAnchors[displayedSpace] = nil
                                    return
                                }
                                let first = frames.filter { $0.key != Self.gridPosition && $0.key != Self.pagePosition && $0.value.maxY > 0 }.min { lhs, rhs in
                                    lhs.value.minY == rhs.value.minY ? lhs.value.minX < rhs.value.minX : lhs.value.minY < rhs.value.minY
                                }
                                if let first, scrollAnchors[displayedSpace] != first.key {
                                    scrollAnchors[displayedSpace] = first.key
                                }
                            }
                        }
                        if selectingHome { selectionBar.atelierPanel(radius: 18).padding(.bottom, ownHeader ? 24 : 0) }
                    }
                }
                // Moniteur déroulé : les documents s'arrêtent avant lui.
                .padding(.trailing, monitorColumn ? Self.monitorWidth + Atelier.gap : 0)
                // La liste prend sa nouvelle largeur d'un coup : animée, toute la grille se recalculait à chaque image
                // et le défilement saccadait pendant l'animation (recette 1.3.2 (65), point 6). Seul le moniteur s'anime.
                .transaction { $0.animation = nil }
                .overlay(alignment: .bottom) {
                    if !usesSession {
                        if let home, home.hasDock, showsHomeCards { homeDock(home, width: width).modifier(HidesOnScroll(scroll: homeScroll)) }
                        if let scene, showsHomeCards {
                            HomeDock(scene: scene, documents: resumeItems, reviewCount: space == .manga ? nil : review.counts.total,
                                     width: width, review: { reviewing = .all })
                                .padding(.horizontal, 6).padding(.bottom, 34)
                                .modifier(HidesOnScroll(scroll: homeScroll))
                        }
                    }
                }
                if monitorColumn {
                    ResourceMonitorPanel(expandsDown: true, fillsWidth: true, showsActivities: model.openDocumentId == nil)
                        .frame(width: Self.monitorWidth)
                        .transition(reduceMotion ? .opacity
                                    : .asymmetric(insertion: .opacity.combined(with: .offset(x: 24)),
                                                  removal: .opacity.combined(with: .offset(x: 24))))
                }
            }
            // Ressort amorti sans rebond, un peu plus long (recette 1.3.2 (64), point 7 : transition trop sèche), pour
            // l'entrée, la sortie et le déroulé du moniteur.
            .animation(Self.monitorAnimation(reduceMotion), value: monitorVisible && monitorDetailed)
            .animation(Self.monitorAnimation(reduceMotion), value: monitorVisible)
        }
        .padding(.horizontal, 6)
        // Dossiers (PLAN-T5-001, E2) : nom d'un nouveau dossier (avec les documents à y ranger) ou nouveau nom.
        // Recette 1.5.7 (2.1) : l'alerte système d'iOS 16 n'affichait pas le bouton de validation (grisé au départ, jamais
        // remis à jour) ; fenêtre de l'app à la place, demandée par NOxygen59.
        .appSheet(isPresented: Binding(get: { folderNaming != nil }, set: { if !$0 { folderNaming = nil } }), size: .compact) {
            FolderNameSheet(title: folderNaming?.title ?? "", name: $folderName,
                            confirm: folderNaming.map { if case .rename = $0 { return String(localized: "Renommer") }
                                                        return String(localized: "Créer") } ?? "",
                            cancel: { folderNaming = nil }) {
                switch folderNaming {
                case .create(let moving):
                    model.createFolder(named: folderName, in: LibraryFolderLayout.commonSpace(of: moving) ?? space,
                                       moving: moving.map(\.id))
                case .rename(let folder): model.renameFolder(folder, to: folderName)
                case nil: break
                }
                folderNaming = nil
            }
        }
        .appAlert("Supprimer ce dossier ?", isPresented: Binding(get: { deletingFolder != nil },
                                                              set: { if !$0 { deletingFolder = nil } })) {
            Button("Annuler", role: .cancel) { deletingFolder = nil }
            Button("Supprimer le dossier", role: .destructive) {
                if let deletingFolder { model.deleteFolder(deletingFolder) }
                deletingFolder = nil
            }
        } message: {
            Text("« \(deletingFolder?.name ?? "") » disparaît. Ses documents restent dans la bibliothèque, dans leur section habituelle.")
        }
    }

    /// Carte d'un document, sur l'accueil (`folderId` : `nil`) ou dans le panneau d'un dossier : la sélection n'agit que là
    /// où elle est ouverte.
    @ViewBuilder
    private func documentCard(_ document: LibraryDocument, folderId: String? = nil) -> some View {
        let selecting = self.selecting && currentFolder?.id == folderId
        Button {
            if selecting { batch.toggle(document.id) } else { model.openDocumentId = document.id }
        } label: {
            DocumentCard(document: document)
        }
        .buttonStyle(PressScale())
        .id(LibraryCardRenderIdentity(documentId: document.id,
                                      category: document.category,
                                      selecting: selecting,
                                      manga: document.isInMangaSpace,
                                      folderId: folderId,
                                      selected: selecting && batch.selected.contains(document.id)))
        // La catégorie appartient à l'état courant de la bibliothèque. En la
        // dessinant au-dessus du bouton, elle n'est plus retenue dans l'ancien
        // rendu interne de la carte après l'import.
        .overlay(alignment: .topLeading) {
            if document.isInMangaSpace {
                // Format fixe pour un .cbz ; simple rangement pour un PDF.
                mangaMark(archive: document.isComicArchive).modifier(HomeMarkInset(leading: true)).allowsHitTesting(false)
            } else if let category = document.category, studyCategoriesDiffer {
                categoryMark(category).modifier(HomeMarkInset(leading: true, hiddenInList: true)).allowsHitTesting(false)
            }
        }
        // L'indicateur reste au-dessus du bouton lui-même. Dans le contenu du
        // bouton, SwiftUI pouvait le masquer jusqu'à la reconstruction de la
        // bibliothèque après un redémarrage (constaté sur iPad, 30/10/2026).
        .overlay(alignment: .topTrailing) {
            if selecting {
                // Sous l'icône Drive, comme « Ouvert » (relecture Codex de 9d75ac3).
                selectionMark(batch.selected.contains(document.id)).modifier(DriveMarkOffset(drive: document.driveFileId != nil, base: 0))
                    .modifier(HomeMarkInset(leading: false)).allowsHitTesting(false)
            }
        }
        // Nouvelle présentation : repère des livres déjà ouverts (onglet) ou proposés dans « Reprendre ».
        .overlay(alignment: .topTrailing) {
            if !selecting { resumeMark(document).modifier(HomeMarkInset(leading: false)).allowsHitTesting(false) }
        }
        .background {
            // Le panneau n'a pas de place à retrouver.
            if PersonalPadLibrary.isAvailable, folderId == nil {
                GeometryReader { card in
                    Color.clear.preference(key: LibraryCardPositions.self,
                        value: [document.id: card.frame(in: .named("library-grid"))])
                }
            }
        }
        .appContextMenu(isEnabled: !selecting) { menu(for: document) }
    }

    @ViewBuilder
    private func resumeMark(_ document: LibraryDocument) -> some View {
        if model.tabs.ids.contains(document.id) {
            OpenMark()
                .modifier(DriveMarkOffset(drive: document.driveFileId != nil)).padding(.trailing, 8)
                .accessibilityLabel("Ouvert dans un onglet")
        } else if ResumeRow.documents(tabs: model.tabs.ids, all: model.documents,
                                      manga: document.isInMangaSpace).contains(where: { $0.id == document.id }) {
            Image(systemName: "play.fill").font(Atelier.font(10, weight: .bold))
                .frame(width: 24, height: 24)
                .foregroundStyle(NewLayoutInk.accent)
                .background(Atelier.surface, in: Circle())
                .modifier(DriveMarkOffset(drive: document.driveFileId != nil)).padding(.trailing, 8)
                .accessibilityLabel("Dans Reprendre")
        }
    }

    // MARK: Dossier ouvert

    /// Panneau du dossier ouvert, posé sur l'accueil comme le tableau de bord : l'accueil dessous garde sa place et son
    /// défilement. Hors de `main`, dont la liste coupe toute animation.
    private func folderLayer(home: HomeLook?, width: CGFloat, top: CGFloat) -> some View {
        ZStack {
            if let folder = currentFolder {
                Atelier.scrim.opacity(0.35).ignoresSafeArea()
                    .onTapGesture { showFolder(nil) }
                    .accessibilityLabel(Text("Fermer le dossier"))
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)
                folderPanel(folder, home: home, width: min(1040, width - 72))
                    // Sous la barre commune, que le voile couvre.
                    .padding(.horizontal, 36).padding(.top, top + 10).padding(.bottom, 28)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.9), value: currentFolder?.id)
        // Dossier supprimé ou parti pendant qu'il est ouvert : la sélection part avec lui, et il ne se rouvre pas seul.
        .onChange(of: currentFolder?.id) { if $0 == nil, openFolderId != nil { showFolder(nil) } }
    }

    private func folderPanel(_ folder: LibraryFolder, home: HomeLook?, width: CGFloat) -> some View {
        let documents = currentFolderDocuments
        let shape = RoundedRectangle(cornerRadius: Self.dashboardRadius, style: .continuous)
        return VStack(spacing: 0) {
            folderHeader(folder, count: documents.count)
            Divider()
            FittedScroll {
                if documents.isEmpty {
                    emptyFolder
                } else {
                    folderGrid(documents, folderId: folder.id, home: home, width: width)
                }
            }
            if selecting {
                Divider()
                selectionBar.padding(.horizontal, 8).background(Atelier.surface)
            }
        }
        .frame(maxWidth: 1040)
        .background(Atelier.canvas)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Atelier.hairline, lineWidth: Atelier.border(1)).allowsHitTesting(false))
        .atelierShapeShadow(shape, opacity: 0.35, radius: 30, y: 12)
        .accessibilityAddTraits(.isModal)
    }

    /// Nom, nombre, sélection, gestion du dossier et fermeture.
    private func folderHeader(_ folder: LibraryFolder, count: Int) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: folder.name).font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(count == 1 ? String(localized: "1 document") : String(localized: "\(count) documents"))
                .font(Atelier.mono).foregroundStyle(Atelier.textTertiary).fixedSize()
            Spacer(minLength: 8)
            // Dossier vidé pendant la sélection : « Terminé » reste, sinon on n'en sortirait plus.
            if count > 0 || selecting {
                Button(selecting ? String(localized: "Terminé") : String(localized: "Sélectionner"), action: toggleSelecting)
                    .buttonStyle(.bordered).font(Atelier.font(15, weight: .semibold)).fixedSize()
            }
            Menu { folderMenu(folder) } label: {
                Image(systemName: "ellipsis").font(Atelier.font(18, weight: .semibold))
                    .frame(width: 44, height: 44).foregroundStyle(Atelier.textPrimary)
                    .background(Atelier.surfaceHigh, in: Circle())
            }
            .accessibilityLabel(String(localized: "Gérer le dossier"))
            NewLayoutIconButton(icon: "xmark", label: String(localized: "Fermer"), filled: true, size: 44) { showFolder(nil) }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 10)
        .background(Atelier.surface)
    }

    /// Mêmes cartes ou lignes que l'accueil du thème, sans ses décors de marge (timbres de « Corbeau », arbre d'« Aquarelle »).
    private func folderGrid(_ documents: [LibraryDocument], folderId: String, home: HomeLook?, width: CGFloat) -> some View {
        // `columns` compte la largeur d'une page, marges comprises ; ici elles font 24 pt.
        let columns = Self.columns(home, width: width - 48 + 2 * HomeLook.margin)
        // Quatre cartes par ligne dans les deux orientations (maquette).
        let column = home == nil ? GridItem(.adaptive(minimum: 200, maximum: 240), spacing: 22) : Self.gridItem(home)
        return LazyVGrid(columns: [column], alignment: .leading, spacing: Self.rowSpacing(home)) {
            // Rang et vague comme à la racine (relecture Codex de 19dfd5a).
            ForEach(documents.ranked) { item in
                rankedCard(item.document, index: item.index, home: home, columns: columns, folderId: folderId)
            }
        }
        .environment(\.homeLook, home)
        .modifier(HomeGridRoom(home: home == .tokyo || home == .sceau ? home : nil))
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 26)
    }

    private var emptyFolder: some View {
        VStack(spacing: 6) {
            Image(systemName: "folder").font(Atelier.font(50)).foregroundStyle(Atelier.textTertiary).padding(.bottom, 6)
            Text(isFiltering ? String(localized: "Aucun document de ce dossier ne correspond au filtre.") : String(localized: "Dossier vide"))
                .font(Atelier.font(18, weight: .bold)).foregroundStyle(Atelier.textPrimary)
            if !isFiltering {
                Text("Pour y ranger un document : appui long sur sa carte, puis Organiser → « Déplacer vers… ». Ou « Sélectionner », puis « Déplacer ».")
                    .font(Atelier.font(16)).foregroundStyle(Atelier.textSecondary)
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 430)
        .padding(30).frame(maxWidth: .infinity, minHeight: 260)
    }

    /// Renommer ou supprimer un dossier (la suppression demande confirmation ; les documents restent).
    @ViewBuilder
    private func folderMenu(_ folder: LibraryFolder) -> some View {
        // Revue DeepSeek n°4 : après la fermeture du menu d'appui long (0,35 s, comme les autres fenêtres de
        // l'accueil), sinon iOS peut ignorer la fenêtre.
        Button { afterMenu { askRename(folder) } } label: { Label("Renommer", systemImage: "pencil") }
        Button(role: .destructive) { afterMenu { deletingFolder = folder } } label: { Label("Supprimer le dossier", systemImage: "folder.badge.minus") }
    }

    private func askRename(_ folder: LibraryFolder) {
        folderName = folder.name
        folderNaming = .rename(folder)
    }

    /// Présente une fenêtre une fois le menu contextuel refermé.
    private func afterMenu(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    /// « Déplacer vers… » : dossiers de l'espace des documents, nouveau dossier, ou sortie du dossier. Une sélection qui
    /// mélange les deux espaces ne propose que la sortie (un dossier appartient à un seul espace, DEC-T5-02).
    @ViewBuilder
    private func moveMenuItems(_ documents: [LibraryDocument]) -> some View {
        let current = Set(documents.compactMap { model.folders.membership[$0.id] })
        if let common = LibraryFolderLayout.commonSpace(of: documents) {
            ForEach(model.folders.folders(in: common.rawValue)) { folder in
                Button { model.move(documents, to: folder) } label: { shelfLabel(folder.name, on: current == [folder.id]) }
            }
            Button {
                afterMenu {
                    folderName = ""
                    folderNaming = .create(moving: documents)
                }
            } label: { Label("Nouveau dossier…", systemImage: "folder.badge.plus") }
        }
        if !current.isEmpty {
            Button { model.move(documents, to: nil) } label: { Label("Sortir du dossier", systemImage: "arrow.up.forward.square") }
        }
    }

    /// Faux quand tous les livres de l'espace ont la même catégorie : la pastille n'apprend alors rien et cache le haut
    /// de la page (NOxygen59, 13/12/2026). Compte tout l'espace, pas le filtre affiché, pour ne pas clignoter en cherchant.
    private var studyCategoriesDiffer: Bool {
        let books = model.documents.lazy.filter { !$0.isInMangaSpace }
        guard let first = books.first else { return false }
        return books.contains { $0.category != first.category }
    }

    /// Pastille Livre/Manuel, rendue par la grille depuis la catégorie publiée la plus récente.
    private func categoryMark(_ category: DocumentCategory) -> some View {
        Text(category.title).font(Atelier.font(11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(Atelier.onAccentInk.opacity(0.8))
            .background(category == .textbook ? Atelier.Tint.read : Atelier.Tint.annotate, in: Capsule())
            .padding(8)
    }

    private func mangaMark(archive: Bool) -> some View {
        Text(archive ? String(localized: "CBZ · expérimental") : String(localized: "Manga")).font(Atelier.font(11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(Atelier.onAccentInk.opacity(0.8))
            .background(Atelier.Tint.japanese, in: Capsule())
            .padding(8)
    }

    /// Case de sélection sur la couverture.
    private func selectionMark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(Atelier.font(26, weight: .semibold))
            .foregroundStyle(on ? Atelier.Tint.annotate : Atelier.textPrimary)
            .background(Circle().fill(Atelier.surface.opacity(0.8)))
            .padding(10)
            .accessibilityLabel(on ? String(localized: "Sélectionné") : String(localized: "Non sélectionné"))
    }

    /// Barre de la sélection : déplacer, exporter, tout sélectionner, supprimer (première des deux confirmations).
    private var selectionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { selectionCount; Spacer(); selectionActions }
            VStack(alignment: .leading, spacing: 8) {
                selectionCount
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 12) { selectionActions } }
            }
        }
        .padding(12)
        // Revue Codex après 1.5.6 (P2 n°1) : la sélection suit ce qui est affiché (déplacement, dossier ouvert).
        .onChange(of: visibleDocuments.map(\.id)) { ids in batch.keepOnly(Set(ids)) }
    }

    private var selectionCount: some View {
        Text("\(batch.selected.count) sélectionné\(batch.selected.count > 1 ? "s" : "")")
            .font(Atelier.font(14, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
    }

    @ViewBuilder private var selectionActions: some View {
        // Propre à l'espace Manga : le CBZ reste en place, le PDF créé a l'OCR.
        if space == .manga, !selectedComics.isEmpty {
            Button("Convertir en PDF (\(selectedComics.count))") {
                convertingComics = selectedComics
                showConvertConfirmation = true
            }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
        }
        if currentFolder != nil {
            Button {
                model.move(model.documents.filter { batch.selected.contains($0.id) }, to: nil)
                toggleSelecting()
            } label: { Label("Sortir du dossier", systemImage: "arrow.up.forward.square") }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
                .disabled(batch.selected.isEmpty)
        }
        Menu {
            moveMenuItems(model.documents.filter { batch.selected.contains($0.id) })
        } label: {
            Label("Déplacer", systemImage: "folder")
                .font(Atelier.font(15, weight: .semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .foregroundStyle(Atelier.onAccentInk.opacity(0.85))
                .background(Atelier.Tint.read, in: RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous))
        }
        .disabled(batch.selected.isEmpty)
        Button {
            let chosen = exportableSelection
            // Un seul document : sa feuille habituelle, avec le choix des pages.
            if chosen.count == 1 { exporting = chosen[0] } else { exportingBatch = ExportBatch(documents: chosen, skipped: batch.selected.count - chosen.count) }
        } label: { Label("Exporter", systemImage: "square.and.arrow.up") }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
            .disabled(exportableSelection.isEmpty)
        Button("Tout sélectionner") {
            let comics = DocumentImporter.conversionOrder(visibleDocuments)
            batch.selectAll(comics.map(\.id) + visibleDocuments.filter { !$0.isComicArchive }.map(\.id))
        }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
        Button(role: .destructive) {
            batch.requestDeletion()
            showBatchFirst = batch.step == .firstConfirmation
        } label: { Label("Supprimer", systemImage: "trash") }
            .buttonStyle(AtelierButtonStyle(tint: .red))
            .disabled(batch.selected.isEmpty)
    }

    /// Documents choisis qu'on peut exporter, dans l'ordre affiché.
    private var exportableSelection: [LibraryDocument] {
        visibleDocuments.filter { batch.selected.contains($0.id) && $0.capabilities.export }
    }

    /// Titres des documents choisis (au plus 5), pour les deux questions.
    private var batchTitles: String {
        let titles = model.documents.filter { batch.selected.contains($0.id) }.map(\.title)
        let shown = titles.prefix(5).map { "« \($0) »" }.joined(separator: "\n")
        return titles.count > 5 ? shown + String(localized: "\n… et \(titles.count - 5) autre\(titles.count - 5 > 1 ? "s" : "")") : shown
    }

    private var filterTitle: String {
        switch filter {
        case .all: return String(localized: "Tous les documents")
        case .inProgress: return String(localized: "En cours")
        case .drive: return String(localized: "Depuis Google Drive")
        }
    }

    /// Un modèle de chat est là : officiel ou importé (revue R2 MODLOC E3, n°1).
    private var chatModelInstalled: Bool {
        ModelStore.shared.isInstalled(.qwen35chat4b) || !LocalModels.specs().isEmpty
    }

    @ViewBuilder
    private func menu(for document: LibraryDocument) -> some View {
        // #93 : comme les autres actions du menu, attendre qu'il soit refermé.
        Button {
            let serial = model.openRequestSerial
            afterMenu { if model.openRequestSerial == serial { model.openDocumentId = document.id } }
        } label: { Label("Ouvrir", systemImage: "book") }
        if !document.capabilities.chat || !ownerUnlocked {
            // CBZ et mangas : ni chat ni mention de lecture IA. Mode propriétaire verrouillé : chat caché (DEC-03).
        } else if chatModelInstalled, DocumentKnowledge.isReady(document) {
            Button {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ChatWindow.shared.documentId = document.id }
            } label: { Label("Discuter du livre", systemImage: "bubble.left.and.bubble.right") }
        }
        if document.capabilities.study {
            Button {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { analyzing = document }
            } label: {
                if let r = DocumentAnalysisService.shared.report(for: document.id), r.isMeasured {
                    Label("Texte du livre : fiabilité \(Int(r.reliability * 100)) %", systemImage: "doc.text.magnifyingglass")
                } else {
                    Label("Texte du livre", systemImage: "doc.text.magnifyingglass")
                }
            }
            Button {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ChatWindow.shared.loops = document.id }
            } label: { Label("Pages en boucle", systemImage: "repeat") }
        }
        // Revue DeepSeek (n°11) : même condition que « Créer des cartes de cette page » dans le lecteur (pas les CBZ).
        if document.capabilities.pageEditing {
            Button {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { cardsDocument = document }
            } label: { Label("Cartes de ce document", systemImage: "rectangle.stack") }
        }
        // P-28 E4 : le menu comptait jusqu'à 14 lignes ; ce qui sert moins souvent passe dans trois sous-menus.
        Divider()
        Menu {
            Button { afterMenu { newTitle = document.title; renaming = document } } label: { Label("Renommer", systemImage: "pencil") }
            Menu { moveMenuItems([document]) } label: { Label("Déplacer vers…", systemImage: "folder") }
            if document.capabilities.editableShelf {
                shelfPicker(for: document)
            }
        } label: { Label("Organiser", systemImage: "folder") }
        if document.capabilities.pageEditing {
            Menu {
                Button {
                    afterMenu { pageOneText = String(document.firstPageIndex + 1); settingPageOne = document }
                } label: { Label("Définir la page 1…", systemImage: "1.circle") }
                Button {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { addingPages = document }
                } label: { Label("Ajouter des pages…", systemImage: "doc.badge.plus") }
                Button {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { editingPages = PageEditTarget(document: document, page: nil) }
                } label: { Label("Supprimer des pages…", systemImage: "trash") }
            } label: { Label("Pages", systemImage: "doc.on.doc") }
        }
        if document.capabilities.export {
            Menu {
                Button {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { exporting = document }
                } label: { Label("Exporter…", systemImage: "square.and.arrow.up") }
                Button {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { exportingOvis = document }
                } label: { Label("Lectures IA…", systemImage: "doc.plaintext") }
            } label: { Label("Exporter", systemImage: "square.and.arrow.up") }
        }
        Divider()
        Button(role: .destructive) {
            // Le menu d'appui long doit finir de se fermer, sinon iOS ignore la fenêtre de confirmation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { deleting = document }
        } label: { Label("Supprimer", systemImage: "trash") }
    }

    /// Classement libre. « Manga » est un espace, pas un format : le PDF garde l'OCR et l'étude.
    private func shelfPicker(for document: LibraryDocument) -> some View {
        let manga = document.isInMangaSpace
        return Menu {
            ForEach(DocumentCategory.allCases, id: \.self) { category in
                Button {
                    model.setMangaSpace(document.id, false)
                    model.setCategory(document.id, category)
                } label: { shelfLabel(category.title, on: !manga && document.category == category) }
            }
            Button {
                model.setMangaSpace(document.id, true)
                model.setCategory(document.id, nil)
            } label: { shelfLabel(String(localized: "Manga"), on: manga) }
            Button {
                model.setMangaSpace(document.id, false)
                model.setCategory(document.id, nil)
            } label: { shelfLabel(String(localized: "Non classé"), on: !manga && document.category == nil) }
        } label: {
            Label("Catégorie", systemImage: "tag")
        }
    }

    @ViewBuilder
    private func shelfLabel(_ title: String, on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    @ViewBuilder
    private var emptyState: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { emptyLibrary } else { noSearchResult(query) }
    }

    private func noSearchResult(_ query: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass").font(Atelier.font(44)).foregroundStyle(Atelier.textTertiary)
            Text(space == .manga ? String(localized: "Aucun manga pour « \(query) »") : String(localized: "Aucun livre pour « \(query) »"))
                .font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.center)
            Button { search = "" } label: { Label("Effacer la recherche", systemImage: "xmark.circle") }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyLibrary: some View {
        VStack(spacing: 16) {
            Text("教").font(.custom("HiraMinProN-W6", size: 64)).foregroundStyle(Atelier.Tint.japanese.opacity(0.8))
            Text(space == .manga && filter == .all ? String(localized: "Aucun manga pour l'instant") : filter == .all ? String(localized: "Ta bibliothèque est vide") : String(localized: "Rien ici pour l'instant"))
                .font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary)
            Text(space == .manga ? "Importe un .cbz, ou range un PDF ici d'un appui long sur sa carte." : "Importe un cours ou un manuel en PDF, depuis Fichiers ou Google Drive.")
                .foregroundStyle(Atelier.textSecondary)
            HStack(spacing: 12) {
                Button { showImportOptions = true } label: { Label("Fichiers", systemImage: "folder") }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.cloud))
                Button { showDrive = true } label: { Label("Google Drive", systemImage: "externaldrive.badge.icloud") }
                    .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Défilement haut comme son contenu, au plus la place offerte : un dossier de trois livres n'ouvre pas un grand panneau vide.
private struct FittedScroll<Content: View>: View {
    @State private var height = CGFloat.infinity
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            content().background(GeometryReader { inside in
                Color.clear.onAppear { height = inside.size.height }
                    .onChange(of: inside.size.height) { height = $0 }
            })
        }
        .frame(maxHeight: height)
    }
}

/// Toute petite barre sous la carte du document en cours d'analyse. Vue à part : seule elle se redessine à chaque page
/// analysée, pas toute la grille. Rien du tout pour les autres documents.
private struct AnalysisProgressLine: View {
    let documentId: String
    @ObservedObject private var analysis = DocumentAnalysisService.shared

    var body: some View {
        if let progress = analysis.progress, progress.documentId == documentId {
            GeometryReader { area in
                ZStack(alignment: .leading) {
                    Capsule().fill(Atelier.Tint.ai.opacity(0.2))
                    Capsule().fill(Atelier.Tint.ai)
                        .frame(width: max(2, area.size.width * Double(progress.done) / Double(max(progress.total, 1))))
                }
            }
            .frame(height: 2)
            .accessibilityElement()
            .accessibilityLabel(Text("Analyse : \(progress.done) sur \(progress.total)"))
        }
    }
}

/// Repère « Ouvert » : capsule avec son mot sur une carte ; sur une ligne de liste, l'icône seule, dans le même rond de
/// 24 pt que « Dans Reprendre », pour ne pas couvrir le compteur de pages (relecture Codex de d5b1e56).
private struct OpenMark: View {
    @Environment(\.homeLook) private var home
    var body: some View {
        Group {
            if home?.isList == true {
                Image(systemName: "book.fill").font(Atelier.font(10, weight: .bold)).frame(width: 24, height: 24)
                    .background(NewLayoutInk.accent, in: Circle())
            } else {
                Label("Ouvert", systemImage: "book.fill").font(Atelier.font(11, weight: .bold))
                    .padding(.horizontal, 9).frame(height: 24).background(NewLayoutInk.accent, in: Capsule())
            }
        }
        .foregroundStyle(NewLayoutInk.onAccent)
    }
}

/// Repère « Ouvert » ou « Dans Reprendre » : sur une carte, il descend sous l'icône Drive du haut ; une ligne de liste
/// porte son icône Drive en bas, le repère reste en haut (relecture Codex de e94a686).
private struct DriveMarkOffset: ViewModifier {
    let drive: Bool
    /// Décalage sans icône Drive.
    var base: CGFloat = 8
    @Environment(\.homeLook) private var home
    func body(content: Content) -> some View { content.padding(.top, drive && home?.isList != true ? 46 : base) }
}

/// Repère posé sur la couverture : décalé du cadre de la carte, dans un accueil à mise en page propre.
private struct HomeMarkInset: ViewModifier {
    @Environment(\.homeLook) private var home
    let leading: Bool
    /// Les lignes de liste écrivent déjà la catégorie sous le titre.
    var hiddenInList = false
    func body(content: Content) -> some View {
        content.padding(home?.markInset(leading: leading) ?? EdgeInsets()).opacity(hiddenInList && home?.writesCategory == true ? 0 : 1)
    }
}

/// Carte de document : couverture, titre, progression façon cartouche de plan.
struct DocumentCard: View {
    @EnvironmentObject private var model: AppModel
    let document: LibraryDocument
    @State private var image: UIImage?
    @Environment(\.homeLook) private var home
    @Environment(\.homeCardIndex) private var index

    private var progress: Double {
        Double(min(document.lastPageIndex + 1, document.pageCount)) / Double(max(document.pageCount, 1))
    }

    var body: some View {
        Group {
            switch home {
            case .chrome:
                ChromeCard(document: document, image: image)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 24).padding(.bottom, 4) }
            case .vermillon:
                VermillonCard(document: document, image: image, index: index)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 14).padding(.bottom, 4) }
            case .herbier:
                HerbierCard(document: document, image: image, index: index)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 24).padding(.bottom, 6) }
            case .estampe:
                EstampeCard(document: document, image: image, index: index)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.bottom, -6) }
            case .sceau, .tokyo, .aquarelle, .corbeau:
                listRow
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 16).padding(.bottom, 4) }
            case .overdrive:
                OverdriveCard(document: document, image: image, index: index)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 24).padding(.bottom, 4) }
            case .rose:
                RoseCard(document: document, image: image, index: index)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 24).padding(.bottom, 4) }
            case .some(let look):
                ArchCard(look: look, document: document, image: image, index: index)
                    .overlay(alignment: .bottom) { AnalysisProgressLine(documentId: document.id).padding(.horizontal, 30).padding(.bottom, 4) }
            case nil: standard
            }
        }
        .modifier(CoverLoading(id: document.id, image: $image))
    }

    /// Ligne des accueils en liste.
    @ViewBuilder private var listRow: some View {
        switch home {
        case .sceau: SceauRow(document: document, image: image, index: index)
        case .tokyo: TokyoRow(document: document, image: image, index: index)
        case .aquarelle: AquarelleRow(document: document, image: image)
        default: CorbeauRow(document: document, image: image, index: index)
        }
    }

    private var standard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                if Theme.current.scene != nil {
                    StampCover(image: image)
                } else {
                // Le cadre fixe la taille ; la page entière est posée dedans, centrée, jamais coupée.
                // (Avant : `scaledToFill` dans le ZStack faisait déborder l'image hors de la case.)
                RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous).fill(Atelier.surfaceHigh)
                .aspectRatio(0.72, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView().tint(Atelier.textTertiary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous).strokeBorder(Atelier.hairline))
                .atelierShadow(opacity: 0.5, radius: 12, y: 8)
                }
                if document.driveFileId != nil {
                    Image(systemName: "externaldrive.badge.icloud")
                        .font(Atelier.font(12, weight: .bold))
                        .padding(7)
                        .foregroundStyle(Atelier.onAccentInk.opacity(0.8))
                        .background(Atelier.Tint.cloud, in: Circle())
                        .padding(8)
                }
            }
            Text(document.title).font(Atelier.font(15, weight: .semibold)).lineLimit(2)
                .foregroundStyle(Atelier.textPrimary)
            HStack(spacing: 8) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Atelier.surfaceHigh)
                        Capsule().fill(Atelier.Tint.read).frame(width: max(4, g.size.width * progress))
                    }
                }
                .frame(height: 4)
                Text("\(document.pageLabel(document.lastPageIndex))/\(document.pageLabel(document.pageCount - 1))")
                    .font(Atelier.font(11, weight: .semibold, design: .monospaced)).foregroundStyle(Atelier.textTertiary)
            }
            AnalysisProgressLine(documentId: document.id)
        }
    }
}

/// Questions de la conversion des CBZ. À part : la vue de l'accueil porte déjà trop de fenêtres pour le compilateur.
private struct ComicConversionAlerts: ViewModifier {
    @EnvironmentObject private var model: AppModel
    let comics: [LibraryDocument]
    let sizeText: String
    @Binding var confirming: Bool
    let started: () -> Void

    func body(content: Content) -> some View {
        content
            .appAlert("Convertir \(comics.count) CBZ en PDF ?", isPresented: $confirming) {
                Button("Convertir") {
                    model.convertComics(comics)
                    started()
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Un PDF par CBZ, avec les fonctions OCR de l'app. Les CBZ restent en place. Place nécessaire : environ \(sizeText).")
            }
            .appAlert("Mettre \(model.convertedComics.count) CBZ à la corbeille ?", isPresented: Binding(
                get: { !model.convertedComics.isEmpty }, set: { if !$0 { model.convertedComics = [] } })) {
                Button("Mettre à la corbeille", role: .destructive) {
                    model.convertedComics.forEach(model.moveToTrash)
                    model.convertedComics = []
                }
                Button("Garder", role: .cancel) { model.convertedComics = [] }
            } message: {
                Text("Leur conversion a réussi. Le PDF garde sa propre progression, et les CBZ restent récupérables dans la corbeille.")
            }
    }
}

struct ImportBanner: View {
    let progress: AppModel.ImportProgress
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Atelier.Tint.cloud)
            VStack(alignment: .leading) {
                Text(progress.isConversion ? String(localized: "Conversion \(progress.done + 1) / \(progress.total)")
                     : String(localized: "Import \(progress.done + 1) / \(progress.total)")).font(.subheadline.bold())
                Text(progress.currentName).font(.caption).foregroundStyle(Atelier.textSecondary).lineLimit(1)
            }
            if progress.isConversion { Button("Annuler", action: cancel).font(.subheadline.weight(.semibold)).buttonStyle(.bordered) }
        }
        .foregroundStyle(Atelier.textPrimary)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .atelierPanel(radius: 24)
    }
}

private struct LibraryCardPositions: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Fenêtre de nom d'un dossier de l'accueil (PLAN-T5-001, E2).
/// Nom d'un dossier (créer ou renommer) dans une fenêtre de l'app (recette 1.5.7, 2.1) : champ prêt à taper, bouton de
/// validation actif dès qu'un nom est écrit, « Entrée » valide aussi.
struct FolderNameSheet: View {
    let title: String
    @Binding var name: String
    let confirm: String
    let cancel: () -> Void
    let done: () -> Void
    @FocusState private var focused: Bool

    private var valid: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            ThemedForm {
                TextField("Nom du dossier", text: $name)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { if valid { done() } }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button(confirm, action: done).disabled(!valid) }
            }
            // Revue D-07 (n°2) : le focus demandé pendant l'animation d'ouverture est perdu sur iOS 16 ; on attend sa fin.
            .task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                focused = true
            }
        }
    }
}

enum FolderNaming {
    /// Nouveau dossier ; les documents donnés y sont rangés tout de suite (« Déplacer vers → Nouveau dossier… »).
    case create(moving: [LibraryDocument])
    case rename(LibraryFolder)

    var title: String {
        switch self {
        case .create: return String(localized: "Nouveau dossier")
        case .rename: return String(localized: "Renommer le dossier")
        }
    }
}

/// Tuile d'un dossier sur l'accueil : même gabarit qu'une carte de document, avec les couvertures des premiers
/// documents en éventail (PLAN-T5-001, E2).
struct FolderCard: View {
    let name: String
    let documents: [LibraryDocument]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous).fill(Atelier.surfaceHigh)
                .aspectRatio(0.72, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    if documents.isEmpty {
                        Image(systemName: "folder").font(Atelier.font(44)).foregroundStyle(Atelier.Tint.read)
                    } else {
                        ZStack {
                            ForEach(Array(documents.prefix(3).enumerated().reversed()), id: \.element.id) { index, document in
                                FolderCover(document: document)
                                    .padding(22)
                                    .rotationEffect(.degrees(Double(index) * -5))
                                    .offset(x: CGFloat(index) * -6, y: CGFloat(index) * 4)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "folder.fill").font(Atelier.font(15, weight: .bold))
                        .padding(8)
                        .foregroundStyle(Atelier.onAccentInk.opacity(0.85))
                        .background(Atelier.Tint.read, in: Circle())
                        .padding(8)
                }
                .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous).strokeBorder(Atelier.hairline))
                // Nouvelle présentation (maquette E3) : onglet de chemise, pour distinguer un dossier d'un document.
                .overlay(alignment: .topLeading) {
                    UnevenRoundedRectangleShim(radius: Atelier.corner(8))
                        .fill(NewLayoutInk.accent.opacity(0.85))
                        .frame(width: 70, height: 12)
                        .padding(.leading, 14)
                        .accessibilityHidden(true)
                }
            Text(name).font(Atelier.font(15, weight: .semibold)).lineLimit(2)
                .foregroundStyle(Atelier.textPrimary)
            Text(documents.count == 1 ? String(localized: "1 document") : String(localized: "\(documents.count) documents"))
                .font(Atelier.font(11, weight: .semibold, design: .monospaced)).foregroundStyle(Atelier.textTertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(documents.count == 1 ? String(localized: "Dossier \(name), 1 document")
                            : String(localized: "Dossier \(name), \(documents.count) documents"))
    }
}

/// Couverture réduite d'un document dans une tuile de dossier. Revue DeepSeek n°3 : le cache mémoire seul restait
/// vide au lancement (un document rangé n'a plus de carte à l'accueil) ; la vignette passe donc par le même chemin que
/// `DocumentCard` (même largeur 400, donc même entrée de cache, rendue au plus une fois). Trois au plus par dossier.
private struct FolderCover: View {
    @EnvironmentObject private var model: AppModel
    let document: LibraryDocument
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: Atelier.corner(6), style: .continuous).fill(Atelier.surface)
            }
        }
        .modifier(CoverLoading(id: document.id, image: $image))
    }
}
