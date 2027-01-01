// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Combine
import ReaderCore
import GLMOCRKit
import SwiftUI
import UIKit

/// Fenêtres ouvertes sur l'accueil : chat d'un livre ou général, conversations, notes, pages en boucle. Hors des vues : la fermeture des Réglages reconstruit tout l'accueil
/// (`RootView.id`), et les fenêtres doivent y survivre.
@MainActor
final class ChatWindow: ObservableObject {
    static let shared = ChatWindow()

    /// Seule une nouvelle relance publie un bilan non nul. L'ancien reste en mémoire, même pendant une analyse ordinaire.
    @Published private(set) var retryID: String?

    private init() {
        let service = DocumentAnalysisService.shared
        service.$loopOutcomes.dropFirst().filter { $0 != nil }.map { $0?.documentId }
            .merge(with: service.$progress.filter { $0 == nil }.map { _ in String?.none })
            .removeDuplicates()
            .assign(to: &$retryID)
    }

    @Published var documentId: String? { didSet { if documentId != nil { general = false; front = .chat } } }
    /// Chat sans livre affiché ; un livre choisi prend sa place, et inversement.
    @Published var general = false { didSet { if general { documentId = nil; front = .chat } } }
    /// Ouverte par « Conversations » : reste là sans livre choisi.
    @Published var listing = false { didSet { if listing { front = .chat } } }
    @Published var notes = false { didSet { if notes { front = .notes } } }
    /// Livre dont on regarde les pages en boucle.
    @Published var loops: String? { didSet { if loops != nil { front = .loops } } }
    enum Kind { case chat, notes, loops }
    /// Fenêtres ouvertes ensemble : la dernière ouverte ou touchée par son en-tête est devant.
    @Published var front = Kind.chat

    func close() { documentId = nil; general = false; listing = false }
}

/// Fenêtres du chat et des notes posées sur l'accueil (PLAN-FENETRES-APP-001, E2 et E4). Elles remplacent des écrans iOS, qui pouvait empêcher
/// ensuite l'ouverture d'un livre (recette iPad 1.5.5, 10.3).
struct ChatWindowLayer: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var window = ChatWindow.shared
    @AppStorage(OwnerMode.unlockedKey) private var ownerUnlocked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `nil` dès qu'un livre s'ouvre, que le livre du chat disparaît ou passe en manga, ou que l'app est reverrouillée.
    private var document: LibraryDocument? {
        guard ownerUnlocked, model.openDocumentId == nil else { return nil }
        return model.documents.first { $0.id == window.documentId && $0.capabilities.chat }
    }

    private var isOpen: Bool {
        document != nil || window.general && ownerUnlocked && model.openDocumentId == nil
            || (window.listing && ownerUnlocked && model.openDocumentId == nil)
    }

    /// Dernière note touchée : elle seule ouvre son livre.
    @State private var noteToOpen: String?

    private var notesOpen: Bool { window.notes && model.openDocumentId == nil }

    private var loopsBook: LibraryDocument? {
        guard model.openDocumentId == nil else { return nil }
        return model.documents.first { $0.id == window.loops && $0.capabilities.study }
    }

    private var appearing: AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)) }

    func body(content: Content) -> some View {
        let retryBook = window.retryID.flatMap { id in model.documents.first { $0.id == id } }
        content
            .disabled(retryBook != nil)
            .allowsHitTesting(retryBook == nil)
            .overlay {
                GeometryReader { geo in
                    if isOpen {
                        AppWindow(key: "window.chat", title: document?.title ?? String(localized: "Conversations"), area: geo.size,
                                  initial: CGSize(width: 1040, height: 850), onFront: { window.front = .chat },
                                  onClose: window.close) { inside }
                            .transition(appearing)
                            .zIndex(window.front == .chat ? 1 : 0)
                    }
                    if notesOpen {
                        AppWindow(key: "window.notes", title: String(localized: "Notes"), area: geo.size,
                                  initial: CGSize(width: 860, height: 780), onFront: { window.front = .notes },
                                  onClose: { window.notes = false }) { NotesView(onOpen: open) }
                            .transition(appearing)
                            .zIndex(window.front == .notes ? 1 : 0)
                    }
                    if let book = loopsBook {
                        OvisLoopsWindow(document: book, area: geo.size, onFront: { window.front = .loops }) { window.loops = nil }
                            .id(book.id)
                            .transition(appearing)
                            .zIndex(retryBook != nil ? 2 : (window.front == .loops ? 1 : 0))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: isOpen)
                .animation(.easeOut(duration: 0.18), value: notesOpen)
                .animation(.easeOut(duration: 0.18), value: loopsBook?.id)
            }
            // L'accueil reste monté sous le lecteur, même si une notification change le livre en arrière-plan.
            .background {
                if let retryBook {
                    RetryPresentation(book: retryBook, model: model).id(retryBook.id)
                }
            }
            // Fermée pour une autre raison que son bouton : elle ne revient pas toute seule.
            .onChange(of: isOpen) { if !$0 { window.close() } }
            .onChange(of: notesOpen) { if !$0 { window.notes = false; noteToOpen = nil } }
            .onChange(of: loopsBook?.id) { if $0 == nil { window.loops = nil } }
            .onChange(of: document?.id) { if $0 == nil { window.documentId = nil } }
    }

    /// Large : liste de toutes les conversations à gauche, chat à droite. Étroit : l'un ou l'autre, la liste s'ouvre alors
    /// par le titre de la conversation.
    private var inside: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 720
            HStack(spacing: 0) {
                if wide || document == nil && !window.general {
                    ConversationList(document: document, general: window.general, onOpen: show)
                        .frame(maxWidth: wide ? 318 : .infinity)
                    if wide { Divider().overlay(Atelier.hairline) }
                }
                if let document {
                    QwenChatView(document: document, openPage: { open(document, at: $0) }, leavesOnPage: true,
                                 openBook: { window.documentId = $0.id }, listBeside: wide, database: model.database)
                        .id(document.id)
                } else if window.general {
                    QwenChatView(openBook: { window.documentId = $0.id }, listBeside: wide, dictionary: model.dictionary)
                } else if wide {
                    Text("Choisis un chat à gauche, ou commence-en un nouveau.").foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func show(_ document: LibraryDocument?, _ conversation: UUID) {
        guard let document else {
            ChatLibrary.shared.shown[.free] = conversation
            window.general = true
            return
        }
        ChatLibrary.shared.shown[.book(document.id)] = conversation
        window.documentId = document.id
    }

    /// Note touchée : le chat ouvert à côté s'arrête et s'enregistre d'abord, puis le livre s'ouvre à la page de la note.
    private func open(_ note: PageComment) {
        QwenChatView.leave()
        window.close()
        noteToOpen = note.id
        let serial = model.openRequestSerial
        Task {
            await QwenChatView.stopped()
            guard model.openRequestSerial == serial, noteToOpen == note.id, window.notes,
                  window.retryID == nil, window.documentId == nil, !window.general, !window.listing else { return }
            model.open(note)
        }
    }

    /// Page citée touchée : la fenêtre se ferme (conversation enregistrée), puis le livre s'ouvre à cette page une fois
    /// l'IA du chat arrêtée. Un autre livre ouvert entre-temps l'emporte.
    private func open(_ document: LibraryDocument, at page: Int) {
        window.close()
        let serial = model.openRequestSerial
        Task {
            await QwenChatView.stopped()
            guard model.openRequestSerial == serial, window.retryID == nil, window.documentId == nil, !window.general, !window.listing else { return }
            model.latestReadingPage[document.id] = page
            model.openDocumentId = document.id
        }
    }
}

/// Au-dessus des barres de la racine, sans faire disparaître le lecteur : son onDisappear ferme le PDF.
private struct RetryPresentation: UIViewControllerRepresentable {
    let book: LibraryDocument
    let model: AppModel

    final class Anchor: UIViewController {
        var panel: UIViewController?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let panel, panel.presentingViewController == nil else { return }
            view.window?.endEditing(true)
            present(panel, animated: false)
        }
    }

    func makeUIViewController(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.view.isUserInteractionEnabled = false
        let panel = UIHostingController(rootView: VStack(spacing: 0) {
            Text(String(localized: "Pages en boucle") + " · " + book.title).font(.headline).padding()
            Divider()
            OvisLoopsView(document: book)
        }.background(Atelier.surface).tint(Atelier.Tint.read).environmentObject(model))
        panel.modalPresentationStyle = .overFullScreen
        panel.isModalInPresentation = true
        anchor.panel = panel
        return anchor
    }

    func updateUIViewController(_ controller: Anchor, context: Context) {}

    static func dismantleUIViewController(_ controller: Anchor, coordinator: ()) {
        // UIKit peut avoir confié la présentation à un parent : ne fermer que notre panneau.
        let panel = controller.panel
        controller.panel = nil
        if panel?.presentingViewController != nil { panel?.dismiss(animated: false) }
    }
}
