// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI
import UIKit

/// Fenêtre de partage d'iOS pour des fichiers déjà écrits sur disque (AirDrop, Mail, Fichiers, apps de notes).
/// Présentée dans une feuille SwiftUI : sur l'iPad, pas de popover à ancrer.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let files: [URL]
    /// Appelé quand une app a pris les fichiers, pas quand la fenêtre est fermée sans choix.
    var onSent: () -> Void = {}
    var onFailure: (Error) -> Void = { _ in }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: files, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, isSent, _, error in
            // Fenêtre fermée sans choix : ni envoi, ni erreur. Certaines apps rendent aussi une annulation comme une erreur.
            if let error {
                if (error as? CocoaError)?.code == .userCancelled { return }
                Diagnostics.failure("export_partage", zone: .export, error: error, documentId: nil)
                onFailure(error)
            } else if isSent { onSent() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Adresse montrable par `.appSheet(item:)`.
struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}
