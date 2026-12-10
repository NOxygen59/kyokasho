// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import OCRKit

/// État et décisions du modèle MLX gardé (PLAN-DIAG-001 E4, lot L11, `E4-L11-CONTRAT.md` § 2) : **l'acteur** qui
/// remplace l'ancien acteur `GLMModel`, déplacé à l'identique, sans MLX. Les effets MLX lui sont injectés par la façade
/// `GLMModel` ; les tests passent par ce même code avec des effets factices.
///
/// Un seul modèle gardé à la fois : changer de dossier libère l'autre. Un second appel pour le même dossier attend le
/// chargement en cours (jamais deux chargements). Libéré après le délai d'inactivité sans lecture.
actor ModelSlot<Container: Sendable> {
    /// Effets injectés. `resumeGate` : **tests seulement**, `nil` en production (aucune suspension ajoutée).
    struct Effects: Sendable {
        /// Chargement réel du conteneur (dossier, jetons de fin).
        var load: @Sendable (URL, Set<String>) async throws -> Container
        /// Avant chargement (limite du cache GPU).
        var prepare: @Sendable () -> Void
        /// Vidage du cache GPU.
        var clearCache: @Sendable () -> Void
        /// Attente du minuteur d'inactivité (annulable).
        var idleSleep: @Sendable () async -> Void
        /// Mémoire GPU active et cache, en Mo (synchrone, lue dans le même tour que l'état).
        var gpu: @Sendable () -> (active: Int, cache: Int)
        /// Récepteur du journal.
        var sink: ModelLoadJourney.Sink
        /// Retient le créateur après `await task.value`, avant sa conclusion (ordre de reprise prouvé en test).
        var resumeGate: (@Sendable () async -> Void)? = nil
    }

    private let effects: Effects
    private var loaded: (URL, Container)?
    /// Lectures en cours : jamais de libération pour inactivité tant qu'il y en a une.
    private var users = 0
    private var idleTask: Task<Void, Never>?
    /// Dernière utilisation de chaque modèle (page de chaque IA dans les Réglages).
    private var lastUse: [URL: Date] = [:]
    /// Chargement en cours, avec son journal et sa génération (identité de la tâche, jamais l'URL seule).
    private var loading: (dir: URL, task: Task<Container, Error>, journal: ModelLoadJourney, generation: Int)?
    private var generation = 0

    init(effects: Effects) { self.effects = effects }

    func container(directory: URL, extraEOSTokens: Set<String>) async throws -> Container {
        if let loaded, loaded.0 == directory { return loaded.1 }
        if let loading, loading.dir == directory {
            loading.journal.joined()
            return try await loading.task.value
        }
        loading?.journal.abandon(.remplace)
        loading?.task.cancel()
        if loaded != nil {
            loaded = nil
            ModelLoadJourney.released(.changement, sink: effects.sink)
            effects.clearCache()
        }
        effects.prepare()
        generation += 1
        let generation = generation
        let journal = ModelLoadJourney(effects.sink)
        let load = effects.load
        let task = Task { try await load(directory, extraEOSTokens) }
        loading = (directory, task, journal, generation)
        let result: Result<Container, Error>
        do { result = .success(try await task.value) } catch { result = .failure(error) }
        if let gate = effects.resumeGate { await gate() }
        switch result {
        case .success(let container):
            // Pendant le chargement, un autre modèle a pu être demandé ou la mémoire libérée : on ne garde pas celui-ci.
            guard loading?.generation == generation, !task.isCancelled else {
                journal.discarded()
                return container
            }
            loading = nil
            loaded = (directory, container)
            journal.succeeded()
            return container
        case .failure(let error):
            journal.failed(error)
            // § 5 : une tâche en échec n'est plus rejointe (seulement si l'entrée est encore la sienne).
            if loading?.generation == generation { loading = nil }
            throw error
        }
    }

    func acquire(directory: URL, extraEOSTokens: Set<String>) async throws -> Container {
        users += 1
        lastUse[directory] = Date()
        idleTask?.cancel()
        idleTask = nil
        do { return try await container(directory: directory, extraEOSTokens: extraEOSTokens) } catch {
            release()
            throw error
        }
    }

    func release() {
        users = max(0, users - 1)
        // Mémoire de travail de la lecture (images, cache clé-valeur) rendue tout de suite.
        effects.clearCache()
        guard users == 0 else { return }
        idleTask?.cancel()
        let sleep = effects.idleSleep
        idleTask = Task {
            await sleep()
            guard !Task.isCancelled else { return }
            self.unloadIfIdle(motif: .inactivite)
        }
    }

    func unloadIfIdle(motif: ModelLoadJourney.Release = .demande) {
        guard users == 0, loaded != nil || loading != nil else { return }
        unload(motif: motif)
    }

    func status() -> AIModelStatus {
        let gpu = effects.gpu()
        return AIModelStatus(loaded: loaded?.0, loading: loading?.dir, inUse: users > 0, lastUse: lastUse,
                             gpuActiveMB: gpu.active, gpuCacheMB: gpu.cache)
    }

    /// Libère le modèle (tous, ou seulement s'il s'agit de `directory`).
    func unload(directory: URL? = nil, motif: ModelLoadJourney.Release = .demande) {
        if let directory, loaded?.0 != directory, loading?.dir != directory { return }
        loading?.journal.abandon(.libere)
        loading?.task.cancel()
        loading = nil
        if loaded != nil {
            loaded = nil
            ModelLoadJourney.released(motif, sink: effects.sink)
        }
        effects.clearCache()
    }

    /// **Tests seulement** : minuteur d'inactivité programmé (`nil` : jamais programmé, ou annulé par une acquisition).
    var idleTimerForTests: Task<Void, Never>? { idleTask }
}
