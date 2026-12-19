// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import DiagnosticKit
import GLMOCRKit
import OCRKit
import ONNXOCRKit
import UIKit

/// Lecture d'un texte avec la voix de l'app (Supertonic 3, PLAN-VOIX-001 option B), phrase par phrase.
///
/// Mémoire (avis Codex du 19/12/2026) : jamais en même temps qu'un modèle MLX, par la réservation `HeavyModelGate`
/// (prise avant de regarder l'état MLX, rendue après la libération des réseaux). Le modèle MLX inactif est d'abord
/// libéré ; s'il travaille encore (réponse, lecture IA) ou s'il reste trop peu de mémoire, la lecture est refusée et
/// l'appelant reprend avec la voix d'iPadOS. Pendant la lecture, un chargement MLX (qui attend la fin de la voix), un
/// avertissement mémoire, une interruption audio ou des écouteurs débranchés arrêtent la voix, sans reprise. Deux morceaux au plus attendent
/// dans la file audio. Les réseaux sont libérés à la fin de la tâche ; une nouvelle lecture attend la fin de la
/// précédente (un calcul ONNX en cours ne s'interrompt pas) avant de recharger, pour ne jamais tenir deux copies.
@MainActor
final class SupertonicSpeaker {
    static let shared = SupertonicSpeaker()

    /// Mémoire libre exigée avant de charger les réseaux (≈ 600 Mo mesurés sur Mac, marge pour le pic sur l'iPad).
    static let minimumFreeMemory: UInt64 = 1_200 * 1_024 * 1_024

    /// Lecture en cours : numéro (les résultats d'une lecture remplacée sont ignorés) et rappel de fin, appelé une fois.
    private var current: (generation: Int, onEnd: (_ fallback: Bool) -> Void)?
    private var generation = 0
    private var task: Task<Void, Never>?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var queued = 0

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            if began { MainActor.assumeIsolated { SupertonicSpeaker.shared.interrupt() } }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                MainActor.assumeIsolated { SupertonicSpeaker.shared.interrupt() }
            }
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SupertonicSpeaker.shared.interrupt() }
        }
    }

    /// Lit `text` avec le style `style` (F1…M5). `onStart` : premier son réel. `onEnd(fallback)` : fin, arrêt imposé ou
    /// refus ; `fallback` vrai seulement si rien n'a été dit (l'appelant peut alors lire avec la voix d'iPadOS).
    /// Jamais appelé après `stop()`.
    func speak(_ text: String, style: String, onStart: @escaping () -> Void, onEnd: @escaping (_ fallback: Bool) -> Void) {
        stop()
        generation += 1
        let gen = generation
        current = (gen, onEnd)
        let previous = task
        task = Task { await run(text, style: style, gen: gen, previous: previous, onStart: onStart) }
    }

    /// Arrêt demandé par l'appelant : coupe le son tout de suite, la tâche finit au prochain contrôle.
    func stop() {
        current = nil
        task?.cancel()
        teardown()
    }

    private func interrupt() {
        guard let current else { return }
        stop()
        current.onEnd(false)
    }

    private func finish(_ gen: Int, fallback: Bool) {
        guard let current, current.generation == gen else { return }
        self.current = nil
        teardown()
        current.onEnd(fallback)
    }

    private func teardown() {
        player?.stop()
        engine?.stop()
        if engine != nil {
            do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            catch { Diagnostics.failure("voix_app_session_fin", zone: .chat, error: error, documentId: nil) }
        }
        player = nil
        engine = nil
        queued = 0
    }

    private func live(_ gen: Int) -> Bool { !Task.isCancelled && current?.generation == gen }

    private func run(_ text: String, style: String, gen: Int, previous: Task<Void, Never>?, onStart: @escaping () -> Void) async {
        await previous?.value
        guard live(gen) else { return }
        let journey = DiagnosticJourney(.chat, "voix_app")
        let gate = HeavyModelGate.shared
        guard let token = await gate.reserveVoice(stop: { Task { @MainActor in SupertonicSpeaker.shared.interrupt() } }) else {
            _ = journey.refuse("voix_app_reservation"); finish(gen, fallback: true); return
        }
        // Les réseaux sont des variables de `perform` : libérés à son retour, avant de rendre la réservation.
        await perform(text, style: style, gen: gen, journey: journey, onStart: onStart)
        await gate.releaseVoice(token)
    }

    private func perform(_ text: String, style: String, gen: Int, journey: DiagnosticJourney, onStart: @escaping () -> Void) async {
        guard live(gen) else { _ = journey.cancel("voix_app"); return }
        await GLMOCREngine.unloadIfIdle()
        let status = await GLMOCREngine.status()
        guard live(gen) else { _ = journey.cancel("voix_app"); return }
        if status.loaded != nil || status.loading != nil || status.inUse {
            _ = journey.refuse("voix_app_ia_occupee"); finish(gen, fallback: true); return
        }
        if let free = Self.availableMemory(), free < Self.minimumFreeMemory {
            _ = journey.refuse("voix_app_memoire"); finish(gen, fallback: true); return
        }
        let voice: SupertonicVoice
        do { voice = try await Self.load(ModelStore.shared.directory(.supertonic), style: style) } catch {
            _ = journey.fail("voix_app_chargement", error); finish(gen, fallback: true); return
        }
        guard live(gen) else { _ = journey.cancel("voix_app"); return }

        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(voice.sampleRate), channels: 1) else {
            _ = journey.fail("voix_app_audio", cause: .inconnue); finish(gen, fallback: true); return
        }
        // Gardés avant d'activer la session : un échec plus bas passe par `teardown`, qui rend la session (revue Codex).
        self.engine = engine
        self.player = player
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            try engine.start()
        } catch {
            _ = journey.fail("voix_app_audio", error); finish(gen, fallback: true); return
        }

        let pieces = SupertonicVoice.pieces(text)
        var said = 0
        for piece in pieces {
            // Deux morceaux au plus en attente de lecture.
            while queued >= 2, live(gen) { try? await Task.sleep(nanoseconds: 100_000_000) }
            guard live(gen) else { _ = journey.cancel("voix_app", counts: [DiagnosticCount("morceaux", said)]); return }
            let mlx = await GLMOCREngine.status()
            guard live(gen) else { _ = journey.cancel("voix_app", counts: [DiagnosticCount("morceaux", said)]); return }
            if mlx.loaded != nil || mlx.loading != nil {
                _ = journey.refuse("voix_app_ia_chargee", counts: [DiagnosticCount("morceaux", said)])
                finish(gen, fallback: said == 0); return
            }
            let samples: [Float]
            do { samples = try await Self.synthesize(voice, piece) } catch {
                if Task.isCancelled { _ = journey.cancel("voix_app", counts: [DiagnosticCount("morceaux", said)]); return }
                _ = journey.fail("voix_app_synthese", error, counts: [DiagnosticCount("morceaux", said)])
                finish(gen, fallback: said == 0); return
            }
            guard live(gen) else { _ = journey.cancel("voix_app", counts: [DiagnosticCount("morceaux", said)]); return }
            // Courte pause après chaque morceau, comme le code d'origine entre deux morceaux.
            let padded = samples + [Float](repeating: 0, count: voice.sampleRate / 5)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(padded.count)) else { continue }
            buffer.frameLength = buffer.frameCapacity
            padded.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: padded.count) }
            queued += 1
            player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
                Task { @MainActor in if SupertonicSpeaker.shared.current?.generation == gen { SupertonicSpeaker.shared.queued -= 1 } }
            }
            if said == 0 { player.play(); onStart() }
            said += 1
        }
        while queued > 0, live(gen) { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard live(gen) else { _ = journey.cancel("voix_app", counts: [DiagnosticCount("morceaux", said)]); return }
        _ = journey.succeed("voix_app", counts: [DiagnosticCount("morceaux", said)])
        finish(gen, fallback: said == 0)
    }

    /// Hors du fil principal (fonctions asynchrones non isolées) ; l'annulation de la tâche est vue entre deux passes.
    private nonisolated static func load(_ directory: URL, style: String) async throws -> SupertonicVoice {
        try SupertonicVoice(directory: directory, style: style)
    }

    private nonisolated static func synthesize(_ voice: SupertonicVoice, _ piece: String) async throws -> [Float] {
        try voice.speak(piece)
    }

    /// Mémoire encore disponible pour l'app ; `nil` quand iOS ne la donne pas (simulateur).
    private static func availableMemory() -> UInt64? {
        let value = os_proc_available_memory()
        return value > 0 ? UInt64(value) : nil
    }
}
