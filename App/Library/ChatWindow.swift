// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Livre dont le chat est ouvert sur l'accueil. Hors des vues : la fermeture des Réglages reconstruit tout l'accueil
/// (`RootView.id`), et la fenêtre doit y survivre.
@MainActor
final class ChatWindow: ObservableObject {
    static let shared = ChatWindow()
    @Published var documentId: String?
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

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    if let document {
                        AppWindow(id: "chat", title: document.title, area: geo.size, initial: CGSize(width: 1040, height: 850),
                                  onClose: { window.documentId = nil }) {
                            QwenChatView(document: document, openPage: { open(document, at: $0) }, leavesOnPage: true,
                                         database: model.database)
                        }
                        .id(document.id)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: document?.id)
            }
            // Fermée pour une autre raison que son bouton : elle ne revient pas toute seule.
            .onChange(of: document?.id) { if $0 == nil { window.documentId = nil } }
    }

    /// Page citée touchée : la fenêtre se ferme (conversation enregistrée), puis le livre s'ouvre à cette page une fois
    /// l'IA du chat arrêtée. Un autre livre ouvert entre-temps l'emporte.
    private func open(_ document: LibraryDocument, at page: Int) {
        window.documentId = nil
        let serial = model.openRequestSerial
        Task {
            await QwenChatView.stopped()
            guard model.openRequestSerial == serial, window.documentId == nil else { return }
            model.latestReadingPage[document.id] = page
            model.openDocumentId = document.id
        }
    }
}
