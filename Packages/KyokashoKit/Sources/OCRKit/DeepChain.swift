// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Enchaînement des deux IA sur un document entier (LECTURE-DUO-001). Par lots : OvisOCR3 lit toutes les pages du lot, il
/// est libéré, puis Paddle relit ce qu'OvisOCR3 lui a désigné ; chaque page est écrite dès qu'elle est complète, et il est libéré.
///
/// Invariants : jamais les deux modèles en mémoire en même temps ; chaque modèle est libéré même après une panne ou un
/// arrêt ; une page n'est écrite que complète ; ce qu'une IA a fini est enregistré avant de continuer, donc une analyse
/// reprise ne refait pas ce travail. Les effets sont injectés : les tests passent par ce même code, sans modèle.
public struct DeepChain {
    public enum Stage: Sendable { case first, second }

    public struct Effects {
        /// OvisOCR3 : zones de la page, texte, et zones à confier à Paddle.
        public var first: (Int) async throws -> DeepReading.Exchange
        /// Paddle : relecture des zones demandées.
        public var second: (Int, DeepReading.Exchange) async throws -> [Int: DeepReading.Reading]
        public var release: (Stage) async -> Void
        /// Échange déjà enregistré pour cette page (`nil` : aucun).
        public var load: (Int) throws -> DeepReading.Exchange?
        /// Enregistre l'échange et rend ce qui l'a été : la suite garde ce que l'enregistrement y a ajouté (`base`).
        public var save: (DeepReading.Exchange, Int) throws -> DeepReading.Exchange
        /// Écrit la page finie.
        public var finish: (DeepReading.Result, Int) throws -> Void
        public var failed: (Int, Error) -> Void
        /// Avancement : pages finies par cette IA dans tout le document.
        public var progress: (Stage, Int) -> Void

        public init(first: @escaping (Int) async throws -> DeepReading.Exchange,
                    second: @escaping (Int, DeepReading.Exchange) async throws -> [Int: DeepReading.Reading],
                    release: @escaping (Stage) async -> Void, load: @escaping (Int) throws -> DeepReading.Exchange?,
                    save: @escaping (DeepReading.Exchange, Int) throws -> DeepReading.Exchange,
                    finish: @escaping (DeepReading.Result, Int) throws -> Void,
                    failed: @escaping (Int, Error) -> Void, progress: @escaping (Stage, Int) -> Void) {
            self.first = first; self.second = second; self.release = release; self.load = load
            self.save = save; self.finish = finish; self.failed = failed; self.progress = progress
        }
    }

    /// Assez grand pour que les chargements ne pèsent rien, assez petit pour avoir vite des pages finies.
    public static let batch = 20

    /// `actor` : l'appelant garde son isolation (les effets de l'app vivent sur le fil principal).
    public static func run(pages: [Int], batch: Int = batch, isolation: isolated (any Actor)? = #isolation, effects: Effects) async {
        for start in stride(from: 0, to: pages.count, by: max(1, batch)) {
            guard !Task.isCancelled else { return }
            let lot = pages[start..<min(start + max(1, batch), pages.count)]
            var ready: [Int: DeepReading.Exchange] = [:]
            var used = false
            for (k, page) in lot.enumerated() {
                guard !Task.isCancelled else { break }
                do {
                    if let known = try effects.load(page) {
                        ready[page] = known
                    } else {
                        used = true
                        let exchange = try await effects.first(page)
                        // Arrêtée, une IA rend un texte partiel sans erreur : jamais gardé.
                        guard !Task.isCancelled else { break }
                        ready[page] = try effects.save(exchange, page)
                    }
                } catch {
                    if Task.isCancelled { break }
                    effects.failed(page, error)
                }
                effects.progress(.first, start + k + 1)
            }
            if used { await effects.release(.first) }
            used = false
            for (k, page) in lot.enumerated() {
                guard !Task.isCancelled else { break }
                if var exchange = ready.removeValue(forKey: page) {
                    do {
                        if exchange.second == nil, !exchange.wanted.isEmpty {
                            used = true
                            exchange.second = try await effects.second(page, exchange)
                            guard !Task.isCancelled else { break }
                            exchange = try effects.save(exchange, page)
                        }
                        try effects.finish(DeepReading.merge(exchange), page)
                    } catch {
                        if Task.isCancelled { break }
                        // Pas de page au rabais : l'échange est gardé, la reprise ne refera que la part de Paddle.
                        effects.failed(page, error)
                    }
                }
                effects.progress(.second, start + k + 1)
            }
            if used { await effects.release(.second) }
        }
    }
}
