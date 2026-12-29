// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Blocages de l'écran pour le moniteur (1.9.1) : temps passé entre deux images reçues par le fil principal, au-delà du
/// seuil de la sonde du journal. Contrairement à cette sonde, réservée au mode diagnostic, il suit tant que le moniteur est
/// affiché. Sans horloge ni minuterie, donc éprouvé sur Mac.
public struct ScreenStalls: Equatable, Sendable {
    public private(set) var count = 0
    public private(set) var worstMs = 0
    private var previous: TimeInterval?
    /// App hors du premier plan : plus d'images, ce n'est pas un blocage.
    public var isActive = true { didSet { previous = nil } }

    public init() {}

    public mutating func frame(at now: TimeInterval) {
        guard isActive else { return }
        defer { previous = now }
        guard let previous else { return }
        let ms = (now - previous) * 1_000
        guard ms > Double(DiagnosticMainThreadProbe.thresholdMs) else { return }
        count += 1
        worstMs = max(worstMs, Int(ms.rounded()))
    }

    /// Moniteur fermé puis rouvert : le temps passé fermé ne compte pas, le bilan reste.
    public mutating func interrupt() { previous = nil }
}
