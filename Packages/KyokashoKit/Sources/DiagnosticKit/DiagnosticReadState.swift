// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Porte de publication pour une vue. Le propriétaire (l'acteur principal dans l'app) sérialise ses accès.
/// Le jeton écarte les résultats arrivés dans le désordre ; l'annulation et la révision disque sont indépendantes.
public struct DiagnosticReadState<Value> {
    private var ticket = UUID()
    public private(set) var value: Value?

    public init() {}

    @discardableResult
    public mutating func invalidate() -> UUID {
        ticket = UUID()
        value = nil
        return ticket
    }

    @discardableResult
    public mutating func publish(_ result: Value, for request: UUID, sourceIsCurrent: Bool = true) -> Bool {
        guard request == ticket, sourceIsCurrent, !Task.isCancelled else { return false }
        value = result
        return true
    }
}

extension DiagnosticStore {
    /// Suspend l'appelant pendant le tour de lecture, sans attendre sur le fil principal ni faire de `sync` récursif.
    public func readOnDisk<Value: Sendable>(_ read: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            diskQueue.async { continuation.resume(returning: read()) }
        }
    }

    /// Capture sur la file des écrivains, puis traite l'instantané à part. Rien n'est publié après annulation.
    public func readJournal() async -> DiagnosticJournalAnalysis? {
        guard !Task.isCancelled else { return nil }
        let capture = await readOnDisk { self.captureJournal() }
        guard !Task.isCancelled else { return nil }
        let analysis = Task.detached(priority: .userInitiated) { try? DiagnosticJournalAnalysis(capture) }
        return await withTaskCancellationHandler(operation: { await analysis.value }, onCancel: { analysis.cancel() })
    }
}
