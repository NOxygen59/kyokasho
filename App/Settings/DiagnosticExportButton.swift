// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import ObjectiveC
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
            let failure = $failed
            share.start(from: anchor, sources: DiagnosticExportSources(model)) { failure.wrappedValue = true }
        } label: {
            Label("Partager le diagnostic", systemImage: "square.and.arrow.up")
        }
        .background(DiagnosticShareAnchorView(anchor: anchor).allowsHitTesting(false))
        .disabled(share.busy || share.eraseUnavailable || !Diagnostics.filesReady)
        .onDisappear { share.cancelPreparation(from: anchor) }
        .appAlert("Diagnostic non partagé", isPresented: $failed) {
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

/// Témoin de vie de la requête UIKit, conservé par le contrôleur et par son callback de fin d'activité.
/// Il ne retient pas le contrôleur : si UIKit refuse silencieusement de le présenter, il peut être libéré.
private final class DiagnosticShareLifetime: Sendable {
    private let onRelease: @Sendable () -> Void

    init(onRelease: @escaping @Sendable () -> Void) { self.onRelease = onRelease }

    deinit { onRelease() }
}

/// Un seul partage pour l'app. Une disparition du bouton ne révoque jamais une URL déjà confiée à UIKit.
@MainActor final class DiagnosticShareCoordinator: NSObject, ObservableObject, UIPopoverPresentationControllerDelegate {
    static let shared = DiagnosticShareCoordinator()
    private static var lifetimeKey: UInt8 = 0

    @Published private(set) var busy = false
    /// Contrairement à `busy`, laisse effacer pendant une préparation qui n'a pas livré d'URL à UIKit.
    @Published private(set) var eraseUnavailable = false
    /// Un avis par famille, commun à toutes les fenêtres, uniquement jusqu'à la fin du processus.
    @Published private(set) var incompleteErases: Set<DiagnosticFileMigration.Family> = []
    private weak var preparingFrom: DiagnosticShareAnchor?
    private var preparation: Task<Void, Never>?
    private weak var activity: UIActivityViewController?
    private var delivery: Delivery?

    private struct Delivery {
        let lease: DiagnosticExportFiles.Lease
        /// Non nil tant qu'UIKit n'a pas confirmé la présentation.
        var onRefusal: (@MainActor () -> Void)?
    }

    private var activityIsVisible: Bool {
        activity?.presentingViewController != nil || activity?.viewIfLoaded?.window != nil
    }

    fileprivate func start(from anchor: DiagnosticShareAnchor, sources: DiagnosticExportSources,
                           onFailure: @escaping @MainActor () -> Void) {
        guard !busy, !eraseUnavailable, !activityIsVisible, Diagnostics.filesReady else { return }
        busy = true
        preparingFrom = anchor
        let reportFailure = { @MainActor [weak anchor] in
            // La vue peut avoir disparu ou une autre transition occuper la fenêtre entre-temps.
            if let anchor, Self.presentationContext(from: anchor) != nil { onFailure() }
        }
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
                      let anchor, present(lease, from: anchor, onRefusal: reportFailure) else {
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
                if !Task.isCancelled { reportFailure() }
            }
        }
    }

    fileprivate func cancelPreparation(from anchor: DiagnosticShareAnchor) {
        if preparingFrom === anchor { preparation?.cancel() }
    }

    /// Le test et la fermeture de la porte sont dans le même tour de l'acteur principal, avant toute suspension.
    /// `false` : effacement refusé (partage ouvert, même dans une autre fenêtre, ou effacement déjà en cours) ; rien
    /// n'est effacé et l'appelant le dit (D-1, revue GLM E5C C-1 : la confirmation restait sans réponse).
    @discardableResult
    func erase(_ family: DiagnosticFileMigration.Family) async -> Bool {
        guard !eraseUnavailable, !activityIsVisible else { return false }
        eraseUnavailable = true
        defer { eraseUnavailable = false }
        preparation?.cancel()
        guard let result = await Diagnostics.eraseUnshared(family) else { return false }
        if result.familyComplete, result.privateCopyComplete {
            incompleteErases.remove(family)
        } else {
            incompleteErases.insert(family)
        }
        return true
    }

    private static func presentationContext(from anchor: DiagnosticShareAnchor) -> (UIView, UIViewController)? {
        guard let view = anchor.view, !view.bounds.isEmpty, let window = view.window,
              window.windowScene?.activationState == .foregroundActive, var presenter = window.rootViewController else { return nil }
        while let presented = presenter.presentedViewController { presenter = presented }
        guard !presenter.isBeingDismissed, !presenter.isBeingPresented, presenter.transitionCoordinator == nil,
              let container = presenter.viewIfLoaded, container.window === window, view.isDescendant(of: container) else { return nil }
        return (view, presenter)
    }

    /// `true` signifie que l'URL est confiée à UIKit, pas que la feuille est déjà visible.
    private func present(_ lease: DiagnosticExportFiles.Lease, from anchor: DiagnosticShareAnchor,
                         onRefusal: @escaping @MainActor () -> Void) -> Bool {
        guard let (view, presenter) = Self.presentationContext(from: anchor) else { return false }
        let id = lease.id
        let controller = UIActivityViewController(activityItems: [lease.url], applicationActivities: nil)
        let lifetime = DiagnosticShareLifetime { [weak self] in
            Task { @MainActor in self?.presentationReleased(id: id) }
        }
        objc_setAssociatedObject(controller, &Self.lifetimeKey, lifetime, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        controller.completionWithItemsHandler = { [weak self, lifetime] _, _, _, _ in
            withExtendedLifetime(lifetime) {
                _ = Task { @MainActor in self?.finishDelivery(id: id) }
            }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = view.bounds
            popover.delegate = self
        } else {
            controller.presentationController?.delegate = self
        }
        // UIKit peut établir la relation de présentation plus tard. Bloquer l'effacement avant même l'appel.
        activity = controller
        delivery = Delivery(lease: lease, onRefusal: onRefusal)
        eraseUnavailable = true
        presenter.present(controller, animated: true) { [weak self, weak controller] in
            guard let self, let controller, self.delivery?.lease.id == id else { return }
            self.delivery?.onRefusal = nil
            controller.presentationController?.delegate = self
        }
        return true
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        dismissed(presentationController)
    }

    func popoverPresentationControllerDidDismissPopover(_ popoverPresentationController: UIPopoverPresentationController) {
        dismissed(popoverPresentationController)
    }

    private func dismissed(_ controller: UIPresentationController) {
        guard controller.presentedViewController === activity, let id = delivery?.lease.id else { return }
        finishDelivery(id: id)
    }

    private func presentationReleased(id: UUID) {
        // Aucun délai ne prouve un refus. UIKit a ici relâché le contrôleur et le callback d'activité.
        guard let delivery, delivery.lease.id == id else { return }
        finishDelivery(id: id, onRefusal: delivery.onRefusal)
    }

    private func finishDelivery(id: UUID, onRefusal: (@MainActor () -> Void)? = nil) {
        guard let delivery, delivery.lease.id == id else { return }
        self.delivery = nil
        // La référence faible permet aussi de refuser une action si la feuille se ferme encore.
        Task {
            await DiagnosticExportFiles.shared.finish(delivery.lease)
            busy = false
            eraseUnavailable = false
            onRefusal?()
        }
    }

    private enum ShareError: Error { case unavailable }
}
