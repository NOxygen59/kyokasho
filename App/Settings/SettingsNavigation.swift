// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI

/// Les liens et la recherche partagent le même catalogue : aucun outil ne disparaît dans les sous-pages.
enum SettingsArea: String, Identifiable {
    case general, reading, aiText, japaneseReview, data, help
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return String(localized: "Général")
        case .reading: return String(localized: "Lecture")
        case .aiText: return String(localized: "IA et texte des pages")
        case .japaneseReview: return String(localized: "Japonais et révision")
        case .data: return String(localized: "Données")
        case .help: return String(localized: "Aide")
        }
    }
    var subtitle: String {
        switch self {
        case .general:
            #if targetEnvironment(macCatalyst)
            return String(localized: "Apparence, visite et nouveautés")
            #else
            return String(localized: "Apparence, icône, visite et nouveautés")
            #endif
        case .reading: return String(localized: "Pages, gestes, fenêtre OCR et Apple Pencil")
        case .aiText: return String(localized: "Modèles, reconnaissance OCR et traduction")
        case .japaneseReview: return String(localized: "Dictionnaires, lexique et cartes de révision")
        case .data: return String(localized: "Sauvegarde, stockage et Google Drive")
        case .help: return String(localized: "Diagnostic, version, mises à jour et crédits")
        }
    }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .reading: return "book"
        case .aiText: return "text.viewfinder"
        case .japaneseReview: return "character.book.closed.ja"
        case .data: return "externaldrive"
        case .help: return "questionmark.circle"
        }
    }
    var tint: Color {
        switch self {
        case .general: return Atelier.Tint.annotate
        case .reading: return Atelier.Tint.read
        case .aiText: return Atelier.Tint.ai
        case .japaneseReview: return Atelier.Tint.japanese
        case .data: return Atelier.Tint.cloud
        case .help: return Atelier.Tint.annotate
        }
    }
    var routes: [SettingsRoute] {
        switch self {
        case .general: return [.theme, .appIcon, .intro].filter(\.isAvailable)
        case .reading: return [.reading, .panel, .pencil]
        case .aiText: return [.models, .ocr, .translation]
        case .japaneseReview: return [.dictionaries, .lexicon, .cards]
        case .data: return [.backup, .storage, .drive, .online]
        case .help: return [.diagnostics, .performance, .contributors, .about]
        }
    }
}

enum SettingsRoute: String, Identifiable, CaseIterable {
    /// Mac : pas d'icônes alternatives (le système les refuse), la page est retirée des Réglages et de la recherche.
    var isAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        return self != .appIcon
        #else
        return true
        #endif
    }

    case theme, appIcon, intro, reading, panel, pencil, models, ocr, translation, dictionaries, lexicon, cards, backup, storage, drive, online, diagnostics, performance, contributors, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .theme: return String(localized: "Thèmes et couleurs")
        case .appIcon: return String(localized: "Icône de l'app")
        case .intro: return String(localized: "Visite guidée et nouveautés")
        case .reading: return String(localized: "Pages et gestes")
        case .panel: return String(localized: "Fenêtre texte OCR")
        case .pencil: return String(localized: "Apple Pencil et annotations")
        case .dictionaries: return String(localized: "Dictionnaires")
        case .lexicon: return String(localized: "Lexique personnel")
        case .ocr: return String(localized: "Reconnaître le texte des pages")
        case .translation: return String(localized: "Traduction en ligne")
        case .models: return String(localized: "IA et outils hors ligne")
        case .cards: return String(localized: "Cartes de révision")
        case .storage: return String(localized: "Espace de stockage")
        case .backup: return String(localized: "Sauvegarde")
        case .drive: return String(localized: "Google Drive")
        case .online: return String(localized: "Ce qui part en ligne")
        case .diagnostics: return String(localized: "Aide au diagnostic")
        case .performance: return String(localized: "Performances")
        case .contributors: return String(localized: "Contributeurs")
        case .about: return String(localized: "À propos et mises à jour")
        }
    }
    var subtitle: String {
        switch self {
        case .theme: return String(localized: "Choisir l'ambiance et les motifs de fond")
        case .appIcon: return String(localized: "Choisir l'apparence de Kyōkasho sur l'écran d'accueil")
        case .intro: return String(localized: "Revoir la visite, les nouveautés et l'historique")
        case .reading: return String(localized: "Une ou deux pages, sens de lecture et zoom")
        case .panel: return String(localized: "Choisir sa position et conserver le zoom du livre")
        case .pencil: return String(localized: "Dessiner, surligner ou chercher un mot avec le Pencil")
        case .dictionaries: return String(localized: "Ajouter les dictionnaires des fiches de mots")
        case .lexicon: return String(localized: "Tes termes, leurs lectures et leurs sens")
        case .ocr: return String(localized: "Lecture automatique des scans et options OCR")
        case .translation: return String(localized: "Configurer DeepL pour les traductions à la demande")
        case .models: return String(localized: "Voir les outils conseillés et gérer leurs téléchargements")
        case .cards: return String(localized: "Rythme de révision, modèles de cartes et export Anki")
        case .storage: return String(localized: "Voir ce qui prend de la place et nettoyer les caches")
        case .backup: return String(localized: "Sauvegarder toute la bibliothèque dans un dossier de Fichiers")
        case .drive: return String(localized: "Connecter ton compte pour retrouver tes fichiers")
        case .online: return String(localized: "Ce qui reste sur l'iPad et ce qui utilise Internet")
        case .diagnostics: return String(localized: "Journal d'erreurs et suivi de la mémoire")
        case .performance: return String(localized: "Processeur et mémoire de l'app, jour par jour")
        case .contributors: return String(localized: "Qui a aidé à faire l'app, et à quoi")
        case .about: return String(localized: "Version de l'app, GitHub et crédits")
        }
    }
    var keywords: String {
        switch self {
        case .theme: return String(localized: "apparence couleur sombre motifs fond langue")
        case .appIcon: return String(localized: "apparence icone logo accueil ivoire bleu nuit jade anthracite")
        case .intro: return String(localized: "visite guidee nouveautes versions historique découvrir")
        case .reading: return String(localized: "double page portrait paysage marges rognage navigation défilement préchargement aperçus miniatures")
        case .panel: return String(localized: "panneau étude fixe ancré flottant détacher texte OCR zoom")
        case .pencil: return String(localized: "stylet doigt dessin encre notes")
        case .dictionaries: return String(localized: "Yomitan vocabulaire kanji fiches")
        case .lexicon: return String(localized: "glossaire domaine mots personnels")
        case .ocr: return String(localized: "OCR kit moteur scans Vision NDLOCR PP-OCR Ovis lecture IA automatique cache furigana")
        case .translation: return String(localized: "DeepL français traduction internet")
        case .models: return String(localized: "IA locale modèles OvisOCR Qwen GLM MeCab UniDic téléchargement chat furigana nettoyage netteté")
        case .cards: return String(localized: "Anki révisions cartes FSRS export")
        case .storage: return String(localized: "cache place disque mémoire fichiers")
        case .backup: return String(localized: "sauvegarde restauration copie dossier fichiers icloud drive")
        case .drive: return String(localized: "Google Drive compte connexion import")
        case .online: return String(localized: "internet réseau vie privée confidentialité hors ligne")
        case .diagnostics: return String(localized: "diagnostic bugs journal erreurs moniteur CPU RAM FPS performance banc essai OCR")
        case .performance: return String(localized: "performance processeur mémoire CPU RAM FPS pics lenteur mesures")
        case .contributors: return String(localized: "personnes artistes merci remerciements crédits auteurs IA")
        case .about: return String(localized: "GitHub compte connexion version mise à jour installation crédits licences")
        }
    }
    func matches(_ query: String) -> Bool {
        let searchable = title + " " + subtitle + " " + keywords
        return query.split(whereSeparator: { $0.isWhitespace }).allSatisfy {
            searchable.localizedStandardContains(String($0))
        }
    }

    var icon: String {
        switch self {
        case .theme: return "paintpalette"
        case .appIcon: return "app.dashed"
        case .intro: return "sparkles"
        case .reading: return "book"
        case .panel: return "sidebar.trailing"
        case .pencil: return "pencil.tip"
        case .dictionaries: return "character.book.closed.ja"
        case .lexicon: return "text.book.closed"
        case .ocr: return "text.viewfinder"
        case .translation: return "character.bubble"
        case .models: return "shippingbox"
        case .cards: return "rectangle.stack"
        case .storage: return "internaldrive"
        case .backup: return "externaldrive.badge.checkmark"
        case .drive: return "externaldrive.badge.icloud"
        case .online: return "network"
        case .diagnostics: return "stethoscope"
        case .performance: return "cpu"
        case .contributors: return "person.2"
        case .about: return "info.circle"
        }
    }
    var tint: Color {
        switch self {
        case .theme, .appIcon, .intro, .pencil: return Atelier.Tint.annotate
        case .reading, .panel, .diagnostics, .performance: return Atelier.Tint.read
        case .dictionaries, .lexicon, .ocr, .cards: return Atelier.Tint.japanese
        case .translation, .models: return Atelier.Tint.ai
        case .storage, .backup, .drive, .online, .contributors, .about: return Atelier.Tint.cloud
        }
    }
}

struct SettingsEntryRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon).font(Atelier.font(18, weight: .medium))
                .foregroundStyle(tint).frame(width: 42, height: 42)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Atelier.corner(12)))
            VStack(alignment: .leading, spacing: 5) {
                Text(ui: title).font(.headline).foregroundStyle(Atelier.textPrimary)
                Text(ui: subtitle).font(.subheadline).foregroundStyle(Atelier.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 7)
    }
}

struct SettingsAreaView: View {
    let area: SettingsArea
    var body: some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if area == .aiText {
            AISettingsPreview()
        } else {
            standard
        }
        #else
        standard
        #endif
    }

    private var standard: some View {
        ThemedForm {
            Section {
                ForEach(area.routes) { route in SettingsRouteLink(route: route) }
            } footer: { Text(area.subtitle) }
        }
        .scrollContentBackground(.hidden)
        .background(Atelier.canvas)
        .navigationTitle(area.title)
    }
}

struct SettingsRouteLink: View {
    let route: SettingsRoute

    var body: some View {
        NavigationLink { destination } label: {
            SettingsEntryRow(icon: route.icon, title: route.title, subtitle: route.subtitle, tint: route.tint)
        }
        .listRowBackground(Atelier.surface)
    }

    @ViewBuilder private var destination: some View {
        switch route {
        case .theme: ThemePickerView()
        case .appIcon: AppIconSettingsView()
        case .intro: IntroSettingsView()
        case .reading: ReadingSettingsView()
        case .panel: StudyPanelSettingsView()
        case .pencil: AnnotationSettingsView()
        case .dictionaries: DictionaryManagerView()
        case .lexicon: DomainLexiconView()
        case .ocr: OCRSettingsView()
        case .translation: ThemedForm { TranslationSettingsSection() }.navigationTitle("Traduction en ligne")
        case .models: ModelsView()
        case .cards: ReviewSettingsView()
        case .storage: StorageUsageView()
        case .backup: BackupSettingsView()
        case .drive: DriveAccountView()
        case .online: OnlineUsageView()
        case .diagnostics: ReaderHelpSettingsView()
        case .performance: PerformanceView()
        case .contributors: ContributorsView()
        case .about: AboutView()
        }
    }
}

struct StudyPanelSettingsView: View {
    @AppStorage(StudyPanelMode.storageKey) private var mode = StudyPanelMode.docked
    @AppStorage(StudyPanelMode.restoreKey) private var restore = StudyPanelMode.docked
    @AppStorage(ReaderPDFView.preserveViewportKey) private var preserveViewport = true
    @AppStorage(StudyPanelMotion.storageKey) private var animateTransitions = true
    @AppStorage(StudyPanelMotion.stableGesturesKey) private var stablePanelGestures = true
    @AppStorage(StudyPanelMotion.leftSideKey) private var panelOnLeft = false

    var body: some View {
        ThemedForm {
            Section {
                Picker("Position", selection: $mode) {
                    Text("Fixe sur le côté").tag(StudyPanelMode.docked)
                    Text("Fenêtre déplaçable").tag(StudyPanelMode.floating)
                    Text("Plein écran").tag(StudyPanelMode.full)
                }
                Picker("Côté", selection: $panelOnLeft) {
                    Text("À droite").tag(false)
                    Text("À gauche").tag(true)
                }
            } header: { Text("Fenêtre texte OCR") } footer: {
                Text("Fixe en paysage, elle dispose de sa propre colonne, du côté choisi. En portrait, la fenêtre apparaît par-dessus la page, du même côté. Tu peux aussi changer sa position depuis les boutons de son en-tête.")
            }
            Section {
                Toggle("Animer les changements de fenêtre", isOn: $animateTransitions)
                Toggle("Stabiliser les gestes du panneau flottant", isOn: $stablePanelGestures)
                Toggle("Conserver le zoom et la position du livre", isOn: $preserveViewport)
            } footer: {
                Text("En changeant la position de la fenêtre ou en la fermant, une page zoomée conserve son grossissement et son point de lecture. Une page affichée entière s'ajuste à la place disponible. Désactive cette option pour retrouver le recalage précédent. Les transitions peuvent être coupées séparément et respectent « Réduire les animations » dans les réglages de l'iPad.")
            }
        }
        .navigationTitle("Fenêtre texte OCR")
        .onChange(of: mode) { if $0 != .minimized { restore = $0 } }
    }
}

struct ReaderHelpSettingsView: View {
    @AppStorage(ResourceMonitor.enabledKey) private var monitorEnabled = false
    @AppStorage(ResourceMonitor.shownKey) private var monitorShown = false

    /// Ce qui est vraiment à l'écran : la croix du moniteur ne change que `shownKey`, l'interrupteur restait allumé.
    private var monitorOn: Binding<Bool> {
        Binding(get: { monitorEnabled && monitorShown }, set: { monitorEnabled = $0; monitorShown = $0 })
    }

    var body: some View {
        ThemedForm {
            Section {
                Text("Un problème d'affichage ou de lecture ? Active le journal, refais l'action, puis partage-le pour qu'on puisse comprendre ce qui se passe.")
                    .font(.subheadline).foregroundStyle(Atelier.textSecondary)
            }
            DiagnosticsSection()
            Section {
                Toggle("Afficher le suivi des ressources", isOn: monitorOn)
            } header: { Text("Outil avancé") } footer: {
                Text("Suivi du processeur, de la mémoire et de la fluidité, affiché en haut, dans la bibliothèque comme dans le lecteur. La croix le ferme et éteint cet interrupteur. Utile pour observer un ralentissement.")
            }
            Section {
                NavigationLink("Banc d'essai") { BenchView() }
            } footer: {
                Text("Images + texte de référence : taux d'erreur de caractères et temps de chaque moteur.")
            }
        }.navigationTitle("Aide au diagnostic")
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// Navigation par usage. Les sections gardent leurs propres états et confirmations.
private struct AISettingsPreview: View {
    @Environment(\.locale) private var locale
    @AppStorage(OwnerMode.unlockedKey) private var ownerUnlocked = false
    private func tr(_ fr: String, _ en: String) -> String {
        locale.identifier.hasPrefix("fr") ? fr : en
    }

    private func choice<Destination: View>(_ icon: String, _ title: String, _ detail: String,
                                           @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            ThemedForm { destination() }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: {
            SettingsEntryRow(icon: icon, title: title, subtitle: detail, tint: Atelier.Tint.ai)
        }
        .listRowBackground(Atelier.surface)
    }

    var body: some View {
        ThemedForm {
            AIKitsSections {
                Section {
                    Text(verbatim: tr("Le kit de base lit les pages. Le kit IA les relit et propose des corrections, hors ligne.", "The base kit reads pages. The AI kit rereads them offline and suggests corrections."))
                    Text(verbatim: tr("Rapide utilise OvisOCR3. Complet l’inclut et ajoute PaddleOCR-VL pour les tableaux, les furigana et les colonnes verticales.", "Fast uses OvisOCR3. Full includes it and adds PaddleOCR-VL for tables, furigana and vertical columns."))
                }
                ReadingKitSection()
                Section("Réglages liés") { SettingsRouteLink(route: .ocr) }
            } translation: {
                OCRModelsSection(group: .translate)
                Section("Réglages liés") {
                    SettingsRouteLink(route: .translation)
                    if ownerUnlocked {
                        NavigationLink { AIChatSettingsView() } label: { Label("Consignes et paramètres du chat", systemImage: "slider.horizontal.3") }
                    }
                }
            }
            .listRowBackground(Atelier.surface)
            Section {
                choice("character.book.closed.ja", tr("Comprendre le japonais", "Understand Japanese"),
                       tr("Toucher un mot, lire les furigana et repérer le texte vertical.", "Look up words, read furigana and locate vertical text.")) {
                    Section {
                        Text(verbatim: tr("NDLOCR-Lite lit les colonnes japonaises. PP-OCRv5 repère les caractères à toucher. MeCab découpe les mots et précise leur prononciation.", "NDLOCR-Lite reads Japanese columns. PP-OCRv5 locates characters. MeCab splits words and improves pronunciation guides."))
                        SettingsRouteLink(route: .dictionaries)
                    }
                    MorphologySection()
                    OCRModelsSection(group: .ocr)
                }
                choice("speaker.wave.2", tr("Écouter les réponses", "Listen to replies"),
                       tr("Voix de l’iPad ou voix locale Supertonic 3.", "Use iPad voices or Supertonic 3 offline.")) {
                    OCRModelsSection(group: .voice)
                }
                choice("slider.horizontal.3", tr("Options avancées", "Advanced options"),
                       tr("Moteurs, mémoire, activité et traduction en ligne.", "Engines, memory, activity and online translation.")) {
                    Section {
                        SettingsRouteLink(route: .ocr)
                        NavigationLink { ModelsView() } label: {
                            SettingsEntryRow(icon: "slider.horizontal.3", title: tr("Tous les modèles et outils", "All models and tools"),
                                             subtitle: tr("Mémoire, activité, réglages et anciens moteurs. GLM-OCR vérifie les lignes douteuses.", "Memory, activity, settings and legacy engines. GLM-OCR checks uncertain lines."), tint: Atelier.Tint.ai)
                        }
                        SettingsRouteLink(route: .translation)
                    }
                }
                // Demande du 26/12/2026 : en dernier, les lectures par l'IA locale s'en passent.
                choice("doc.viewfinder", tr("Améliorer un scan · ancien, facultatif", "Improve a scan · deprecated, optional"),
                       tr("Nettoyer le fond et retrouver les colonnes ou les tableaux.", "Clean the background and identify columns or tables.")) {
                    Section { Text(verbatim: tr("Pour nettoyer le fond d'une page : menu « … » du lecteur, Affichage, Nettoyage des scans, sans téléchargement. PP-DocLayout et YOLO organisent le texte extrait. Tu peux garder la mise en page automatique sans téléchargement.", "To clean a page's background: reader “…” menu, Display, Scan cleanup, no download. PP-DocLayout and YOLO organise extracted text. Automatic layout works without downloads.")) }
                    OCRModelsSection(group: .layout)
                }
            } header: { Label("Aller plus loin", systemImage: "ellipsis.circle") }
        }
        .scrollContentBackground(.hidden).background(Atelier.canvas)
        .navigationTitle(SettingsArea.aiText.title)
    }
}
#endif
