// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import OCRKit
import ReaderCore
import ReviewKit
import SwiftUI
import UIKit

/// Même commande dans les réglages et dans Batterie, y compris lorsque le relevé est absent.
struct DiagnosticExportButton: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var share = DiagnosticShareCoordinator.shared
    @StateObject private var anchor = DiagnosticShareAnchor()
    @State private var failed = false

    var body: some View {
        Button {
            share.start(from: anchor, sources: DiagnosticExportSources(model)) { failed = true }
        } label: {
            Label("Partager le diagnostic", systemImage: "square.and.arrow.up")
        }
        .background(DiagnosticShareAnchorView(anchor: anchor).allowsHitTesting(false))
        .disabled(share.busy || share.eraseUnavailable || !Diagnostics.filesReady)
        .onDisappear { share.cancelPreparation(from: anchor) }
        .alert("Diagnostic non partagé", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Le fichier de diagnostic n’a pas pu être préparé ou présenté. Réessaie.")
        }
    }
}

/// Seules les bases déjà ouvertes et des drapeaux de persistance quittent l'acteur principal.
private struct DiagnosticExportSources: Sendable {
    let database: AppDatabase
    let review: ReviewStore
    let libraryPersistent, reviewPersistent: Bool

    @MainActor init(_ model: AppModel) {
        database = model.database
        review = model.review.store
        libraryPersistent = model.persistentStorageAvailable
        reviewPersistent = model.review.persistentStorageAvailable
    }

    func read() -> DiagnosticExportState {
        let library = database.diagnosticLibraryCounts(persistent: libraryPersistent)
        let cards = review.diagnosticCardCount(persistent: reviewPersistent)
        let models = ModelStore.shared.diagnosticModelCounts()
        let bundle = Bundle.main
        return DiagnosticExportState(version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                                     build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                                     documents: library.documents, notes: library.notes, cards: cards,
                                     freeBytes: LocalModels.freeSpace(at: Diagnostics.folder.deletingLastPathComponent(), report: { _ in }),
                                     models: models)
    }
}

/// Ancre réelle du bouton (iPad : la feuille système a besoin d'une ancre de popover).
@MainActor private final class DiagnosticShareAnchor: ObservableObject {
    weak var view: UIView?
}

private struct DiagnosticShareAnchorView: UIViewRepresentable {
    let anchor: DiagnosticShareAnchor
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        anchor.view = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Un seul partage pour l'app, même avec plusieurs fenêtres. Une disparition du bouton ne révoque pas une URL déjà
/// livrée à UIKit : seuls la fin d'activité ou le retour du délégué de présentation rendent le bail.
@MainActor final class DiagnosticShareCoordinator: NSObject, ObservableObject, UIPopoverPresentationControllerDelegate {
    static let shared = DiagnosticShareCoordinator()
    @Published private(set) var busy = false
    /// Contrairement à `busy`, laisse effacer pendant une préparation qui n'a pas livré d'URL à UIKit.
    @Published private(set) var eraseUnavailable = false
    private weak var preparingFrom: DiagnosticShareAnchor?
    private var preparation: Task<Void, Never>?
    private weak var activity: UIActivityViewController?
    private var delivery: DiagnosticExportFiles.Lease?

    fileprivate func start(from anchor: DiagnosticShareAnchor, sources: DiagnosticExportSources, onFailure: @escaping () -> Void) {
        guard !busy, !eraseUnavailable, Diagnostics.filesReady else { return }
        busy = true
        preparingFrom = anchor
        preparation = Task { [weak anchor] in
            do {
                let store = Diagnostics.store
                guard let capture = await store.readOnDisk({ store.captureExport(energyByteLimit: DiagnosticFiles.energyRotationBytes) })
                else { throw ShareError.unavailable }
                try Task.checkCancellation()
                let worker = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try DiagnosticExportReport.render(capture, state: sources.read())
                }
                let payload = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                    onCancel: { worker.cancel() })
                let lease = try await DiagnosticExportFiles.shared.prepare(payload)
                guard !Task.isCancelled, !eraseUnavailable, lease.isCurrent,
                      let anchor, present(lease, from: anchor) else {
                    await DiagnosticExportFiles.shared.finish(lease)
                    throw ShareError.unavailable
                }
                preparation = nil
                preparingFrom = nil
            } catch {
                preparation = nil
                preparingFrom = nil
                busy = false
                // Une fermeture de l'écran n'est pas un échec à afficher sur l'écran suivant.
                if !Task.isCancelled, anchor?.view?.window != nil { onFailure() }
            }
        }
    }

    fileprivate func cancelPreparation(from anchor: DiagnosticShareAnchor) {
        if preparingFrom === anchor { preparation?.cancel() }
    }

    /// Le test et la fermeture de la porte sont dans le même tour de l'acteur principal, avant toute suspension.
    func erase(_ family: DiagnosticFileMigration.Family) async -> DiagnosticExportFiles.EraseResult? {
        guard !eraseUnavailable, activity?.presentingViewController == nil else { return nil }
        eraseUnavailable = true
        defer { eraseUnavailable = false }
        preparation?.cancel()
        return await Diagnostics.eraseUnshared(family)
    }

    private func present(_ lease: DiagnosticExportFiles.Lease, from anchor: DiagnosticShareAnchor) -> Bool {
        guard let view = anchor.view, !view.bounds.isEmpty, let window = view.window,
              window.windowScene?.activationState == .foregroundActive, var presenter = window.rootViewController else { return false }
        while let presented = presenter.presentedViewController { presenter = presented }
        guard !presenter.isBeingDismissed, !presenter.isBeingPresented,
              let container = presenter.viewIfLoaded, view.isDescendant(of: container) else { return false }
        let controller = UIActivityViewController(activityItems: [lease.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { [weak self] _, _, _, _ in
            Task { @MainActor in self?.finishDelivery(id: lease.id) }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = view.bounds
            popover.delegate = self
        } else {
            controller.presentationController?.delegate = self
        }
        eraseUnavailable = true
        presenter.present(controller, animated: true)
        // UIKit peut refuser une présentation concurrente. Ne pas retenir de bail s'il n'y a pas de présentation.
        guard controller.presentingViewController != nil else {
            eraseUnavailable = false
            return false
        }
        activity = controller
        delivery = lease
        return true
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        dismissed(presentationController)
    }

    func popoverPresentationControllerDidDismissPopover(_ popoverPresentationController: UIPopoverPresentationController) {
        dismissed(popoverPresentationController)
    }

    private func dismissed(_ controller: UIPresentationController) {
        guard controller.presentedViewController === activity, let id = delivery?.id else { return }
        finishDelivery(id: id)
    }

    private func finishDelivery(id: UUID) {
        guard let lease = delivery, lease.id == id else { return }
        delivery = nil
        // Référence faible : l'action d'effacement vérifie aussi que UIKit a terminé la fermeture effective.
        Task {
            await DiagnosticExportFiles.shared.finish(lease)
            busy = false
            eraseUnavailable = false
        }
    }

    private enum ShareError: Error { case unavailable }
}
