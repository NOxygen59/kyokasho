// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import SwiftUI
import UIKit

/// ←/→ du clavier physique : page précédente / suivante selon le sens de lecture (RET-050, Issue #81).
///
/// Les anciens `.keyboardShortcut` des boutons-flèches passaient **après** le système de focus clavier d'iPadOS :
/// les flèches déplaçaient le focus vers les champs de saisie (numéro de page, recherche, note) au lieu de tourner.
/// Ici, deux `UIKeyCommand` avec `wantsPriorityOverSystemBehavior` (iOS 15+) sont ajoutées au contrôleur racine de
/// la fenêtre du lecteur, donc présentes dans la chaîne de répondeurs quel que soit l'élément actif ; leur action
/// remonte jusqu'à `UIApplication` (extension plus bas).
///
/// Elles sont **retirées** pendant une saisie réelle (`UITextField` / `UITextView` en édition) et tant que le
/// navigateur est ouvert (les pages web ont leurs propres champs) : les flèches y déplacent alors le curseur.
/// En mode dessin, la toile PencilKit n'est pas une saisie : ←/→ tournent la page (décision de NOxygen59, 28/10).
///
/// ↑/↓ sont aussi captées, sans action : sinon le focus clavier d'iPadOS les utilisait pour entrer dans la bulle du
/// numéro de page, qui passait en saisie, et ←/→ ne tournaient plus les pages (recette du 28/10, RET-052).
///
/// Le cahier du Lexique a le même besoin (recherche, numéro de page) : l'écran affiché donne sa façon de tourner.
@MainActor
final class ReaderArrowKeys {
    static let shared = ReaderArrowKeys()

    /// Lecteur ou cahier affiché ; `nil` ailleurs.
    private weak var owner: AnyObject?
    /// Tourne la page de l'écran affiché ; `true` : flèche ←.
    private var turnPage: ((Bool) -> Void)?
    private weak var host: UIViewController?
    /// Champ en cours d'édition (notification de début d'édition), `nil` sinon.
    private weak var editingField: AnyObject?
    var webOpen = false { didSet { if webOpen != oldValue { refresh() } } }
    private var installed = false
    private var observers: [NSObjectProtocol] = []

    private let commands: [UIKeyCommand] = [
        (UIKeyCommand.inputLeftArrow, #selector(UIApplication.kyokashoArrowLeft(_:))),
        (UIKeyCommand.inputRightArrow, #selector(UIApplication.kyokashoArrowRight(_:))),
        (UIKeyCommand.inputUpArrow, #selector(UIApplication.kyokashoArrowIgnored(_:))),
        (UIKeyCommand.inputDownArrow, #selector(UIApplication.kyokashoArrowIgnored(_:))),
    ].map { input, action in
        let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
        command.wantsPriorityOverSystemBehavior = true
        return command
    }

    private init() {
        let center = NotificationCenter.default
        let begin = [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification]
        let end = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification]
        for name in begin {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { Self.shared.editingChanged(note.object as AnyObject?, editing: true) }
            })
        }
        for name in end {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
                MainActor.assumeIsolated { Self.shared.editingChanged(note.object as AnyObject?, editing: false) }
            })
        }
    }

    /// L'écran apparaît dans une fenêtre : les commandes vont sur son contrôleur racine.
    func attach(owner: AnyObject, window: UIWindow, turn: @escaping (Bool) -> Void) {
        self.owner = owner
        turnPage = turn
        if host !== window.rootViewController { remove() }
        host = window.rootViewController
        refresh()
    }

    /// L'écran disparaît : plus aucune commande.
    func detach(owner: AnyObject) {
        guard self.owner === owner else { return }
        remove()
        self.owner = nil
        turnPage = nil
        host = nil
        webOpen = false // le navigateur part avec son lecteur
    }

    private func editingChanged(_ field: AnyObject?, editing: Bool) {
        if editing {
            editingField = field
        } else if editingField === field || editingField == nil {
            editingField = nil
        }
        Diagnostics.log("Saisie \(editing ? "commencée" : "terminée") (\(field.map { String(describing: type(of: $0)) } ?? "?")) : "
                        + "flèches \(editing ? "rendues au champ" : "pour les pages")", "clavier")
        refresh()
    }

    private func refresh() {
        let active = owner != nil && host != nil && editingField == nil && !webOpen
        if active && !installed, let host {
            commands.forEach(host.addKeyCommand)
            installed = true
            Diagnostics.log("Flèches clavier actives sur \(String(describing: type(of: host)))", "clavier")
        } else if !active && installed {
            remove()
            Diagnostics.log("Flèches clavier retirées (\(editingField != nil ? "saisie" : webOpen ? "navigateur" : "écran fermé"))", "clavier")
        }
    }

    private func remove() {
        if installed, let host { commands.forEach(host.removeKeyCommand) }
        installed = false
    }

    fileprivate func turn(towardLeft: Bool) {
        guard owner != nil, let turnPage else { return }
        Diagnostics.log("Flèche \(towardLeft ? "←" : "→") ; premier répondeur = \(FirstResponder.name())", "clavier")
        turnPage(towardLeft)
    }
}

/// Cible des commandes : `UIApplication` termine la chaîne de répondeurs, elle reçoit l'action quel que soit
/// l'élément actif (aucun autre répondeur n'implémente ces sélecteurs).
extension UIApplication {
    @objc func kyokashoArrowLeft(_ sender: UIKeyCommand) {
        MainActor.assumeIsolated { ReaderArrowKeys.shared.turn(towardLeft: true) }
    }

    @objc func kyokashoArrowRight(_ sender: UIKeyCommand) {
        MainActor.assumeIsolated { ReaderArrowKeys.shared.turn(towardLeft: false) }
    }

    /// ↑/↓ : rien, volontairement (voir `ReaderArrowKeys`) ; seulement pour que le focus clavier ne les reçoive pas.
    @objc func kyokashoArrowIgnored(_ sender: UIKeyCommand) {
        MainActor.assumeIsolated { Diagnostics.log("Flèche ↑/↓ ignorée", "clavier") }
    }
}

/// Nom du premier répondeur, pour le journal de diagnostic seulement.
@MainActor
private enum FirstResponder {
    static weak var found: UIResponder?

    static func name() -> String {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.kyokashoReportFirstResponder(_:)), to: nil, from: nil, for: nil)
        return found.map { String(describing: type(of: $0)) } ?? "aucun"
    }
}

extension UIResponder {
    @objc fileprivate func kyokashoReportFirstResponder(_ sender: Any?) {
        MainActor.assumeIsolated { FirstResponder.found = self }
    }
}

/// Vue invisible de l'écran à pages : donne sa fenêtre à `ReaderArrowKeys` et retire les commandes à la fermeture.
struct ReaderArrowKeysHost: UIViewRepresentable {
    /// Objet qui vit aussi longtemps que l'écran : il dit à qui sont les commandes.
    let owner: AnyObject
    /// `true` : flèche ←. Ne doit pas retenir `owner`.
    let turn: (Bool) -> Void

    init(owner: AnyObject, turn: @escaping (Bool) -> Void) {
        self.owner = owner
        self.turn = turn
    }

    /// Même sens que les boutons-flèches à l'écran (`ReaderScreen.pageArrow`) ; en lecture de droite à gauche, ← avance.
    init(reader: ReaderController) {
        self.init(owner: reader) { [weak reader] towardLeft in
            guard let reader else { return }
            let forward = reader.settings.direction == .rightToLeft ? towardLeft : !towardLeft
            forward ? reader.next() : reader.previous()
        }
    }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        updateUIView(view, context: context)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        view.owner = owner
        view.turn = turn
    }

    static func dismantleUIView(_ view: HostView, coordinator: ()) {
        if let owner = view.owner { ReaderArrowKeys.shared.detach(owner: owner) }
    }

    final class HostView: UIView {
        weak var owner: AnyObject?
        var turn: ((Bool) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let owner, let turn else { return }
            if let window { ReaderArrowKeys.shared.attach(owner: owner, window: window, turn: turn) }
            else { ReaderArrowKeys.shared.detach(owner: owner) }
        }
    }
}
