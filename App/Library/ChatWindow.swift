// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import GLMOCRKit
import SwiftUI

/// Livre dont le chat est ouvert sur l'accueil. Hors des vues : la fermeture des Réglages reconstruit tout l'accueil
/// (`RootView.id`), et la fenêtre doit y survivre.
@MainActor
final class ChatWindow: ObservableObject {
    static let shared = ChatWindow()
    @Published var documentId: String?
    /// Ouverte par « Conversations » : reste là sans livre choisi.
    @Published var listing = false

    func close() { documentId = nil; listing = false }
}

/// Fenêtre du chat posée sur l'accueil (PLAN-FENETRES-APP-001, E2). Elle remplace la feuille iOS, qui pouvait empêcher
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

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    if isOpen {
                        AppWindow(id: "chat", title: document?.title ?? String(localized: "Conversations"), area: geo.size,
                                  initial: CGSize(width: 1040, height: 850), onClose: window.close) { inside }
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: isOpen)
            }
            // Fermée pour une autre raison que son bouton : elle ne revient pas toute seule.
            .onChange(of: isOpen) { if !$0 { window.close() } }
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
