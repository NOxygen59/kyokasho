// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Réservation de mémoire commune à la voix de l'app (Supertonic 3, ONNX, ≈ 600 Mo) et aux modèles MLX (PLAN-VOIX-001,
/// revue Codex du 19/12/2026) : jamais les deux en mémoire à la fois sur l'iPad (8 Go, chat MLX 3,4 à 3,9 Go).
///
/// La voix réserve **avant** de vérifier l'état MLX et rend la réservation **après** avoir libéré ses réseaux. Un
/// chargement MLX passe **tout entier** dans `whileLoadingModel` : s'il y a une voix, elle est arrêtée (`stop`) et le
/// chargement attend qu'elle ait rendu sa réservation ; tant qu'un chargement tourne (même annulé ou oublié par
/// `ModelSlot`, jusqu'à sa vraie fin), la voix ne peut pas réserver. Un modèle chargé reste visible par l'état MLX, que
/// la voix lit après avoir réservé. Aucune fenêtre où les deux tiennent leur mémoire (revue Codex, passages 1 et 2).
public actor HeavyModelGate {
    public static let shared = HeavyModelGate()

    private var voice: (token: Int, stop: @Sendable () -> Void)?
    private var counter = 0
    /// Chargements MLX en cours (jusqu'à leur fin réelle).
    private var modelLoads = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Réserve pour la voix ; `nil` si une voix la tient déjà ou si un modèle MLX se charge. `stop` est appelé si un
    /// modèle MLX doit se charger.
    public func reserveVoice(stop: @escaping @Sendable () -> Void) -> Int? {
        guard voice == nil, modelLoads == 0 else { return nil }
        counter += 1
        voice = (counter, stop)
        return counter
    }

    /// Rendue par la voix une fois ses réseaux libérés ; réveille les chargements MLX en attente.
    public func releaseVoice(_ token: Int) {
        guard voice?.token == token else { return }
        voice = nil
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
    }

    /// Tout chargement MLX : arrête la voix en cours, attend qu'elle ait rendu sa réservation, puis lance `load` en
    /// bloquant toute nouvelle voix jusqu'à la fin réelle de `load` (succès, erreur ou annulation).
    public func whileLoadingModel<T: Sendable>(_ load: @Sendable () async throws -> T) async rethrows -> T {
        while let current = voice {
            current.stop()
            await withCheckedContinuation { waiting.append($0) }
        }
        modelLoads += 1
        defer { modelLoads -= 1 }
        return try await load()
    }

    /// Une voix tient la réservation (tests et relevés).
    public var voiceActive: Bool { voice != nil }
}
