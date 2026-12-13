// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import GLMOCRKit
import SwiftUI

/// Fenêtres ouvertes sur l'accueil : chat d'un livre, conversations, notes, pages en boucle. Hors des vues : la fermeture des Réglages reconstruit tout l'accueil
/// (`RootView.id`), et les fenêtres doivent y survivre.
@MainActor
final class ChatWindow: ObservableObject {
    static let shared = ChatWindow()
    @Published var documentId: String? { didSet { if documentId != nil { front = .chat } } }
    /// Ouverte par « Conversations » : reste là sans livre choisi.
    @Published var listing = false { didSet { if listing { front = .chat } } }
    @Published var notes = false { didSet { if notes { front = .notes } } }
    /// Livre dont on regarde les pages en boucle.
    @Published var loops: String? { didSet { if loops != nil { front = .loops } } }
    enum Kind { case chat, notes, loops }
    /// Fenêtres ouvertes ensemble : la dernière ouverte ou touchée par son en-tête est devant.
    @Published var front = Kind.chat

    func close() { documentId = nil; listing = false }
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
        document != nil || (window.listing && ownerUnlocked && model.openDocumentId == nil)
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
        content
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
                            .zIndex(window.front == .loops ? 1 : 0)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: isOpen)
                .animation(.easeOut(duration: 0.18), value: notesOpen)
                .animation(.easeOut(duration: 0.18), value: loopsBook?.id)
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
                if wide || document == nil {
                    ConversationList(document: document, onOpen: show)
                        .frame(maxWidth: wide ? 318 : .infinity)
                    if wide { Divider().overlay(Atelier.hairline) }
                }
                if let document {
                    QwenChatView(document: document, openPage: { open(document, at: $0) }, leavesOnPage: true,
                                 openBook: { window.documentId = $0.id }, listBeside: wide, database: model.database)
                        .id(document.id)
                } else if wide {
                    Text("Choisis une conversation.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func show(_ document: LibraryDocument, _ conversation: UUID) {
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
                  window.documentId == nil, !window.listing else { return }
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
            guard model.openRequestSerial == serial, window.documentId == nil, !window.listing else { return }
            model.latestReadingPage[document.id] = page
            model.openDocumentId = document.id
        }
    }
}
