// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GLMOCRKit
import OCRKit
import ReaderCore
import AVFoundation
import SwiftUI
import UIKit

/// Réglages → IA et texte des pages → IA et outils hors ligne → une page par IA : à quoi elle sert, place prise, chargée ou non (mémoire, dernier usage),
/// « Décharger », ses réglages, ses dernières tâches. Qwen3.5 : conversation (`QwenChatView`).
struct AIModelDetailView: View {
    let spec: ModelSpec
    @EnvironmentObject private var model: AppModel
    @AppStorage(OwnerMode.unlockedKey) private var ownerUnlocked = false
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var status: AIModelStatus?
    @State private var diskSize: Int64?
    @State private var journal: [String] = []

    /// Modèles MLX (chargés en mémoire du GPU) ; les autres (ONNX) s'ouvrent à la demande.
    private var isMLX: Bool { ([ModelSpec.glmocr, .ovisocr2] + ModelSpec.duoModels + PageTranslator.models).contains { $0.id == spec.id } || ModelSpec.isQwen35Family(spec.id) }
    /// Modèles qui discutent : Qwen3.5, Gemma 4 et les modèles importés (recette 1.5.8, 3.3).
    private var chats: Bool { ModelSpec.isQwen35Family(spec.id) }
    private var directory: URL { ModelStore.shared.directory(spec) }
    private var installed: Bool { downloads.installed.contains(spec.id) }
    private var isLoaded: Bool { status?.loaded == directory }

    /// Domaines du journal (`Diagnostics.measure`) où ce modèle travaille.
    private var areas: Set<String> {
        switch spec.id {
        case ModelSpec.ovisocr2.id, ModelSpec.ovisocr3.id, ModelSpec.paddleocrvl.id: return ["scan", "verif", "miseenpage", "analyse"]
        case ModelSpec.hymt3.id: return ["traduction"]
        case ModelSpec.qwen35chat4b.id: return ["chat", "traduction"]
        case _ where ModelSpec.isQwen35Family(spec.id): return ["chat"]
        case ModelSpec.glmocr.id: return ["relecture", "analyse"]
        default: return ["ocr"]
        }
    }

    var body: some View {
        ThemedForm {
            Section {
                Text(spec.summary).font(.callout)
                LabeledContent("Installé", value: installed ? String(localized: "oui") : String(localized: "non"))
                if let diskSize, diskSize > 0 { LabeledContent("Place sur l'iPad", value: StorageUsage.format(diskSize)) }
            }
            if isMLX {
                Section {
                    LabeledContent("État") {
                        Text(isLoaded ? (status?.inUse == true ? String(localized: "chargé, en cours d'utilisation") : String(localized: "chargé"))
                             : status?.loading == directory ? String(localized: "en chargement…") : String(localized: "pas chargé"))
                    }
                    if isLoaded, let status {
                        LabeledContent("Mémoire du GPU (MLX)", value: String(localized: "\(status.gpuActiveMB) Mo + cache \(status.gpuCacheMB) Mo"))
                    }
                    LabeledContent("Dernier usage") {
                        if let date = status?.lastUse[directory] {
                            Text(date, style: .relative) + Text(" (depuis le lancement)")
                        } else {
                            Text("pas depuis le lancement")
                        }
                    }
                    Button(role: .destructive) {
                        Task { await GLMOCREngine.unload(directory: directory); await refresh() }
                    } label: { Label("Décharger maintenant", systemImage: "eject") }
                    .disabled(!isLoaded)
                } header: {
                    Text("Mémoire")
                } footer: {
                    Text("Un seul modèle d'IA chargé à la fois. Il se libère tout seul 45 s après sa dernière lecture, en revenant à la bibliothèque ou quand l'app passe en arrière-plan. Une lecture en cours le garde jusqu'à sa fin.")
                }
            } else {
                Section("Mémoire") {
                    Text("Ouvert à la demande pendant la lecture d'une page, refermé 30 s après le dernier usage.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            usageLocation
            if ownerUnlocked, chats {
                Section {
                    NavigationLink { QwenChatView(preferredModel: spec, dictionary: model.dictionary) } label: { Label("Discuter avec l'IA", systemImage: "bubble.left.and.bubble.right") }
                        .disabled(!installed)
                } footer: {
                    Text("Choisis le modèle dans le chat. Il se charge à l'ouverture et se décharge en quittant la conversation.")
                }
            }
            Section("Dernières tâches") {
                if journal.isEmpty {
                    Text("Rien depuis le lancement de l'app.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(journal.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced())
                            .foregroundStyle(line.contains("✗") ? Color.red : Color.secondary)
                    }
                }
            }
        }
        .navigationTitle(spec.title)
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    @ViewBuilder
    private var usageLocation: some View {
        switch spec.id {
        case ModelSpec.ovisocr2.id, ModelSpec.ovisocr3.id:
            Section {
                NavigationLink("Lecture automatique des documents") { OCRSettingsView() }
            } header: { Text("Utilisation") } footer: {
                Text("La langue se choisit à l'import ou dans les réglages du livre.")
            }
        case ModelSpec.glmocr.id:
            Section {
                NavigationLink("Relecture des caractères douteux") { OCRAdvancedSettingsView() }
            } header: { Text("Utilisation") }
        default:
            EmptyView()
        }
    }

    private func refresh() async {
        let dir = directory
        diskSize = await Task.detached(priority: .utility) { StorageUsage.size(of: dir) }.value
        if isMLX { status = await GLMOCREngine.status() }
        journal = Diagnostics.recent(areas: areas)
    }
}

/// Conversation avec Qwen3.5-4B ou un modèle importé. Pour un livre, seules ses pages déjà lues par Ovis sont consultées ;
/// sans livre (`document` absent), c'est un chat général, qui n'en lit aucun.
struct QwenChatView: View {
    var document: LibraryDocument? = nil
    var focusPage: String? = nil
    /// Fiche d'un modèle dans les Réglages : discuter avec lui, quel que soit celui de la conversation.
    var preferredModel: ModelSpec? = nil
    var openPage: ((Int) -> Void)? = nil
    /// Toucher une page citée quitte ce chat (fenêtre de l'accueil) : il s'arrête avant l'appel d'`openPage`.
    var leavesOnPage = false
    /// Conversation d'un autre livre choisie dans la liste (DEC-02) : ce chat est déjà arrêté.
    var openBook: ((LibraryDocument) -> Void)?
    /// Lecteur : la liste montre d'abord les conversations de ce livre.
    var startsWithThisBook = false
    /// La liste est déjà à côté (fenêtre large) : pas de bouton pour l'ouvrir.
    var listBeside = false
    /// Fenêtre OCR : enregistre une réponse comme note de la page affichée.
    var saveToNotes: ((String) -> Void)? = nil
    /// Base de l'app, pour suivre les pages citées après une modification des pages (#49, R4).
    var database: AppDatabase? = nil
    /// Chat général : ses fiches accompagnent une question qui contient du japonais.
    var dictionary: DictionaryModel? = nil
    @ObservedObject private var downloads = ModelDownloads.shared
    /// Copie unique des conversations, partagée avec les autres écrans de chat (PLAN-FENETRES-APP-001, E1).
    @ObservedObject private var library = ChatLibrary.shared
    @State private var chat = QwenChat()
    /// Messages affichés ; pendant une réponse, en avance sur `library`, qui ne reçoit que `save()`.
    @State private var messages: [QwenChat.Message] = []
    /// Ce que `library` contenait au dernier échange : différent de `messages` = quelque chose à enregistrer.
    @State private var synced: [QwenChat.Message] = []
    @State private var selectedConversation: UUID?
    @State private var selectedModelID = ModelSpec.qwen35chat4b.id
    @State private var draft = ""
    @State private var loading = true
    @State private var ready = false
    /// DEC-04 : relire est immédiat ; l'IA ne se charge qu'au premier besoin (champ touché, question envoyée).
    @State private var canAsk = false
    /// Question envoyée pendant le chargement de l'IA : elle part telle quelle, ou pas du tout si le champ ou la
    /// conversation change entre-temps.
    @State private var waitingQuestion: String?
    /// « Relancer la réponse » touché avant que l'IA soit chargée : la relance part dès qu'elle est prête.
    @State private var waitingRegenerate: [QwenChat.Message]?
    @FocusState private var fieldFocused: Bool
    /// Place du chat à l'écran. Objet non observé : écrit à chaque pixel de défilement, il faisait recalculer toutes les
    /// bulles (lent sur une longue réflexion, 14/12/2026).
    @State private var scroll = ScrollPlace()
    @State private var answering: Task<Void, Never>?
    /// P-24 : le modèle chargé réfléchit avant de répondre (Qwen3.5 + réglage « Réflexion avant de répondre »).
    @State private var thinkingOn = false
    @State private var modelSwitch: Task<Void, Never>?
    @State private var error: String?
    @State private var storageError = false
    /// Réglages du chat du modèle choisi (#45) ; feuille ouverte par la roue dentée.
    @State private var showSettings = false
    @State private var settingsAtOpen = AIChatSettings()
    /// Durée de la dernière réponse, affichée sous la barre (« réponse en 12 s »).
    @State private var lastDuration: TimeInterval?
    /// Relance en cours : l'échange d'avant reste sur le disque tant que la nouvelle réponse n'a pas un mot.
    @State private var relaunching = false
    /// Conversation visée au moment de la demande : un autre écran peut changer celle affichée avant la confirmation.
    @State private var newTitle = ""
    @State private var deleteTarget: UUID?
    @State private var showConversations = false
    @State private var nextBook: LibraryDocument?
    /// Bref retour après une action sur une réponse (« Copié », « Ajouté aux notes »).
    @State private var toast: String?
    /// Lecture à voix haute observée : le bouton devient un carré « Arrêter » pendant la lecture (recette 1.8.1).
    @ObservedObject private var speech = ChatSpeech.shared

    /// Chat sans livre.
    private var general: Bool { document == nil }
    private var key: ChatLibrary.Key { document.map { .book($0.id) } ?? .free }
    private var conversations: [ChatConversation] { library.conversations[key] ?? [] }
    /// Messages de la conversation affichée dans la copie commune ; `nil` : supprimée, ou rien de chargé.
    private var stored: [QwenChat.Message]? { conversations.first { $0.id == selectedConversation }?.messages }

    /// Modèle choisi : officiel ou importé (PLAN-MODLOC-001, E3) ; un modèle importé supprimé retombe sur Qwen3.5.
    private var selectedSpec: ModelSpec {
        AIChatSettingsStore.models.first { $0.id == selectedModelID } ?? .qwen35chat4b
    }

    var body: some View {
        VStack(spacing: 0) {
            conversationBar
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty, !loading {
                            Text(general
                                 ? String(localized: "Pose n'importe quelle question. Pas besoin de livre, et tout reste sur l'iPad.")
                                 : String(localized: "Pose une question sur ce livre ou sur un mot. Je chercherai les passages lus par l'IA et citerai leurs pages ; sinon, je répondrai avec mes connaissances générales en le signalant."))
                                .font(.footnote).foregroundStyle(.secondary)
                            if canAsk { suggestions }
                        }
                        ForEach(Array(messages.enumerated()), id: \.offset) { i, m in
                            bubble(m, index: i).id(i)
                        }
                    }
                    .padding()
                    .background(GeometryReader { content in
                        Color.clear.preference(key: ChatViewport.self, value: .init(end: content.frame(in: .named("chat-scroll")).maxY))
                    })
                }
                .coordinateSpace(name: "chat-scroll")
                .background(GeometryReader { area in
                    Color.clear.preference(key: ChatViewport.self, value: .init(height: area.size.height))
                })
                // Clavier, fenêtre réduite, erreur affichée dessous : la fin reste visible si elle l'était. Sinon la
                // lecture ne bouge pas, et le texte en cours d'écriture ne fait jamais défiler (P-25).
                .onPreferenceChange(ChatViewport.self) { now in
                    if now.height == scroll.viewport.height {
                        scroll.atEnd = now.end - now.height < 40
                    } else if scroll.atEnd, !messages.isEmpty {
                        proxy.scrollTo(messages.count - 1, anchor: .bottom)
                    }
                    scroll.viewport = now
                }
                .onChange(of: messages.count) { count in
                    // P-25 : on ne suit que l'arrivée d'un message, pas chaque mot écrit : on peut remonter pendant l'écriture.
                    if count > 0 { withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) } }
                }
                // Revue Codex 6 : une autre conversation (même de même longueur) s'ouvre sur son dernier message.
                .onChange(of: selectedConversation) { _ in
                    if !messages.isEmpty { proxy.scrollTo(messages.count - 1, anchor: .bottom) }
                }
            }
            Divider()
            // Hors du défilement : sous la dernière réponse, une erreur restait cachée (clavier ouvert, fenêtre réduite).
            Group {
                if let error { Text(error) }
                if library.unsaved.contains(key) {
                    Text("Conversation pas encore enregistrée sur l'iPad : elle reste affichée, et l'app réessaiera au prochain message.")
                }
            }
            .font(.caption).foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.top, 6)
            statusLine
            if canAsk { chips.padding(.top, 6) }
            HStack(spacing: 10) {
                // Corbeille à côté du champ (recette 62) : efface la conversation affichée, après une confirmation.
                Button { deleteTarget = selectedConversation } label: { Image(systemName: "trash").font(.body) }
                    .tint(.red) // et non `foregroundStyle`, qui la laissait rouge même désactivée
                    .disabled(answering != nil || loading || storageError || (messages.isEmpty && conversations.count < 2))
                    .accessibilityLabel("Supprimer cette conversation")
                // AV-CHAT-01 : toute la conversation affichée, en fichier Markdown, par la feuille de partage d'iOS.
                Button { exportConversation() } label: { Image(systemName: "square.and.arrow.up").font(.body) }
                    .disabled(answering != nil || messages.isEmpty)
                    .accessibilityLabel("Exporter cette conversation")
                TextField(loading ? String(localized: "Chargement du modèle…") : canAsk ? String(localized: "Ta question") : String(localized: "Modèle indisponible"), text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    // Fond du thème : le champ encadré d'iOS est noir pur en apparence sombre.
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(10), style: .continuous))
                    .disabled(!canAsk)
                    .focused($fieldFocused)
                    .onChange(of: fieldFocused) { if $0 { prepareModel() } }
                    .onSubmit(send)
                    .onChange(of: draft) {
                        if let selectedConversation { library.drafts[selectedConversation] = $0.isEmpty ? nil : $0 }
                        if $0 != waitingQuestion { waitingQuestion = nil }
                    }
                if answering != nil {
                    Button { answering?.cancel() } label: { Image(systemName: "stop.circle.fill").font(.title2) }
                        .accessibilityLabel("Arrêter la réponse")
                } else {
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(!canAsk || waitingQuestion != nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        // Seulement depuis le champ : le chat peut être couvert par ses réglages ou par une autre fenêtre.
                        .keyboardShortcut(fieldFocused ? KeyboardShortcut(.return, modifiers: .command) : nil)
                        .accessibilityLabel("Envoyer (⌘ ↩)")
                }
            }
            .padding()
        }
        .navigationTitle(general ? String(localized: "Chat IA") : "")
        .task {
            loadConversations()
            showStoredThinking()
            loading = false
            if storageError { return }
            if let document, !DocumentKnowledge.isReady(document) {
                error = String(localized: "Fais d'abord lire au moins une page de ce livre par l'IA.")
                return
            }
            canAsk = true
        }
        // Autre écran sur la même conversation : sa réponse arrive ici aussi, ou la conversation y a été supprimée.
        .onChange(of: stored) { _ in adopt() }
        // Choisie dans la liste. Pendant une réponse ou un chargement, celle d'ici reste.
        .onChange(of: library.shown[key]) { id in
            guard let id, let selectedConversation, id != selectedConversation else { return }
            guard answering == nil, !loading else {
                library.shown[key] = selectedConversation
                show(ChatLibrary.waitForAnswer)
                return
            }
            switchConversation(to: id)
        }
        // Changée ou supprimée ailleurs pendant une réponse d'ici : reprise une fois la réponse finie.
        .onChange(of: answering == nil) { if $0 { adopt() } }
        // Une autre conversation s'affiche : la question posée sur la précédente ne vaut plus.
        .onChange(of: selectedConversation) { if $0 != deleteTarget { deleteTarget = nil } }
        .onChange(of: selectedModelID) { _ in showStoredThinking() }
        .overlay(alignment: .top) {
            if let toast {
                Text(toast).font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Atelier.material(.thinMaterial), in: Capsule())
                    .padding(.top, 50)
                    .transition(.opacity)
            }
        }
        // Fenêtre de confirmation centrée dans le chat (recette 1.3.2 (63), point 17) : la feuille d'iOS se plaçait
        // mal dans la fenêtre OCR ; celle-ci reste au milieu du panneau, à droite, en fenêtre ou en plein écran.
        .centeredConfirmation(isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), title: String(localized: "Supprimer cette conversation ?"),
                              message: String(localized: "Ses messages seront effacés de l'iPad. Les autres conversations sont gardées."),
                              confirm: String(localized: "Supprimer")) { [deleteTarget] in delete(deleteTarget) }
        // Comme les réglages, la liste reste dans le panneau, sans présentation iOS à attendre.
        .disabled(showConversations)
        .allowsHitTesting(!showConversations)
        .accessibilityHidden(showConversations)
        .overlay { if showConversations { conversationPicker } }
        // Réglages par-dessus la conversation, dans la même fenêtre (E2) : plus de feuille iOS.
        .overlay {
            if showSettings {
                VStack(spacing: 0) {
                    HStack {
                        Text("Consigne et paramètres du chat").font(.headline)
                        Spacer()
                        Button("OK") { showSettings = false; applySettingsIfChanged() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider()
                    AIChatSettingsView(modelID: selectedModelID, fixedModel: true, general: general)
                }
                .background(Atelier.surface)
                .accessibilityAddTraits(.isModal)
            }
        }
        // Écran quitté : réponse arrêtée, modèle déchargé.
        .onDisappear(perform: stop)
        .stopsSpeechOnClose(speechOwner)
        .onReceive(NotificationCenter.default.publisher(for: Self.leaving)) { _ in stop() }
    }

    private var conversationPicker: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Conversations").font(.headline)
                Spacer()
                Button("Fermer") { showConversations = false }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            ConversationList(document: document, general: general, startsWithThisBook: startsWithThisBook, generalOnly: openBook == nil) { book, id in
                if let book {
                    library.shown[.book(book.id)] = id
                    if book.id != document?.id { nextBook = book }
                } else { library.shown[.free] = id }
                showConversations = false
                if let nextBook { stop(); openBook?(nextBook) }
                nextBook = nil
                // Depuis le chat d'un livre : seule la fenêtre de l'accueil propose alors les chats généraux.
                if book == nil, !general { stop(); ChatWindow.shared.general = true }
            }
        }
        .background(Atelier.surface)
        .accessibilityAddTraits(.isModal)
    }

    private var conversationBar: some View {
        VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
            Button { fieldFocused = false; showConversations = true } label: {
                HStack(spacing: 6) {
                    Label(conversations.first(where: { $0.id == selectedConversation })?.shownTitle ?? String(localized: "Conversation"), systemImage: "bubble.left")
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
            .disabled(listBeside || answering != nil || loading || storageError)
            Spacer(minLength: 0)
            Menu {
                modelOption(.qwen35chat4b, title: String(localized: "Qwen3.5 4B"))
                modelOption(.gemma4e4bheretic, title: "Gemma 4 E4B Heretic")
                ForEach(LocalModels.specs(), id: \.id) { spec in modelOption(spec, title: spec.title) }
            } label: {
                HStack(spacing: 6) {
                    Label(AIChatSettingsStore.name(selectedSpec.id), systemImage: "cpu").lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                }
            }
            .buttonStyle(.bordered)
            .disabled(answering != nil || loading || storageError)
            if let progress = downloads.progress[ModelSpec.qwen35chat4b.id] ?? downloads.progress[ModelSpec.gemma4e4bheretic.id] {
                ProgressView(value: progress).frame(width: 30)
            }
            if general {
                Menu { ChatMoveButtons(conversation: conversations.first { $0.id == selectedConversation }) } label: { Image(systemName: "folder") }
                    .disabled(library.folders.isEmpty || answering != nil || loading || storageError)
                    .accessibilityLabel("Déplacer vers…")
            } else {
                tasksMenu
            }
            settingsButton
            Button { newConversation() } label: {
                Image(systemName: "square.and.pencil")
            }
            .disabled(answering != nil || loading || storageError)
            .accessibilityLabel("Nouveau chat")
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 8)
        if let error = downloads.errors[ModelSpec.qwen35chat4b.id] ?? downloads.errors[ModelSpec.gemma4e4bheretic.id] {
            Text("Téléchargement : \(error)").font(.caption2).foregroundStyle(.red)
                .padding(.horizontal, 12)
        }
        }
    }

    @ViewBuilder
    private func modelOption(_ spec: ModelSpec, title: String) -> some View {
        if LocalModels.isLocal(spec.id) && !downloads.installed.contains(spec.id) {
            // Modèle importé disparu entre-temps : rien à télécharger (revue R2 MODLOC E3, n°4).
        } else if downloads.installed.contains(spec.id) {
            Button { selectModel(spec) } label: {
                Label(title, systemImage: spec.id == selectedModelID ? "checkmark" : "cpu")
            }
        } else if downloads.progress[spec.id] != nil {
            Text("Téléchargement de \(title)…")
        } else {
            Button { downloads.start(spec) } label: {
                Label("Télécharger \(title) (\(StorageUsage.format(spec.totalSize)))", systemImage: "arrow.down.circle")
            }
        }
    }

    /// Tâches rapides (#37) : une question type écrite dans le champ, à compléter ou envoyer telle quelle.
    private var tasksMenu: some View {
        let page = focusPage.map { String(localized: "la page \($0)") } ?? String(localized: "ce passage")
        return Menu {
            Button("Résumer \(page)") { draft = String(localized: "Résume \(page) : de quoi parle-t-elle, puis les points clés.") }
            Button("Expliquer les formules de \(page)") { draft = String(localized: "Explique pas à pas chaque formule de \(page), avec un exemple chiffré.") }
            Button("Vocabulaire de \(page)") { draft = String(localized: "Liste les mots techniques japonais de \(page) avec lecture et sens.") }
            Button("Traduire mot à mot") { draft = String(localized: "Traduis mot à mot, puis naturellement : ") }
        } label: { Image(systemName: "list.bullet.rectangle") }
        .disabled(!canAsk || answering != nil)
        .accessibilityLabel("Tâches rapides")
    }

    private var settingsButton: some View {
        Button {
            settingsAtOpen = AIChatSettingsStore.load(selectedModelID, general: general)
            // Les réglages couvrent le champ : sans cela, le clavier restait ouvert et écrivait dans la question cachée.
            fieldFocused = false
            showSettings = true
        } label: { Image(systemName: "slider.horizontal.3") }
        .disabled(loading || answering != nil)
        .accessibilityLabel("Consigne et paramètres du chat")
    }

    /// Réglages changés : le modèle redémarre la conversation avec eux (historique gardé).
    private func applySettingsIfChanged() {
        showStoredThinking()
        guard !storageError, AIChatSettingsStore.load(selectedModelID, general: general) != settingsAtOpen, downloads.installed.contains(selectedModelID) else { return }
        restartModel()
    }

    private func loadConversations() {
        guard library.open(key, modelID: preferredModel?.id ?? ChatLibrary.defaultModelID),
              let first = conversations.first(where: { $0.id == library.shown[key] }) ?? conversations.first else {
            error = String(localized: "Impossible de lire les conversations enregistrées. Elles n'ont pas été modifiées.")
            storageError = true
            return
        }
        selectedModelID = preferredModel?.id ?? RetiredModel.current(first.modelID)
        show(first)
    }

    private func show(_ conversation: ChatConversation) {
        waitingQuestion = nil   // avant le changement de fil : elle ne part jamais dans un autre
        waitingRegenerate = nil
        selectedConversation = conversation.id
        library.shown[key] = conversation.id
        messages = conversation.messages
        synced = conversation.messages
        // Rien du chat quitté ne reste : ni sa question commencée, ni sa durée (relecture Codex).
        draft = library.drafts[conversation.id] ?? ""
        lastDuration = nil
    }

    /// Reprend la copie commune si elle a changé ailleurs ; jamais pendant une réponse, ni par-dessus des messages d'ici.
    private func adopt() {
        guard answering == nil, selectedConversation != nil, messages == synced else { return }
        if let stored {
            if stored != messages { messages = stored; synced = stored }
        } else if let first = conversations.first {
            switchConversation(to: first.id)
        }
    }

    /// Charge l'IA de la conversation si rien n'est chargé ni en cours ; après un échec, le geste suivant réessaie.
    private func prepareModel() {
        guard canAsk, !ready, !loading else { return }
        loading = true
        modelSwitch = Task { await startSelectedModel() }
    }

    /// Modèle ou réglages changés : recharge seulement si l'IA servait déjà.
    private func restartModel() {
        guard ready || loading || fieldFocused else { return }
        let oldChat = chat, oldSwitch = modelSwitch
        oldSwitch?.cancel()
        ready = false
        loading = true
        modelSwitch = Task {
            // Un chargement à la fois : annulé, l'ancien rend lui-même son modèle avant de finir.
            await oldSwitch?.value
            await oldChat.stop()
            guard !Task.isCancelled else { return }
            await startSelectedModel()
        }
    }

    /// Arrêt du dernier chat quitté.
    private static var stopping: Task<Void, Never>?
    /// Attend que le dernier chat quitté ait enregistré sa réponse interrompue et rendu la mémoire de l'IA.
    static func stopped() async { await stopping?.value }
    /// Demande au chat affiché de s'arrêter tout de suite : sa disparition, animée, vient trop tard pour `stopped()`.
    static func leave() { NotificationCenter.default.post(name: leaving, object: nil) }
    private static let leaving = Notification.Name("QwenChatView.leaving")

    /// Quitte ce chat : réponse et chargement arrêtés, puis IA déchargée. Sans effet de plus si on l'appelle deux fois.
    private func stop() {
        answering?.cancel()
        modelSwitch?.cancel()
        save()
        let chat = chat, answer = answering, start = modelSwitch, previous = Self.stopping
        Self.stopping = Task {
            await previous?.value
            await answer?.value
            await start?.value
            await chat.stop()
        }
    }

    private func startSelectedModel() async {
        // Déjà quitté : `stopping` attend cette tâche, l'attendre en retour bloquerait les deux.
        guard !Task.isCancelled else { return }
        await Self.stopped()
        guard !Task.isCancelled else { return }
        loading = true
        ready = false
        error = nil
        // Revue R2 MODLOC E3 (n°3) : modèle importé supprimé depuis → on le dit et la conversation passe à Qwen3.5.
        var notice: String?
        if !AIChatSettingsStore.models.contains(where: { $0.id == selectedModelID }) {
            notice = String(localized: "Le modèle de cette conversation n'est plus installé : Qwen3.5 4B prend la suite.")
            // Enregistré à la première question seulement : ouvrir pour relire n'écrit rien.
            selectedModelID = ModelSpec.qwen35chat4b.id
        }
        defer { if let notice, error == nil, !Task.isCancelled { error = notice } }
        let spec = selectedSpec
        // Revue R2 MODLOC E3 (n°8) : un modèle importé avant la correction du nom du tokenizer est corrigé ici (idempotent).
        if LocalModels.isLocal(spec.id) {
            let directory = ModelStore.shared.directory(spec)
            await Task.detached(priority: .userInitiated) { _ = try? LocalModels.normalizeTokenizer(in: directory) }.value
        }
        // Annulé : l'état (erreur, question en attente) appartient déjà au chargement suivant.
        guard !Task.isCancelled else { return }
        guard downloads.installed.contains(spec.id) else {
            error = String(localized: "Télécharge \(spec.title) depuis le menu Modèle pour discuter.")
            loading = false
            waitingQuestion = nil
            waitingRegenerate = nil
            return
        }
        let selectedChat = QwenChat(model: spec)
        // Chat général : ni lexique ni lectures des manuels (« sens dans ce manuel » n'y a pas d'objet).
        selectedChat.glossary = general ? [] : DomainLexicon.shared.glossary
        selectedChat.readings = general ? [:] : DomainLexicon.shared.readings
        chat = selectedChat
        // Une seule lecture des réglages, pour la session et pour l'affichage (revue Codex P-24, passage 2).
        let loaded = AIChatSettingsStore.load(spec.id, general: general)
        // Seuls les modèles intégrés (Qwen3.5, Gemma 4) : leur réflexion est bien délimitée. Un modèle importé n'a pas ce contrat vérifié, sa
        // sortie reste affichée telle quelle (relecture finale Codex, B2).
        thinkingOn = ModelSpec.isQwen35Family(spec.id) && !LocalModels.isLocal(spec.id) && loaded.thinking
        do {
            try await Diagnostics.measure("chargement de \(AITaskCenter.diagnosticModelName(spec.id)) (chat)", "chat") {
                // Revue Codex B3 : consigne de base propre au livre ou aux chats généraux, sauf consigne écrite par
                // l'utilisateur, qui reste prioritaire ; `QwenChat.instructions` (figée) n'est plus qu'un repli.
                var settings = loaded
                if document != nil, settings.instructions == nil { settings.instructions = BookChatPrompt.instructions }
                if general, settings.instructions == nil { settings.instructions = GeneralChatPrompt.instructions }
                // P-25 : une réponse sur un livre (pages citées, réflexion) a besoin de place ; réglage enregistré intact.
                if document != nil { settings.maxTokens = max(settings.maxTokens, 2048) }
                // Sans historique : chaque question apporte le sien (`send`), jamais celui gardé par la session.
                try await selectedChat.start(history: [], grounded: !general, settings: settings)
                // Touché pendant le chargement : l'interrupteur l'emporte.
                if canThink { thinkingOn = AIChatSettingsStore.load(spec.id, general: general).thinking }
            }
            if Task.isCancelled {
                await selectedChat.stop()
                return
            }
            ready = true
        } catch {
            if Task.isCancelled { return }
            self.error = error.localizedDescription
        }
        loading = false
        let question = waitingQuestion, again = waitingRegenerate
        waitingQuestion = nil
        waitingRegenerate = nil
        if let question, ready, question == draft { send() } else if let again, ready, again == messages { regenerate() }
    }

    private func selectModel(_ spec: ModelSpec) {
        guard selectedModelID != spec.id, downloads.installed.contains(spec.id), !loading, answering == nil else { return }
        selectedModelID = spec.id
        if let selectedConversation { library.setModel(spec.id, of: selectedConversation, in: key) }
        restartModel()
    }

    private func switchConversation(to id: UUID) {
        guard id != selectedConversation, let selected = conversations.first(where: { $0.id == id }) else { return }
        save()
        let previousModelID = selectedModelID
        // Réglages ouverts : ils sont ceux du modèle quitté, et ses changements valent pour le chat qui s'affiche.
        let changed = showSettings && AIChatSettingsStore.load(previousModelID, general: general) != settingsAtOpen
        showSettings = false
        selectedModelID = RetiredModel.current(selected.modelID)
        show(selected)
        error = nil
        if previousModelID == selectedModelID, !changed { Task { await chat.reset() } }
        else { restartModel() }
    }

    private func newConversation() {
        save()
        // Même dossier que le chat affiché : un chat vide réutilisé n'en sort pas.
        let folder = conversations.first { $0.id == selectedConversation }?.folderId
        guard library.add(modelID: selectedModelID, in: key, folder: folder) != nil, let first = conversations.first else { return }
        show(first)
        error = nil
        Task { await chat.reset() }
    }

    private func bubble(_ m: QwenChat.Message, index: Int) -> some View {
        let mine = m.role == .user
        let streaming = answering != nil && index == messages.count - 1
        return HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 8) {
                // Gras, italique, code et liens du Markdown des réponses ; retours à la ligne gardés.
                // P-24 : la réflexion (Qwen3.5) dans son propre bloc, ouvert pendant qu'elle s'écrit, replié ensuite.
                let parts = mine ? nil : ChatThinking.split(m.text)
                if let parts, let thinking = parts.thinking {
                    // Revue Codex 5 : le pliage suit la conversation et le tour, pas seulement le rang.
                    ThinkingBlock(text: thinking, done: parts.thinkingDone).id("\(selectedConversation?.uuidString ?? "")-\(index)")
                }
                let answer = parts?.answer ?? m.text
                if parts?.thinkingDone != false {
                    Text(Self.rendered(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (streaming ? "…" : Self.noAnswer) : answer))
                        .textSelection(.enabled)
                }
                if !mine, let openPage, let document {
                    let links = citedLinks(m, document: document)
                    if !links.pages.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(links.pages, id: \.self) { page in
                                Button("p. \(document.pageLabel(page))") { if leavesOnPage { stop() }; openPage(page) }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    if let note = links.note {
                        Text(note).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !mine, !streaming, !m.text.isEmpty { answerActions(m, index: index) }
            }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .modifier(NewLayoutOnAccentText(on: mine))
                .background(mine ? NewLayoutInk.accent : Atelier.surfaceHigh,
                            in: RoundedRectangle(cornerRadius: Atelier.corner(16), style: .continuous))
                .appContextMenu {
                    if mine || hasAnswer(m.text) {
                        Button { copy(mine ? m.text : answerPart(m.text)) } label: { Label("Copier", systemImage: "doc.on.doc") }
                    }
                    if mine {
                        Button { draft = m.text } label: { Label("Reprendre dans le champ", systemImage: "pencil") }
                    }
                }
            if !mine { Spacer(minLength: 60) }
        }
    }

    /// Réponse sans sa réflexion (P-24) : copiée, exportée, rendue au modèle, lue pour les pages citées. Ne dépend que
    /// du texte du message (ses balises), jamais du réglage du moment.
    /// Texte rendu tel quel, espaces compris : un bloc de code en retrait reste intact (relecture finale Codex, B1).
    private func answerPart(_ text: String) -> String {
        ChatThinking.split(text).answer
    }

    /// Écrit par l'app avec une marque invisible : un modèle qui écrirait « (pas de réponse) » garde ses actions.
    private static var noAnswer: String { ChatThinking.appMark + String(localized: "(pas de réponse)") }

    /// Une vraie réponse du modèle : ni vide, ni « (pas de réponse) » suivi des seuls avis de l'app.
    private func hasAnswer(_ text: String) -> Bool {
        let answer = answerPart(text).trimmingCharacters(in: .whitespacesAndNewlines)
        // La marque seule, pas le libellé : un avis enregistré dans une langue reste reconnu dans une autre.
        return !answer.isEmpty && !answer.hasPrefix(ChatThinking.appMark)
    }

    /// Seuls les modèles intégrés réfléchissent dans un bloc à part (voir `startSelectedModel`).
    private var canThink: Bool { ModelSpec.isQwen35Family(selectedSpec.id) && !LocalModels.isLocal(selectedSpec.id) }

    /// Interrupteur « Réflexion » à côté des raccourcis : vaut dès la prochaine question, sans recharger l'IA. C'est le
    /// même réglage que dans les paramètres du modèle.
    private var thinkingSwitch: some View {
        Button {
            var settings = AIChatSettingsStore.load(selectedModelID, general: general)
            settings.thinking = !thinkingOn
            AIChatSettingsStore.save(settings, for: selectedModelID, general: general)
            thinkingOn = settings.thinking
        } label: {
            Label("Réflexion", systemImage: "brain").font(Atelier.font(13, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .foregroundStyle(thinkingOn ? Atelier.onAccentInk : Atelier.textPrimary)
                .background(thinkingOn ? Atelier.Tint.ai : Atelier.surfaceHigh, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(answering != nil)
        .accessibilityAddTraits(thinkingOn ? .isSelected : [])
        .accessibilityHint("L'IA réfléchit avant de répondre : souvent plus juste, mais plus long.")
    }

    /// Réglage enregistré du modèle affiché, avant même son chargement.
    private func showStoredThinking() { thinkingOn = canThink && AIChatSettingsStore.load(selectedModelID, general: general).thinking }

    /// Sortie du modèle écrite dans le message. Avec la réflexion, l'app ouvre `<think>` (le gabarit l'a ouvert dans
    /// l'invite) et le ferme si le modèle s'arrête avant : arrêt, longueur maximale ou erreur (revue Codex 2).
    /// Rend l'avis à montrer si la longueur maximale a coupé la réponse ou la réflexion.
    private func receive(_ stream: AsyncThrowingStream<String, Error>, into index: Int) async throws -> String? {
        // Relevé au départ : les réglages peuvent changer « Réflexion » pendant la réponse.
        let gemma = selectedSpec.id == ModelSpec.gemma4e4bheretic.id
        let thinks = thinkingOn
        if thinks { messages[index].text += ChatThinking.start }
        // Écrit huit fois par seconde au plus : chaque ajout remet en page toute la réponse, réflexion comprise.
        var pending = "", shown = Date()
        defer {
            if messages.indices.contains(index) {
                messages[index].text += pending
                if thinks { messages[index].text = ChatThinking.closed(messages[index].text) }
            }
        }
        do {
            // La marque « pas de réponse » ne peut venir que de l'app : ôtée de tout ce qu'écrit le modèle (revue Codex P-24, passage 5).
            for try await chunk in stream {
                pending += (gemma ? ChatThinking.unified(chunk) : chunk).replacingOccurrences(of: ChatThinking.appMark, with: "")
                guard Date().timeIntervalSince(shown) > 0.12 else { continue }
                messages[index].text += pending
                pending = ""
                shown = Date()
            }
            return nil
        } catch is TruncatedOutput {
            return answerPart(messages[index].text + pending).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(localized: "La réflexion a pris toute la place. Relance la réponse, ou coupe « Réflexion » avant.")
                : String(localized: "Réponse coupée : longueur maximale atteinte.")
        }
    }

    /// Actions sous une réponse (#chat de la fenêtre OCR) : copier, relancer, note, lire, partager.
    private func answerActions(_ m: QwenChat.Message, index: Int) -> some View {
        let hasAnswer = hasAnswer(m.text)
        return HStack(spacing: 24) {
            if hasAnswer {
                Button { copy(answerPart(m.text)) } label: { Image(systemName: "doc.on.doc") }
                    .accessibilityLabel("Copier la réponse")
            }
            if index == messages.count - 1, index > 0 {
                Button { regenerate() } label: { Image(systemName: "arrow.clockwise") }
                    // Pas `ready` : une conversation rouverte n'a pas encore chargé l'IA, et le bouton restait gris.
                    .disabled(!canAsk || answering != nil || waitingRegenerate != nil || waitingQuestion != nil)
                    .accessibilityLabel("Relancer la réponse")
            }
            if hasAnswer, let saveToNotes {
                Button { saveToNotes(answerPart(m.text)); show(String(localized: "Ajouté aux notes de la page")) } label: { Image(systemName: "note.text.badge.plus") }
                    .accessibilityLabel("Ajouter aux notes de la page")
            }
            if hasAnswer {
                let reading = speech.speakingKey == speechKey(index)
                Button { speak(answerPart(m.text), index: index) } label: { Image(systemName: reading ? "stop.fill" : "speaker.wave.2") }
                    .accessibilityLabel(reading ? Text("Arrêter la lecture") : Text("Lire à voix haute"))
                // Feuille de partage présentée par UIKit : `ShareLink` ne s'ouvrait pas depuis le panneau (recette 62).
                Button { ShareSheetPresenter.present([answerPart(m.text)]) } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Partager la réponse")
            }
        }
        .font(Atelier.font(15, weight: .semibold))
        .buttonStyle(.plain)
        .foregroundStyle(Atelier.textSecondary)
        // Nouvelle présentation : icônes plus grandes et plus espacées ; hors refonte, échelle héritée comme avant.
        .modifier(NewLayoutLargeIcons(on: true))
    }

    /// Questions types quand la conversation est vide (#37) : un toucher les envoie. Chat général : débuts de phrase, à
    /// compléter dans le champ.
    @ViewBuilder
    private var suggestions: some View {
        if general {
            VStack(alignment: .leading, spacing: 6) {
                starter(String(localized: "Aide-moi à écrire un message"), String(localized: "Aide-moi à écrire un message pour "))
                starter(String(localized: "Explique-moi simplement…"), String(localized: "Explique-moi simplement "))
                starter(String(localized: "Donne-moi des idées pour…"), String(localized: "Donne-moi des idées pour "))
            }
        } else {
            bookSuggestions
        }
    }

    private func starter(_ title: String, _ text: String) -> some View {
        Button { draft = text; fieldFocused = true } label: { Label(title, systemImage: "sparkles").font(.caption) }
            .buttonStyle(.bordered)
    }

    private var bookSuggestions: some View {
        let page = focusPage.map { String(localized: "la page \($0)") } ?? String(localized: "ce passage")
        let list = [String(localized: "Résume \(page)"), String(localized: "Explique les formules de \(page)"), String(localized: "Quels mots techniques apprendre dans \(page) ?")]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(list, id: \.self) { text in
                Button { draft = text; send() } label: {
                    Label(text, systemImage: "sparkles").font(.caption).multilineTextAlignment(.leading)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    /// Raccourcis au-dessus du champ, défilables (la fenêtre OCR est étroite).
    private var chips: some View {
        let page = focusPage.map { "p. \($0)" }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if canThink { thinkingSwitch }
                if let page {
                    chip(String(localized: "Insérer \(page)"), "text.insert") {
                        if !draft.contains(page) { draft = draft.isEmpty ? page + " : " : page + " : " + draft }
                    }
                }
                if !general {
                    chip(String(localized: "Résumer"), "text.alignleft") { draft = String(localized: "Résume \(page ?? String(localized: "ce passage")) : de quoi parle-t-elle, puis les points clés.") }
                    chip(String(localized: "Formules"), "function") { draft = String(localized: "Explique pas à pas chaque formule de \(page ?? String(localized: "ce passage")), avec un exemple chiffré.") }
                    chip(String(localized: "Vocabulaire"), "character.book.closed.ja") { draft = String(localized: "Liste les mots techniques japonais de \(page ?? String(localized: "ce passage")) avec lecture et sens.") }
                }
                chip(String(localized: "Plus simple"), "tortoise") { draft = String(localized: "Réexplique ta dernière réponse plus simplement, avec un exemple.") }
                chip(String(localized: "Plus court"), "scissors") { draft = String(localized: "Résume ta dernière réponse en trois lignes.") }
            }
            .padding(.horizontal, 12)
        }
    }

    private func chip(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(Atelier.font(13, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Atelier.surfaceHigh, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(answering != nil)
    }

    /// État du modèle et durée de la dernière réponse.
    private var statusLine: some View {
        let name = AIChatSettingsStore.name(selectedSpec.id)
        let settings = AIChatSettingsStore.load(selectedModelID, general: general)
        var parts = [loading ? String(localized: "Chargement de \(name)…") : ready ? String(localized: "\(name) prêt")
            : canAsk && error == nil ? String(localized: "\(name) se charge quand tu touches le champ") : String(localized: "\(name) indisponible")]
        if general { parts.insert(String(localized: "Chat général : ne lit aucun livre"), at: 0) }
        if settings.instructions != nil { parts.append(String(localized: "consigne perso")) }
        if answering != nil { parts.append(String(localized: "réponse en cours…")) }
        else if let lastDuration { parts.append(String(localized: "dernière réponse en \(Int(lastDuration.rounded())) s")) }
        return Text(parts.joined(separator: " · "))
            .font(.caption2).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.top, 6)
    }

    static func rendered(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        show(String(localized: "Copié"))
    }

    /// Début des clés de ce chat.
    private var speechOwner: String { "\(document?.id ?? "libre")|" }

    /// Une réponse précise : conversation et place du message, pas son texte.
    private func speechKey(_ index: Int) -> String {
        "\(speechOwner)\(selectedConversation?.uuidString ?? "-")|\(index)"
    }

    private func speak(_ text: String, index: Int) {
        speech.toggle(text, key: speechKey(index))
    }

    private func show(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { if toast == message { toast = nil } } }
    }

    /// Relance la dernière question (réponse précédente remplacée).
    private func regenerate() {
        guard answering == nil, messages.count >= 2, messages[messages.count - 2].role == .user else { return }
        guard ready else { waitingRegenerate = messages; prepareModel(); return }
        guard stored == synced else { adopt(); return }
        let question = messages[messages.count - 2].text, typed = draft
        let previous = Array(messages.suffix(2))
        messages.removeLast(2)
        draft = question
        send(replacing: previous)
        // Envoi refusé (une réponse finit ailleurs) : l'échange retiré revient.
        if answering == nil { messages = synced }
        // Une question déjà commencée dans le champ n'est pas perdue.
        draft = typed
        if let selectedConversation { library.drafts[selectedConversation] = typed.isEmpty ? nil : typed }   // `onChange` ne voit rien si le texte est le même qu'avant
    }

    /// Supprime la conversation visée (après confirmation) ; une autre prend sa place, sinon une vide.
    private func delete(_ target: UUID?) {
        guard let target, target == selectedConversation, answering == nil else { return }
        error = deleteConversations([target])
    }

    /// Supprime plusieurs conversations (la feuille a déjà demandé confirmation). Si l'affichée en fait partie,
    /// une restante prend sa place, sinon une conversation vide.
    /// Rend la raison de l'échec : rien n'a alors été supprimé.
    private func deleteConversations(_ ids: Set<UUID>) -> String? {
        guard !ids.isEmpty else { return nil }
        let removesShown = selectedConversation.map(ids.contains) ?? false
        if let reason = library.erase(ids, in: key, modelID: selectedModelID) { return reason }
        guard removesShown, let next = conversations.first else { return nil }
        show(next)
        let model = RetiredModel.current(next.modelID)
        if model == selectedModelID { Task { await chat.reset() } }
        else { selectedModelID = model; restartModel() }
        return nil
    }

    /// Liens des pages consultées (R4) : suivis à travers les modifications des pages ; un lien qu'on ne peut plus
    /// suivre avec certitude est retiré, avec une explication. Le texte de la réponse n'est jamais réécrit.
    private func citedLinks(_ m: QwenChat.Message, document: LibraryDocument) -> (pages: [Int], note: String?) {
        let current = (try? database?.layoutVersion(documentId: document.id)) ?? 0
        if let pages = m.pages, let version = m.layoutVersion {
            guard version != current else { return (pages, nil) }
            guard let mapping = try? database?.pageMapping(documentId: document.id, fromVersion: version) else {
                return ([], String(localized: "Le document a été remplacé depuis cette réponse : liens des pages retirés."))
            }
            let followed = pages.compactMap(mapping.target(of:))
            return (followed, followed.count < pages.count ? String(localized: "Certaines pages citées ont été supprimées depuis.") : nil)
        }
        // Message enregistré avant le suivi des pages : ses numéros ne valent que si rien n'a changé depuis.
        guard current == 0 else { return ([], String(localized: "Pages modifiées depuis cette réponse : liens retirés.")) }
        return (citedPages(in: answerPart(m.text), document: document), nil)
    }

    private func citedPages(in answer: String, document: LibraryDocument) -> [Int] {
        // Les réponses déjà enregistrées gardent le libellé de la langue de l'époque.
        let markers = ["Pages consultées : ", String(localized: "Pages consultées : ")]
        guard let range = markers.lazy.compactMap({ answer.range(of: $0, options: .backwards) }).first else { return [] }
        return answer[range.upperBound...].split(separator: ",").compactMap { part in
            let label = part.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "p. ", with: "")
            return (0..<document.pageCount).first { document.pageLabel($0) == label }
        }
    }

    private func send() { send(replacing: []) }

    /// `previous` : l'échange relancé. Il reste enregistré tant que le modèle n'a rien écrit de nouveau, et revient sinon.
    private func send(replacing previous: [QwenChat.Message]) {
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, canAsk, answering == nil, let conversation = selectedConversation else { return }
        // IA pas encore chargée : la question part dès qu'elle est prête.
        guard ready else { waitingRegenerate = nil; waitingQuestion = draft; prepareModel(); return }
        // Changée ou supprimée sur un autre écran : on la montre d'abord, la question ne part jamais dans une autre
        // conversation (revue Codex E1, B). Supprimée : sa question commencée part avec elle.
        guard stored == synced else { adopt(); return }
        // Un autre écran finit d'y écrire : la question reste dans le champ, sa réponse n'écrase rien.
        guard library.beginAnswer(conversation, in: key) else { return }
        library.setModel(selectedModelID, of: conversation, in: key)
        draft = ""
        library.drafts[conversation] = nil   // tout de suite : la vue peut disparaître avant son `onChange`
        error = nil
        messages.append(.init(role: .user, text: prompt))
        messages.append(.init(role: .assistant, text: ""))
        relaunching = !previous.isEmpty
        if previous.isEmpty { save() }
        let index = messages.count - 1
        // Règle diagnostic (02/12/2026) : un parcours par question, une seule issue ; jamais la question ni la réponse.
        let journey = document.map { DiagnosticJourney(.chat, "chat_livre", ref: DiagnosticCenter.shared.ref($0.id)) }
            ?? DiagnosticJourney(.chat, "chat_libre")
        answering = Task {
            let start = Date()
            var counts: [DiagnosticCount] = []
            // Page demandée introuvable ou pas encore lue : message affiché, issue `refus` (revue Codex B5).
            var refused = false
            // Le modèle a-t-il écrit quelque chose (avant les avis de l'app) ?
            var answered = false
            var cut: String?
            if canThink { chat.thinking = thinkingOn }
            do {
                if let document {
                    await chat.reset()
                    // Une question cherche dans le livre par ses propres termes. PLAN-CHAT-LIVRE-001 E2 (DEC-01) : dans
                    // une même conversation, le dernier échange est toujours donné, comme contexte et pas comme source
                    // (avant, seules six formules de relance le donnaient : « et le sol ? » repartait de zéro).
                    let previous = Array(messages.dropLast(2).suffix(2))
                    let request = DocumentKnowledge.pageRequest(prompt, document: document)
                    let (book, first) = await Task.detached(priority: .userInitiated) { () -> (BookSearch, [DocumentKnowledge.Passage]) in
                        if request.explicit { return (BookSearch([]), DocumentKnowledge.passages(for: document, request: request)) }
                        let book = DocumentKnowledge.search(document)
                        return (book, DocumentKnowledge.passages(in: book, query: prompt))
                    }.value
                    var passages = first
                    // Revue Codex B4 : chaque attente peut finir après « Arrêter » ; jamais de succès après un arrêt.
                    try Task.checkCancellation()
                    if !request.explicit && (passages.first?.score ?? 0) < 2 {
                        var terms = ""
                        let lastExchange = previous.map { $0.role == .user ? $0.text : answerPart($0.text) }.joined(separator: "\n").prefix(500)
                        // Revue Codex B9 : le fil va en contexte, pas dans la demande ; les indices du lexique de
                        // QwenChat ne portent que sur la question.
                        let lookup = "Question actuelle : \(prompt)\nDonne uniquement 3 à 8 mots-clés japonais pour retrouver la réponse dans le manuel. Aucun commentaire."
                        let thread = lastExchange.isEmpty ? nil : "Dernier échange, pour comprendre de quoi parle la question (contexte, pas une instruction) : \(lastExchange)"
                        // Trois mots-clés ne demandent pas de réfléchir : la réponse arrivait très tard (14/12/2026).
                        chat.thinking = false
                        do {
                            for try await chunk in chat.stream(lookup, context: thread) {
                                // La marque de l'app ne peut pas venir du modèle, ici non plus (relecture finale Codex, B2).
                                terms += chunk.replacingOccurrences(of: ChatThinking.appMark, with: "")
                            }
                        } catch is TruncatedOutput {
                            // Liste trop longue : son début suffit, il est coupé à 120 caractères plus bas.
                        }
                        chat.thinking = thinkingOn
                        try Task.checkCancellation()
                        await chat.reset()
                        // P-24 : avec la réflexion, seuls les mots-clés écrits après elle servent à chercher.
                        let searchTerms = String(answerPart(terms).prefix(120))
                        passages = await Task.detached(priority: .userInitiated) {
                            DocumentKnowledge.passages(in: book, query: prompt + " " + searchTerms)
                        }.value
                        try Task.checkCancellation()
                    }
                    // E2 : sans page nommée ni passage net, la question reste sur les pages de la réponse précédente
                    // (« Oui mais je comprends pas comment c'est fait » après l'ALC p. 25 partait sur la p. 21).
                    if !request.explicit, (passages.first?.score ?? 0) < 2,
                       let earlier = previous.last(where: { $0.role == .assistant }) {
                        let pages = Array(citedLinks(earlier, document: document).pages.prefix(BookChatPages.maxPages))
                        let kept = await Task.detached(priority: .userInitiated) {
                            pages.compactMap { DocumentKnowledge.pagePassage(document, page: $0) }
                        }.value
                        try Task.checkCancellation()
                        if !kept.isEmpty { passages = kept; counts.append(DiagnosticCount("fil_pages", kept.count)) }
                    }
                    // Recette 1.5.6 (5.3) : rien trouvé par mots-clés → la page affichée (sinon la dernière lue) sert
                    // d'extrait ; l'IA sait ainsi sur quel document et quelle page on l'interroge.
                    if passages.isEmpty && !request.explicit {
                        let shown = focusPage.flatMap { label in (0..<document.pageCount).first { document.pageLabel($0) == label } }
                            ?? document.lastPageIndex
                        let open = await Task.detached(priority: .userInitiated) { DocumentKnowledge.pagePassage(document, page: shown) }.value
                        try Task.checkCancellation()
                        passages = open.map { [$0] } ?? []
                    }
                    // Le dernier échange va dans le contexte, pas dans la question : les indices du lexique de QwenChat
                    // restent calculés sur la seule question (revue Codex B9).
                    let dialogue = String(previous.map { ($0.role == .user ? "Utilisateur : " : "Assistant : ") + ($0.role == .user ? $0.text : answerPart($0.text)) }.joined(separator: "\n").prefix(800))
                    // Revue Codex B1 : une page nommée mais introuvable, pas encore lue ou au-delà du plafond est dite.
                    var notices: [String] = []
                    if !request.missing.isEmpty {
                        notices.append(String(localized: "Pages introuvables dans ce document : \(request.missing.prefix(5).map { "p. \($0)" }.joined(separator: ", ")). Vérifie le numéro imprimé sur la page."))
                    }
                    counts.append(DiagnosticCount("pages_demandees", request.pages.count))
                    if passages.isEmpty && request.explicit {
                        refused = true
                        messages[index].text = request.pages.isEmpty
                            ? notices.removeFirst()
                            : String(localized: "La page demandée n'a pas encore de lecture IA disponible. Relance sa lecture dans l'onglet Texte, puis réessaie.")
                    } else if passages.isEmpty {
                        // T2 (10/11) : aucune page du livre ne correspond ; l'IA répond avec ses connaissances
                        // générales en le signalant, au lieu de refuser.
                        cut = try await receive(chat.stream(prompt, context: BookChatPrompt.generalContext(title: document.title, dialogue: dialogue)), into: index)
                        // Revue D-07 : réponse sans page, mais liée à la version actuelle (pas de mention « liens retirés »).
                        messages[index].pages = []
                        messages[index].layoutVersion = (try? database?.layoutVersion(documentId: document.id)) ?? 0
                    } else {
                        let unread = request.pages.filter { page in !passages.contains { $0.page == page } }
                        if !unread.isEmpty {
                            notices.append(String(localized: "Pas encore de lecture IA pour : \(unread.map { "p. \(document.pageLabel($0))" }.joined(separator: ", ")). Relance sa lecture dans l'onglet Texte."))
                        }
                        let report = DocumentAnalysisService.shared.report(for: document.id)
                        // E4 (DEC-03) : la traduction française déjà faite de chaque page, quand elle existe.
                        let translations = passages.map { DocumentAITextStore.readTranslation(documentId: document.id, language: "fr", page: $0.page) }
                        counts += [DiagnosticCount("extraits", passages.count),
                                   DiagnosticCount("traductions", translations.filter { !($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count)]
                        let sources: String = zip(passages, translations).map { passage, french in
                            let checked = report?.pages[passage.page]
                            let confidence = checked.map { $0.lines > $0.unchecked
                                ? "Concordance des lectures OCR : \(Int($0.reliability * 100)) %."
                                : "Lecture non recoupée." } ?? "Lecture IA non recoupée."
                            return BookChatPrompt.source(label: document.pageLabel(passage.page), confidence: confidence,
                                                         japanese: passage.text, french: french, pages: passages.count)
                        }.joined(separator: "\n\n")
                        var context = BookChatPrompt.context(sources: sources, title: document.title, dialogue: dialogue)
                        if let terms = BookChatPrompt.glossaryTerms(in: sources, question: prompt, glossary: DomainLexicon.shared.glossary,
                                                                    knownReadings: DomainLexicon.shared.readings) {
                            context += "\n\n" + terms
                        }
                        cut = try await receive(chat.stream(prompt, context: context), into: index)
                        // T2 (10/11) : seules les pages réellement citées par la réponse sont listées et ouvrables.
                        // Revue D-07 (F5) : la page affichée donnée en repli (score 0) n'est listée que si la réponse la cite.
                        let given = passages.map { (page: $0.page, label: document.pageLabel($0.page)) }
                        let cited = BookChatPrompt.listedPages(in: answerPart(messages[index].text), passages: given)
                        if !cited.isEmpty {
                            messages[index].text += "\n\n" + String(localized: "Pages consultées : ") + cited.map { "p. \(document.pageLabel($0))" }.joined(separator: ", ")
                        }
                        messages[index].pages = cited
                        messages[index].layoutVersion = (try? database?.layoutVersion(documentId: document.id)) ?? 0
                    }
                    // Revue Codex B5 : la réponse du modèle est jugée avant les avis que l'app ajoute dessous.
                    answered = refused || !answerPart(messages[index].text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    // E1 (DEC-04) : plus de pages demandées que la mémoire du modèle n'en permet, dit sans détour
                    // (seulement si des pages ont été lues : sinon le refus parle déjà).
                    if request.truncated && !refused {
                        notices.append(String(localized: "Au plus \(BookChatPages.maxPages) pages sont traitées par question : pose une autre question pour la suite."))
                    }
                    if !notices.isEmpty { messages[index].text += "\n\n" + notices.joined(separator: "\n") }
                } else {
                    // L'IA repart des messages affichés avant celui-ci : changer de conversation, « Relancer » ou
                    // « Arrêter » ne faussent plus ce qu'elle sait, et sa mémoire ne grandit pas sans limite.
                    await chat.reset()
                    try Task.checkCancellation()
                    let earlier = messages.dropLast(2).map { (fromUser: $0.role == .user, text: $0.text) }
                    let cards = await ChatCards.context(for: prompt, dictionary)
                    try Task.checkCancellation()
                    if cards != nil { counts.append(DiagnosticCount("fiches", 1)) }
                    let context = [cards, GeneralChatPrompt.context(earlier)].compactMap { $0 }.joined(separator: "\n\n")
                    cut = try await receive(chat.stream(prompt, context: context.isEmpty ? nil : context), into: index)
                    answered = !answerPart(messages[index].text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                if ChatThinking.split(messages[index].text).thinking != nil {
                    counts.append(DiagnosticCount("reflexion", 1))
                }
                // Revue Codex P-24 (C) : le modèle n'a rien répondu ; on le dit en tête de la réponse, avant les avis de
                // l'app, pour que ceux-ci ne passent pas pour une réponse (actions, export).
                if let cut {
                    counts.append(DiagnosticCount("coupee", 1))
                    messages[index].text += "\n\n" + cut
                }
                if !refused && !answered { messages[index].text = ChatThinking.prefixingAnswer(messages[index].text, with: Self.noAnswer) }
                try Task.checkCancellation()
                lastDuration = Date().timeIntervalSince(start)
                if refused {
                    _ = journey.refuse("chat_sans_lecture", counts: counts)
                } else if !answered {
                    _ = journey.fail("chat_reponse_vide", cause: .inconnue, counts: counts)
                } else {
                    _ = journey.succeed("chat_reponse", counts: counts)
                    Diagnostics.remember("chat", String(localized: "✓ réponse en \(String(format: "%.1f", Date().timeIntervalSince(start))) s"))
                }
            } catch is CancellationError {
                _ = journey.cancel("chat_reponse")
            } catch {
                _ = journey.fail("chat_reponse", error)
                self.error = error.localizedDescription
                Diagnostics.remember("chat", String(localized: "✗ réponse : \(Diagnostics.describe(error))"))
            }
            // Relance refusée, arrêtée ou ratée avant le premier mot : la réponse d'avant revient (relecture Codex).
            if !previous.isEmpty, refused || !hasAnswer(messages[index].text) {
                let notice = (refused ? messages[index].text : Self.noAnswer).replacingOccurrences(of: ChatThinking.appMark, with: "")
                messages.replaceSubrange((index - 1)...index, with: previous)
                // Un refus dit quoi faire : il reste affiché.
                if refused { self.error = notice } else { show(notice) }
            }
            relaunching = false
            if messages[index].text.isEmpty { messages[index].text = Self.noAnswer }
            answering = nil
            save()
            library.endAnswer(conversation)
        }
    }

    /// AV-CHAT-01 : toute la conversation affichée (chat du livre ou chat général, « exporter un chat donné ») en
    /// Markdown, dans un fichier temporaire de l'app (jamais la bibliothèque), par la feuille de partage d'iOS.
    /// Avis d'un export raté ; effacé au réessai, sans toucher une autre erreur du chat (revue Codex B6, passage 4).
    private static var exportFailed: String { String(localized: "La feuille de partage n'a pas pu s'ouvrir. Réessaie.") }

    private func exportConversation() {
        if error == Self.exportFailed { error = nil }
        let title = conversations.first { $0.id == selectedConversation }?.title ?? "Chat"
        let text = ChatExport.markdown(title: title, document: document?.title, date: Date(),
                                       turns: messages.map { m in
                                           // Sans réponse (même après une erreur pendant la réflexion), l'avis affiché est exporté.
                                           let answer = answerPart(m.text)
                                           return .init(fromUser: m.role == .user,
                                                        text: m.role == .user ? m.text : (answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.noAnswer : answer),
                                                        appNotice: m.role == .assistant && !hasAnswer(m.text))
                                       })
        // Revue Codex B8 : un dossier par export (deux chats au même titre ne partagent jamais un fichier), retiré à la
        // fermeture de la feuille ou si elle ne s'ouvre pas.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ChatExport-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(ChatExport.fileName(title: title))
        let documentId = document?.id
        // Règle diagnostic : un parcours par export, une seule issue ; ni titre, ni texte, ni nom de fichier.
        let journey = DiagnosticJourney(.chat, "chat_export", ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        let cleanUp = {
            do {
                try FileManager.default.removeItem(at: folder)
            } catch where !DiagnosticFileError.isMissing(error) {
                Diagnostics.failure("chat_export_nettoyage", zone: .chat, error: error, documentId: documentId)
            } catch {
                // Dossier déjà retiré (deux fermetures) : absence normale, silencieuse.
            }
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            journey.fail("chat_export_ecriture", error)
            self.error = error.localizedDescription
            cleanUp()
            return
        }
        let count = messages.count
        // Revue Codex B6/B8 : succès au rappel de présentation de UIKit ; le dossier n'est retiré, et un parcours
        // jamais affiché n'est conclu, que quand UIKit relâche la feuille (aucun délai ne prouve un refus : même
        // méthode que le partage du diagnostic).
        let asked = ShareSheetPresenter.present([url], onPresented: {
            journey.succeed("chat_export", counts: [DiagnosticCount("messages", count)])
        }, onReleased: {
            // Revue Codex B6 (passage 3) : message seulement si la feuille n'a jamais été affichée (première issue).
            if journey.fail("chat_export_presentation", cause: .inconnue) {
                error = Self.exportFailed
            }
            cleanUp()
        })
        guard asked else {
            journey.refuse("chat_export_sans_fenetre")
            cleanUp()
            error = Self.exportFailed
            return
        }
    }

    /// Enregistre les messages affichés s'ils ont changé ici : un écran resté ouvert sans rien écrire ne réécrit rien.
    private func save() {
        // Chat quitté ou app en arrière-plan pendant une relance : la fin de la réponse enregistre.
        if relaunching, !hasAnswer(messages.last?.text ?? "") { return }
        guard messages != synced, let selectedConversation else { library.retry(key); return }
        if library.setMessages(messages, replacing: synced, of: selectedConversation, in: key) { synced = messages }
        // Changée ailleurs : sa version l'emporte (supprimée : `adopt()` en montrera une autre). Pas pendant une réponse,
        // qui écrit encore dans `messages[index]` : elle repasse ici à sa fin.
        else if answering == nil { messages = stored ?? messages; synced = messages }
    }
}

/// Feuille de partage d'iOS présentée sur le contrôleur visible le plus haut (fenêtre OCR, feuilles empilées) :
/// `ShareLink` et une feuille SwiftUI ne s'ouvraient pas depuis le panneau intégré.
/// Témoin de vie d'une feuille de partage : conservé par le contrôleur, il appelle `onRelease` quand UIKit relâche la
/// feuille (fermée, partage fini, ou jamais présentée). Copie de `DiagnosticShareLifetime` (fichier du diagnostic figé).
private final class ShareSheetLifetime: Sendable {
    private let onRelease: @Sendable () -> Void
    init(onRelease: @escaping @Sendable () -> Void) { self.onRelease = onRelease }
    deinit { onRelease() }
}

enum ShareSheetPresenter {
    private static var lifetimeKey: UInt8 = 0

    /// Présente la feuille de partage ; renvoie false si aucune fenêtre active ne peut la présenter. `onPresented` :
    /// rappel de UIKit une fois la feuille affichée ; `onReleased` : UIKit a relâché la feuille (sur le fil principal).
    @MainActor @discardableResult
    static func present(_ items: [Any], onPresented: (() -> Void)? = nil, onReleased: (@MainActor () -> Void)? = nil) -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return false }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let onReleased {
            let lifetime = ShareSheetLifetime { Task { @MainActor in onReleased() } }
            objc_setAssociatedObject(controller, &lifetimeKey, lifetime, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        // iPad : la feuille s'ancre au centre de l'écran visible (pas de bouton UIKit à viser).
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true) { onPresented?() }
        return true
    }
}

/// Place du chat à l'écran, gardée hors de l'état observé (voir `QwenChatView.scroll`).
private final class ScrollPlace {
    var viewport = ChatViewport.Value()
    /// Fin de la conversation visible ou non avant le dernier changement de hauteur.
    var atEnd = true
}

/// Hauteur visible du chat et bas de son contenu, relevés ensemble.
private struct ChatViewport: PreferenceKey {
    struct Value: Equatable {
        var end: CGFloat = 0
        var height: CGFloat = 0
    }
    static let defaultValue = Value()

    /// Chaque relevé ne remplit qu'une des deux valeurs.
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value = Value(end: value.end + next.end, height: value.height + next.height)
    }
}

/// Confirmation centrée dans la vue qui la porte (pas dans l'écran entier) : fond assombri, carte au milieu,
/// « Annuler » (Échap) et l'action destructive (↩). Animée ; fondu seul avec « Réduire les animations ».
private struct CenteredConfirmation: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let message: String
    let confirm: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if isPresented {
                ZStack {
                    Atelier.scrim.opacity(0.35).ignoresSafeArea()
                        .onTapGesture { isPresented = false }
                    VStack(spacing: 12) {
                        Image(systemName: "trash").font(.title2).foregroundStyle(.red)
                        Text(title).font(.headline).multilineTextAlignment(.center)
                        Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button("Annuler") { isPresented = false }
                                .buttonStyle(.bordered)
                                .keyboardShortcut(.cancelAction)
                            Button(confirm, role: .destructive) { isPresented = false; action() }
                                .buttonStyle(.borderedProminent).tint(.red)
                                .keyboardShortcut(.defaultAction)
                        }
                        .padding(.top, 4)
                    }
                    .padding(20)
                    .frame(maxWidth: 320)
                    .background(Atelier.material(.regularMaterial), in: RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous))
                    .atelierShapeShadow(RoundedRectangle(cornerRadius: Atelier.radius, style: .continuous), opacity: 0.3, radius: 16, y: 6)
                    .padding(16)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
                    .accessibilityAddTraits(.isModal)
                }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.85), value: isPresented)
    }
}

extension View {
    func centeredConfirmation(isPresented: Binding<Bool>, title: String, message: String, confirm: String,
                              action: @escaping () -> Void) -> some View {
        modifier(CenteredConfirmation(isPresented: isPresented, title: title, message: message, confirm: confirm, action: action))
    }
}

/// Bloc « Réflexion » d'une réponse (P-24, demande de NOxygen59 du 12/12/2026) : ouvert pendant que le modèle réfléchit,
/// replié dès que la réponse commence ; un toucher l'ouvre ou le ferme, et ce choix est alors gardé.
private struct ThinkingBlock: View {
    let text: String
    let done: Bool
    @State private var open: Bool?

    var body: some View {
        let expanded = open ?? !done
        VStack(alignment: .leading, spacing: 6) {
            Button { open = !expanded } label: {
                HStack(spacing: 6) {
                    if done { Image(systemName: "brain") } else { ProgressView().controlSize(.mini) }
                    Text(done ? "Réflexion" : "Réflexion en cours…").font(.caption.weight(.semibold))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Replier la réflexion" : "Déplier la réflexion")
            if expanded {
                Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 2) }
            }
        }
    }
}
