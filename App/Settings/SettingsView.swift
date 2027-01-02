// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import OCRKit
import ONNXOCRKit
import ReaderCore
import SwiftUI

/// Domaines et recherche à gauche, réglages à droite : la recherche donne accès directement à chaque page.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var area = SettingsArea.general

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var matches: [SettingsRoute] {
        SettingsRoute.allCases.filter { $0.isAvailable && $0.matches(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Réglages").font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(Atelier.font(18, weight: .semibold)).foregroundStyle(Atelier.textPrimary)
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Fermer")
            }
            .padding(.leading, 20).padding(.trailing, 6).frame(height: 54)
            line.frame(height: Atelier.border(1))
            HStack(spacing: 0) {
                areas.frame(width: 300)
                line.frame(width: Atelier.border(1))
                // Une pile neuve par domaine : la page ouverte dans le précédent ne reste pas par-dessus.
                NavigationStack { if isSearching { results } else { SettingsAreaView(area: area) } }.id(isSearching ? "" : area.id)
            }
        }
        .background(Atelier.canvas)
    }

    private var line: some View { Rectangle().fill(AppStyle.current.edgeColor) }

    private var areas: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Atelier.textSecondary)
                    TextField("Chercher un réglage", text: $query).textFieldStyle(.plain).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { clearSearchField { query = "" } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Atelier.textSecondary).frame(width: 32, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Effacer")
                    }
                }
                .font(Atelier.font(16)).padding(.horizontal, 12).frame(minHeight: 44)
                .overlay { RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous).strokeBorder(Atelier.textSecondary, lineWidth: Atelier.border(1)).allowsHitTesting(false) }
                .padding(16)
                ForEach(SettingsArea.allCases) { row($0) }
            }
        }
    }

    private func row(_ item: SettingsArea) -> some View {
        let isOpen = !isSearching && item == area
        return Button {
            query = ""
            area = item
        } label: {
            HStack(spacing: 14) {
                Image(systemName: item.icon).frame(width: 26).foregroundStyle(isOpen ? Atelier.canvas : item.tint)
                Text(item.title).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .font(Atelier.font(17, weight: isOpen ? .semibold : .regular)).foregroundStyle(isOpen ? Atelier.canvas : Atelier.textPrimary)
            .padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(isOpen ? Atelier.textPrimary : Color.clear)
            .overlay(alignment: .bottom) { Rectangle().fill(Atelier.hairline).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private var results: some View {
        ThemedForm {
            Section("Résultats") {
                if matches.isEmpty {
                    Text("Aucun réglage trouvé. Essaie « zoom », « traduction » ou « stockage ».")
                        .foregroundStyle(Atelier.textSecondary)
                }
                ForEach(matches) { route in SettingsRouteLink(route: route) }
            }
        }
        .navigationTitle("Chercher un réglage").navigationBarTitleDisplayMode(.inline)
    }
}

/// Réglages → Lecture : réglages par défaut du lecteur.
struct ReadingSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(BrightnessReminder.enabledKey) private var brightnessReminder = true

    var body: some View {
        ThemedForm {
            Section {
                Text("Ces choix s'appliquent par défaut à tes livres. Un livre peut garder ses propres réglages depuis le menu « … » du lecteur.")
                    .font(.subheadline).foregroundStyle(Atelier.textSecondary)
            }
            ReaderSettingsSections(settings: $model.readerDefaults)
            #if !targetEnvironment(macCatalyst)
            Section {
                Toggle("Rappel de luminosité élevée", isOn: $brightnessReminder)
            } header: { Text("Batterie") } footer: {
                Text("Sur batterie, une bannière du lecteur prévient quand la luminosité dépasse 90 %. Elle ne change aucun réglage.")
            }
            #endif
            Section {
                NavigationLink("Options avancées") {
                    ThemedForm {
                        Section {
                            Stepper("Pages voisines : \(model.readerDefaults.preloadCount)", value: $model.readerDefaults.preloadCount, in: 0...10)
                        } header: { Text("Précharger les aperçus") } footer: {
                            Text("Prépare les miniatures voisines. Une valeur plus faible réduit le travail en arrière-plan ; 0 désactive ce préchargement.")
                        }
                    }.navigationTitle("Options de lecture")
                }
            }
        }
        .navigationTitle("Pages et gestes")
    }
}

/// Réglages → Apple Pencil et annotations.
struct AnnotationSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("pencil.lookupOption") private var pencilOption = false

    var body: some View {
        ThemedForm {
            Section {
                Toggle("Dessiner aussi au doigt", isOn: $model.drawWithFinger)
            } footer: {
                Text("Désactivé : seul l'Apple Pencil dessine, le doigt fait défiler. Le PDF original n'est jamais modifié.")
            }
            Section {
                Toggle("Bouton « Pencil → dictionnaire »", isOn: $pencilOption)
            } footer: {
                Text("Ajoute « Le Pencil cherche » dans les outils d'« Annoter ». Allumé, toucher un mot avec le Pencil ouvre sa fiche dans le dictionnaire (le doigt et la souris gardent leur rôle).")
            }
        }
        .navigationTitle("Apple Pencil et annotations")
    }
}

/// Sections communes : réglages globaux du lecteur (valeurs par défaut).
struct ReaderSettingsSections: View {
    @Binding var settings: ReaderSettings
    @AppStorage("reader.trackpadScrollPassThrough") private var trackpadScrollPassThrough = true

    var body: some View {
        Section {
            Picker("Pages", selection: $settings.layout) {
                Text("Automatique selon l'orientation").tag(ReaderSettings.PageLayout.auto)
                Text("Page simple").tag(ReaderSettings.PageLayout.single)
                Text("Double page").tag(ReaderSettings.PageLayout.double)
            }
            Picker("Défilement", selection: $settings.scrollMode) {
                Text("Page par page").tag(ReaderSettings.ScrollMode.paginated)
                Text("Continu").tag(ReaderSettings.ScrollMode.continuous)
            }
            Picker("Sens de lecture", selection: $settings.direction) {
                Text("Gauche → droite").tag(ReaderSettings.Direction.leftToRight)
                Text("Droite → gauche").tag(ReaderSettings.Direction.rightToLeft)
            }
            Toggle("Couverture seule avant les doubles pages", isOn: $settings.firstPageAlone)
                .disabled(settings.layout == .single)
            Picker("Transition", selection: $settings.transition) {
                Text("Papier").tag(ReaderSettings.Transition.paper)
                Text("Glissement").tag(ReaderSettings.Transition.slide)
                Text("Aucune").tag(ReaderSettings.Transition.none)
            }
        } header: {
            Text("Disposition et navigation")
        } footer: {
            Text("Automatique : une page en portrait, deux en paysage. « Droite → gauche » suit l'ordre des livres japonais. Transition « Papier » : la page se plie sous ton doigt. Elle ne sert que page par page.")
        }
        Section {
            Picker("Fond autour des pages", selection: $settings.background) {
                Text("Noir").tag(ReaderSettings.Background.black)
                Text("Gris foncé").tag(ReaderSettings.Background.darkGray)
                Text("Gris").tag(ReaderSettings.Background.gray)
                Text("Blanc").tag(ReaderSettings.Background.white)
                Text("Sépia").tag(ReaderSettings.Background.sepia)
            }
            // Revenir exprès à la couleur d'origine est un choix : le décor du thème ne la remplace plus.
            .onChange(of: settings.background) { if $0 == ReaderSettings().background { UserDefaults.standard.set(false, forKey: ThemeScene.readerKey) } }
            Toggle("Rogner les marges blanches", isOn: $settings.autoCrop)
            Toggle("Couper les doubles pages scannées", isOn: $settings.splitWidePages)
        } header: {
            Text("Pages")
        } footer: {
            Text("Le rognage cache les marges blanches ; la découpe sépare les scans contenant deux pages. Pivoter ou découper une seule page : menu « … » du livre. Le PDF d'origine reste intact.")
        }
        Section {
            Toggle("Double tap pour zoomer", isOn: $settings.doubleTapZoom)
            Toggle("Masquer les barres en tournant les pages", isOn: $settings.hideBarsOnScroll)
            Toggle("Laisser le trackpad déplacer la page", isOn: $trackpadScrollPassThrough)
        } header: {
            Text("Gestes")
        } footer: {
            Text("Le trackpad déplace la page avec deux doigts ; le glissement au doigt tourne les pages. Désactive cette option si les gestes du lecteur te convenaient mieux. Un tap montre ou cache les barres.")
        }
    }
}

/// Réglages propres à un document : chaque ligne peut garder la valeur par défaut.
struct DocumentSettingsSheet: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var reader: ReaderController
    @Environment(\.dismiss) private var dismiss
    @State private var override = ReaderSettingsOverride()

    var body: some View {
        let d = model.readerDefaults
        NavigationStack {
            ThemedForm {
                if reader.document.capabilities.editableShelf {
                    Section {
                        // Repère de l'accueil (RET-039, #54) : requête ciblée, la copie du lecteur suit pour ne pas
                        // réécrire l'ancienne valeur en enregistrant les autres réglages.
                        Picker("Catégorie", selection: Binding(get: { reader.document.category }, set: { category in
                            reader.document.category = category
                            model.setCategory(reader.document.id, category)
                        })) {
                            Text("Non classé").tag(DocumentCategory?.none)
                            ForEach(DocumentCategory.allCases, id: \.self) { Text($0.title).tag(DocumentCategory?.some($0)) }
                        }
                    }
                }
                Section {
                    OptionalPicker(String(localized: "Pages"), value: $override.layout, defaultValue: d.layout, options: [
                        (.auto, String(localized: "Automatique selon l'orientation")), (.single, String(localized: "Page simple")), (.double, String(localized: "Double page"))])
                    OptionalPicker(String(localized: "Défilement"), value: $override.scrollMode, defaultValue: d.scrollMode, options: [
                        (.paginated, String(localized: "Paginé")), (.continuous, String(localized: "Continu"))])
                    OptionalPicker(String(localized: "Sens de lecture"), value: $override.direction, defaultValue: d.direction, options: [
                        (.leftToRight, String(localized: "Gauche → droite")), (.rightToLeft, String(localized: "Droite → gauche"))])
                    OptionalBool(String(localized: "Première page seule"), value: $override.firstPageAlone, defaultValue: d.firstPageAlone)
                    OptionalPicker(String(localized: "Transition"), value: $override.transition, defaultValue: d.transition, options: [
                        (.paper, String(localized: "Papier")), (.slide, String(localized: "Glissement")), (.none, String(localized: "Aucune"))])
                } header: {
                    Text("Lecture")
                } footer: {
                    Text("Ces choix valent pour ce document seulement (les autres gardent les leurs). « Par défaut » suit les réglages généraux.")
                }
                Section("Pages") {
                    OptionalPicker(String(localized: "Fond"), value: $override.background, defaultValue: d.background, options: [
                        (.black, String(localized: "Noir")), (.darkGray, String(localized: "Gris foncé")), (.gray, String(localized: "Gris")), (.white, String(localized: "Blanc")), (.sepia, String(localized: "Sépia"))])
                    OptionalBool(String(localized: "Rogner les marges"), value: $override.autoCrop, defaultValue: d.autoCrop)
                    OptionalBool(String(localized: "Couper les doubles pages"), value: $override.splitWidePages, defaultValue: d.splitWidePages)
                }
                Section("Gestes") {
                    OptionalBool(String(localized: "Double tap zoom"), value: $override.doubleTapZoom, defaultValue: d.doubleTapZoom)
                    OptionalBool(String(localized: "Masquer les barres"), value: $override.hideBarsOnScroll, defaultValue: d.hideBarsOnScroll)
                }
                if reader.document.capabilities.textAnalysis {
                    Section {
                        Toggle("Utiliser le texte du PDF", isOn: $override.usesPDFText)
                    } footer: { Text(PDFTextNote.text) }
                }
                Section {
                    Button("Revenir aux réglages généraux", role: .destructive) {
                        // L'espace et le choix des furigana du manga ne sont pas des réglages de lecture : ils restent.
                        var fresh = ReaderSettingsOverride()
                        fresh.mangaSpace = override.mangaSpace
                        fresh.pageFurigana = override.pageFurigana
                        override = fresh
                    }
                        .disabled(!override.hasReaderOverrides)
                } footer: {
                    Text("Réinitialise les choix de lecture propres à ce livre.")
                }
                if reader.document.capabilities.textAnalysis {
                    Section {
                        DocumentLanguagePicker(documentId: reader.document.id)
                    } header: {
                        Text("Langue du document")
                    } footer: {
                        Text("Guide les prochaines lectures IA et corrige les confusions d'écriture connues. Les pages déjà enregistrées ne sont pas rescannées ; rouvre le livre pour actualiser leur affichage.")
                    }
                    PageAdditionHistorySection(documentId: reader.document.id)
                }
            }
            .navigationTitle("Ce document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .onAppear { override = reader.document.settingsOverride }
            // Enregistré pour ce document seulement, et seulement s'il a vraiment changé
            // (pas à l'ouverture de la feuille).
            .onChange(of: override) { new in
                if new != reader.document.settingsOverride { reader.setDocumentOverride(new) }
            }
        }
    }
}

struct OptionalPicker<T: Hashable>: View {
    let title: String
    @Binding var value: T?
    let defaultValue: T
    let options: [(T, String)]

    init(_ title: String, value: Binding<T?>, defaultValue: T, options: [(T, String)]) {
        self.title = title
        _value = value
        self.defaultValue = defaultValue
        self.options = options
    }

    var body: some View {
        let defaultLabel = options.first { $0.0 == defaultValue }?.1 ?? "—"
        Picker(title, selection: $value) {
            Text("Par défaut (\(defaultLabel))").tag(T?.none)
            ForEach(options.indices, id: \.self) { i in
                Text(options[i].1).tag(T?.some(options[i].0))
            }
        }
    }
}

struct OptionalBool: View {
    let title: String
    @Binding var value: Bool?
    let defaultValue: Bool

    init(_ title: String, value: Binding<Bool?>, defaultValue: Bool) {
        self.title = title
        _value = value
        self.defaultValue = defaultValue
    }

    var body: some View {
        OptionalPicker(title, value: $value, defaultValue: defaultValue, options: [(true, String(localized: "Oui")), (false, String(localized: "Non"))])
    }
}

/// Explication de « Utiliser le texte du PDF », la même dans les deux écrans qui le règlent.
enum PDFTextNote {
    static var text: LocalizedStringKey {
        "Beaucoup de PDF contiennent déjà leur texte, exact et instantané. S'il est faux dans ce livre, désactive ce choix : le kit lira les pages. Sans effet sur un scan."
    }
}

struct OCRSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(DocumentScan.autoKey) private var autoScan = true

    var body: some View {
        ThemedForm {
            Section {
                Toggle("Précharger le texte de la page affichée", isOn: $model.appSettings.ocrAutoCurrentPage)
                Toggle("Montrer les zones de texte sur la page", isOn: $model.appSettings.showOCRBoxes)
            } header: { Text("Reconnaître le texte") } footer: {
                Text("L'OCR avec positions sert à sélectionner les mots sur la page. Les furigana peuvent aussi déclencher cette lecture, même si le préchargement est désactivé. Le traitement reste hors ligne.")
            }
            Section {
                Toggle("Lire les nouvelles pages avec l'IA", isOn: $autoScan)
            } header: { Text("Lecture IA du document") } footer: {
                Text("À l'import et à l'ouverture, l'IA lit les pages non encore enregistrées, si le modèle est installé. Ce texte sert au panneau, aux furigana et au chat ; les pages déjà lues ne sont pas relancées.")
            }
            Section {
                NavigationLink { ModelsView() } label: {
                    Label("Ajouter des outils de lecture hors ligne", systemImage: "arrow.down.circle")
                }
                NavigationLink { OCRAdvancedSettingsView() } label: {
                    Label("Options OCR avancées", systemImage: "slider.horizontal.3")
                }
            } header: { Text("Aller plus loin") } footer: {
                Text("Vérification des caractères, mise en page et textes enregistrés. Tu peux garder les valeurs actuelles pour commencer.")
            }
        }.navigationTitle("Reconnaître le texte des pages")
    }
}

struct OCRAdvancedSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var analysis = DocumentAnalysisService.shared
    @AppStorage("study.layoutEngine") private var layoutEngineRaw = LayoutDetector.Engine.geometry.rawValue
    @AppStorage(ReaderController.aiRereadKey) private var aiReread = true
    @State private var confirmClear = false
    @State private var cacheError: String?
    @State private var cache: (bytes: Int, results: Int) = (0, 0)

    var body: some View {
        ThemedForm {
            Section {
                // Plus proposé au téléchargement : le réglage ne sert qu'à qui l'a encore.
                if ModelDownloads.shared.has([.glmocr]) { Toggle("Relire les lignes douteuses avec GLM-OCR", isOn: $aiReread) }
            } header: {
                Text("Relecture")
            } footer: {
                Text("Chaque page lue est relue avec ton dictionnaire : les caractères qui se ressemblent (未/末, 土/士, ロ/口…) sont corrigés quand ça forme un vrai mot, le reste est souligné en orange. Si GLM-OCR est installé, seules les lignes encore douteuses lui sont envoyées, en fond (rien ne part en ligne).")
            }
            Section {
                LayoutEnginePicker(selection: $layoutEngineRaw)
            } header: {
                Text("Mise en page du texte extrait")
            } footer: {
                Text("PP-DocLayout et DocLayout-YOLO repèrent titres, colonnes et tableaux ; « Géométrie » marche sans modèle. Même choix que dans le panneau d'étude.")
            }
            Section {
                LabeledContent("Résultats OCR en cache", value: "\(cache.results)")
                LabeledContent("Taille", value: ByteCountFormatter.string(fromByteCount: Int64(cache.bytes), countStyle: .file))
                Button("Effacer le cache OCR avec positions…", role: .destructive) { confirmClear = true }
                    .disabled(analysis.progress != nil)
            } header: {
                Text("Cache")
            } footer: {
                Text("Efface les résultats des moteurs OCR et leurs corrections manuelles ; la fiabilité du document devra être recalculée. Les lectures IA, leurs traductions, les PDF, notes et cartes restent conservés.")
            }
            Section {
                NavigationLink("Banc d'essai") { BenchView() }
            } footer: {
                Text("Images + texte de référence : taux d'erreur de caractères et temps de chaque moteur.")
            }
        }
        .navigationTitle("Options OCR avancées")
        .onAppear(perform: refresh)
        .appConfirmation("Effacer le cache OCR et remettre les analyses à refaire ?", isPresented: $confirmClear) {
            Button("Effacer ce cache OCR", role: .destructive) {
                guard analysis.progress == nil else { return }
                do {
                    try model.database.clearOCRCache()
                    analysis.invalidateReports(for: model.documents.map(\.id))
                    refresh()
                }
                catch { cacheError = error.localizedDescription }
            }
            Button("Annuler", role: .cancel) {}
        }
        .appAlert("Cache OCR", isPresented: Binding(get: { cacheError != nil }, set: { if !$0 { cacheError = nil } })) {
            Button("OK") { cacheError = nil }
        } message: { Text(cacheError ?? "") }
    }

    private func refresh() {
        cache = (try? model.database.ocrCacheStats()) ?? (0, 0)
    }
}

struct AboutView: View {
    @ObservedObject private var downloads = ModelDownloads.shared
    @ObservedObject private var update = AppUpdate.shared
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        ThemedForm {
            Section {
                LabeledContent("Version", value: version)
                if let latest = update.available {
                    Button { openURL(latest.page) } label: {
                        Label("Télécharger la version \(latest.version)", systemImage: "arrow.down.app")
                    }
                } else {
                    Button { Task { await update.check() } } label: {
                        switch update.state {
                        case .checking: Label("Vérification…", systemImage: "hourglass")
                        case .upToDate: Label("À jour — vérifier encore", systemImage: "checkmark.circle")
                        case .failed: Label("Pas de réponse — réessayer", systemImage: "exclamationmark.triangle")
                        case .idle: Label("Vérifier les mises à jour", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(update.state == .checking)
                }
                Text("Lecteur personnel de cours et de manuels. Usage strictement personnel, non distribué.")
                    .foregroundStyle(.secondary)
            }
            GitHubUpdateSection()
            Section("Bibliothèques utilisées") {
                credit("GRDB.swift", "Gwendal Roué", "MIT", "https://github.com/groue/GRDB.swift")
                credit("ZIPFoundation", "Thomas Zoechling", "MIT", "https://github.com/weichsel/ZIPFoundation")
                credit(String(localized: "Yomitan (déconjugaison, texte japonais)"), "yomidevs", "GPL-3.0", "https://github.com/yomidevs/yomitan")
                credit(String(localized: "swift-fsrs (calcul des révisions)"), "Ben Smiley", "MIT", "https://github.com/open-spaced-repetition/swift-fsrs")
            }
            Section("IA locale (MLX)") {
                credit(String(localized: "MLX / mlx-swift-lm (fork iOS 16)"), "Apple · NOxygen59", "MIT", "https://github.com/NOxygen59/mlx-swift-lm")
                credit(String(localized: "swift-transformers (tokenizers)"), "Hugging Face", "Apache-2.0", "https://github.com/huggingface/swift-transformers")
                if downloads.installed.contains(ModelSpec.ovisocr2.id) {
                    credit(String(localized: "OvisOCR2 (modèle téléchargé)"), "ATH-MaaS · conversion MLX tokimoa", "Apache-2.0", "https://huggingface.co/ATH-MaaS/OvisOCR2")
                }
                // Modèles proposés aujourd'hui : auteur et licence viennent de leur fiche.
                ForEach(ModelSpec.duoModels + [.hymt3, .gemma4e4bheretic, .supertonic]) { spec in
                    if let page = spec.homepage { credit(spec.title, spec.license, page.absoluteString) }
                }
                credit(String(localized: "Qwen3.5-4B (chat, modèle téléchargé)"), "Alibaba Qwen · conversion mlx-community", "Apache-2.0", "https://huggingface.co/Qwen/Qwen3.5-4B")
            }
            Section("Analyseur japonais") {
                credit("MeCab", "Taku Kudo · NTT", "BSD", "https://github.com/taku910/mecab")
                credit(String(localized: "UniDic (dictionnaire téléchargé)"), "UniDic Consortium", "BSD", "https://clrd.ninjal.ac.jp/unidic/")
                credit("unidic-lite", "Paul McCann", "MIT", "https://github.com/polm/unidic-lite")
                credit(String(localized: "Kanjium (accents des mots, réunis à ceux d'UniDic)"), "Uros O.", "CC BY-SA 4.0", "https://github.com/mifunetoshiro/kanjium")
            }
            Section("OCR") {
                credit(String(localized: "ONNX Runtime"), "Microsoft", "MIT", "https://github.com/NOxygen59/onnxruntime-swift-package-manager")
                credit(String(localized: "PP-OCRv5 (modèles téléchargés)"), "PaddlePaddle · RapidAI", "Apache-2.0", "https://github.com/PaddlePaddle/PaddleOCR")
                credit(String(localized: "NDLOCR-Lite (modèles téléchargés)"), "国立国会図書館 (National Diet Library)", "CC-BY-4.0", "https://github.com/ndl-lab/ndlocr-lite")
                credit(String(localized: "PP-DocLayout v3 (mise en page, modèle téléchargé)"), "PaddlePaddle · conversion RapidAI", "Apache-2.0", "https://github.com/RapidAI/RapidLayout")
                credit(String(localized: "DocLayout-YOLO (mise en page de MinerU, modèle téléchargé)"), "OpenDataLab · conversion RapidAI", "AGPL-3.0", "https://github.com/opendatalab/DocLayout-YOLO")
                credit(String(localized: "GLM-OCR (modèle téléchargé)"), "Zhipu AI · conversion mlx-community", "MIT", "https://huggingface.co/zai-org/GLM-OCR")
                credit(String(localized: "MLX Swift, mlx-swift-lm (GLM-OCR porté)"), "ml-explore (Apple)", "MIT", "https://github.com/ml-explore/mlx-swift-lm")
                credit(String(localized: "swift-transformers (tokenizer)"), "Hugging Face", "Apache-2.0", "https://github.com/huggingface/swift-transformers")
            }
            Section("Format de fichier") {
                credit(String(localized: "genanki (format .apkg d'Anki, aucun code copié)"), "Kerrick Staley", "MIT", "https://github.com/kerrickstaley/genanki")
            }
            Section("Inspirations (comportement)") {
                credit(String(localized: "Aidoku"), String(localized: "Aidoku"), "GPL-3.0", "https://github.com/Aidoku/Aidoku")
                credit(String(localized: "Yomitan"), "yomidevs", "GPL-3.0", "https://github.com/yomidevs/yomitan")
            }
        }
        .navigationTitle("À propos et mises à jour")
    }

    private func credit(_ name: String, _ author: String, _ license: String, _ url: String) -> some View {
        credit(name, String(localized: "\(author) — licence \(license)"), url)
    }

    private func credit(_ name: String, _ terms: String, _ url: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Link(name, destination: URL(string: url)!).font(.body.bold())
            Text(terms).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Clé DeepL (Trousseau) et quota du mois.
struct TranslationSettingsSection: View {
    @ObservedObject private var deepl = DeepLService.shared
    @State private var key = ""
    @State private var usage: String?
    @AppStorage(DefinitionTranslations.autoKey) private var autoDefinitions = false

    var body: some View {
        Section {
            if deepl.hasKey {
                LabeledContent("Clé DeepL", value: deepl.maskedKey ?? "")
                Toggle("Traduire tout seul les définitions anglaises", isOn: $autoDefinitions)
                if let usage { LabeledContent("Ce mois-ci", value: usage) }
                Button("Retirer la clé", role: .destructive) { deepl.setKey(nil); usage = nil }
            } else {
                SecureField("Clé API DeepL", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Enregistrer") { deepl.setKey(key); key = ""; refresh() }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                Link("Créer une clé gratuite (DeepL API Free)", destination: URL(string: "https://www.deepl.com/pro-api")!)
            }
        } header: {
            Text("Traduction")
        } footer: {
            Text("Optionnel. Le texte de la page part chez DeepL seulement quand tu touches « Traduire » (panneau d'étude ou dictionnaire), ou si tu actives la traduction automatique des définitions anglaises (la définition anglaise part alors à chaque mot recherché pas encore traduit). La clé reste dans le Trousseau de l'iPad. Offre gratuite : 500 000 caractères par mois.")
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        guard deepl.hasKey else { return }
        Task {
            if let u = try? await deepl.usage() {
                usage = String(localized: "\(u.used.formatted()) / \(u.limit.formatted()) caractères")
            }
        }
    }
}

/// Tous les modèles à télécharger, avec leurs liens.
struct ModelsView: View {
    @ObservedObject private var downloads = ModelDownloads.shared
    @AppStorage(AITaskPill.visibleKey) private var showAIBadges = true
    @AppStorage(OwnerMode.unlockedKey) private var ownerUnlocked = false

    var body: some View {
        ThemedForm {
            Section {
                Text("Rien n'est obligatoire : l'app marche sans aucun modèle. Pour un livre japonais scanné, installe le **kit de base** (lire le texte) et **MeCab** (furigana justes). Le reste ajoute des options.")
                    .font(.footnote)
            } header: { Text("Pour commencer") } footer: {
                Text("Tout reste sur l'iPad (Application Support), hors de l'app. Le téléchargement reprend s'il est coupé ; chaque fichier est vérifié (empreinte SHA-256). Supprimer un modèle ne perd pas les pages déjà lues.")
            }
            Section {
                Toggle("Afficher l'activité des IA", isOn: $showAIBadges)
            } header: { Text("Affichage") } footer: {
                Text("De petites pastilles indiquent ce que fait chaque IA. Elles deviennent plus discrètes quand un modèle reste simplement chargé en mémoire.")
            }
            Section {
                // Recette 1.5.8 (3.3) : les modèles importés ont aussi leur page (chat, mémoire), mode propriétaire ouvert.
                ForEach(ModelSpec.duoModels + (downloads.installed.contains(ModelSpec.ovisocr2.id) ? [.ovisocr2] : []) + [.hymt3, .qwen35chat4b, .glmocr, .ndlocr, .ppocr5] + (ownerUnlocked ? [.gemma4e4bheretic] + LocalModels.specs() : [])) { spec in
                    NavigationLink { AIModelDetailView(spec: spec) } label: { Text(spec.title) }
                }
            } header: {
                Text("Chaque IA")
            } footer: {
                Text("État, mémoire, « Décharger », réglages propres et dernières tâches.")
            }
            if ownerUnlocked {
                LocalModelsSection()
                Section {
                    NavigationLink { AIChatSettingsView() } label: {
                        Label("Consignes et paramètres du chat", systemImage: "slider.horizontal.3")
                    }
                } header: { Text("Chat") } footer: {
                    Text("Pour chaque modèle de chat : consigne générale, préréglages (résumer, expliquer les formules, professeur de japonais, traduction mot à mot), température, longueur…")
                }
            }
            OCRModelsSection(group: .ocr)
            MorphologySection()
            ReadingKitSection()
            OCRModelsSection(group: .translate)
            // GLM-OCR et l'ancien lecteur ne sont plus proposés : montrés tant qu'ils prennent de la place.
            if !downloads.installed.isDisjoint(with: [ModelSpec.glmocr.id, ModelSpec.ovisocr2.id]) { OCRModelsSection(group: .ai) }
            OCRModelsSection(group: .layout)
            OCRModelsSection(group: .voice)
        }
            .navigationTitle("IA et outils hors ligne")
    }
}
