// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import AVFoundation
import UIKit

/// Film de lancement du thème (une seconde), puis fondu vers l'accueil. Posé sur la fenêtre, au-dessus de SwiftUI : il ne
/// rejoue pas quand l'interface est reconstruite, et l'accueil se charge dessous sans l'attendre. iOS décode et
/// affiche le film hors de l'app : il reste fluide même quand le fil principal prépare la bibliothèque.
@MainActor
final class LaunchFilm: UIView {
    private static var played = false
    private static weak var current: LaunchFilm?
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    private let player: AVPlayer
    private var observers: [NSObjectProtocol] = []
    private var ready: NSKeyValueObservation?
    private var started = false
    private var leaving = false
    private var clock: CADisplayLink?
    private var shown = 0.0

    /// Film encore à l'écran : une fenêtre d'accueil (« Nouveautés ») attend qu'il soit parti.
    static var isShowing: Bool { current != nil }

    /// Une seule fois par lancement, sur la première fenêtre. « Réduire les animations » ou « Motifs de fond » éteints :
    /// aucun film.
    static func play(on window: UIWindow, theme: String) {
        guard !played, window.windowScene != nil, window.bounds.width > 0 else { return }
        played = true
        let orientation = window.bounds.height > window.bounds.width ? "portrait" : "paysage"
        guard !UIAccessibility.isReduceMotionEnabled, ThemeScene.patternsOn, let url = ThemeArt.url("\(theme)-\(orientation).mp4") else { return }
        let film = LaunchFilm(url: url, frame: window.bounds)
        window.addSubview(film)
        current = film
        film.start()
    }

    /// Ouverture directe (PDF, rappel, livre) : pas de film, ou le film posé s'en va aussitôt, en fondu court.
    static func cancel() {
        played = true
        current?.leave(after: 0.12)
    }

    private init(url: URL, frame: CGRect) {
        player = AVPlayer(url: url)
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Même couleur que l'écran de lancement d'iOS : la première image du film part de là.
        backgroundColor = UIColor(named: "LaunchBackground")
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        // Film sans piste son : la musique en cours continue, la session audio n'est pas touchée.
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        let layer = layer as? AVPlayerLayer
        layer?.player = player
        layer?.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non pris en charge") }

    private func start() {
        for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: player.currentItem, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.leave() }
            })
        }
        // Départ à la première image affichable, pas avant : pendant que l'app se prépare, rien n'est dessiné et le début
        // du film serait perdu (constaté au simulateur, 14/12/2026).
        ready = (layer as? AVPlayerLayer)?.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in self?.begin() }
        }
        // L'app passe derrière (appel, autre app) : rien à reprendre au retour.
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.close() }
        })
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        clock = link
    }

    /// Temps compté en images affichées, pas à l'horloge : pendant que le fil principal prépare l'accueil, rien n'est
    /// utilisable dessous, et des minuteries échues d'un coup supprimaient tout le film (simulateur, 14/12/2026).
    /// Film illisible : 0,8 s. Échéance commune, départ tardif ou film bloqué compris : 1,7 s, plus le fondu.
    @objc private func tick(_ link: CADisplayLink) {
        shown += min(link.targetTimestamp - link.timestamp, 0.05)
        if !started, shown > 0.8, !leaving {
            Diagnostics.log("Film de lancement : première image jamais prête, film passé")
            leave()
        } else if shown > 1.7 { leave() }
    }

    private func begin() {
        guard !started, !leaving else { return }
        started = true
        player.play()
    }

    /// Tout contact passe le film, un glissement compris. Il ne va pas plus loin : l'accueil n'est pas encore visible.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { leave(after: 0.12) }

    /// Fondu vers l'accueil, puis tout est rendu.
    private func leave(after duration: TimeInterval = 0.3) {
        guard !leaving else { return }
        leaving = true
        isUserInteractionEnabled = false
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseInOut]) { self.alpha = 0 } completion: { _ in self.close() }
    }

    private func close() {
        leaving = true
        clock?.invalidate() // il retient la vue
        clock = nil
        player.pause()
        (layer as? AVPlayerLayer)?.player = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        ready = nil
        removeFromSuperview()
    }
}
