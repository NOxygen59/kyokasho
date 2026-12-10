// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Parcours du lancement de l'app (PLAN-DIAG-001 E4, lot L7, `E4-L7-CONTRAT.md`) : **une** racine `lancement` (zone
/// `app`) ouverte dans `KyokashoApp.init` (après l'installation du centre, avant la restauration et les bases), reprise
/// par `AppModel.init` et fermée à la fin de son init **synchrone**, sans rien réordonner ni toucher aux alertes.
///
/// Décision (une seule issue, `finish`) : restauration inachevée → `refus` sans cause (le refus des bases qui en découle
/// n'est pas doublé) ; sinon échec d'ouverture ou de préparation de la base principale → `erreur` avec sa cause réduite
/// par le socle (`annule` sans cause si le socle atteste une annulation) ; sinon `succes`, avec les seuls compteurs vrais
/// parmi `cartes_hs`, `dictionnaires_hs`, `reglages_hs` (résumé : leurs pannes gardent leurs propres lignes, sans lien
/// par `op`). Le texte de `lastError` n'est jamais lu.
///
/// Limites (contrat § 4) : `debut`, `refus` et `succes` sont `info`, donc écrits seulement en mode détaillé ; les
/// lectures de la bibliothèque et des dossiers ne sont pas un critère (leur échec, pendant ou après l'init, garde sa
/// propre ligne, sans ordre garanti avec celles-ci) ; une ligne remise avant l'installation du centre est perdue.
public enum LaunchJourney {
    /// État relevé par `AppModel.init` ; aucun texte, seulement des faits.
    public struct State {
        public var restoreBlocked: Bool
        public var databaseError: Error?
        public var reviewFailed: Bool
        public var dictionaryFailed: Bool
        public var settingsFailed: Bool
        public init(restoreBlocked: Bool, databaseError: Error?, reviewFailed: Bool, dictionaryFailed: Bool,
                    settingsFailed: Bool) {
            self.restoreBlocked = restoreBlocked; self.databaseError = databaseError; self.reviewFailed = reviewFailed
            self.dictionaryFailed = dictionaryFailed; self.settingsFailed = settingsFailed
        }
    }

    public typealias Make = () -> DiagnosticJourney
    public static let app: Make = { DiagnosticJourney(.app, "lancement") }

    private static let lock = NSLock()
    private static var pending: DiagnosticJourney?
    /// Droit d'ouverture du lancement, réclamé une seule fois par processus (par `begin` ou par le premier `take` de secours).
    private static var claimed = false

    /// Ouvre la racine et réclame le droit d'ouverture ; sans effet s'il est déjà réclamé. La durée de l'issue compte depuis ici.
    public static func begin(make: Make = app) {
        lock.withLock {
            guard !claimed else { return }
            claimed = true
            pending = make()
        }
    }

    /// Rend la racine ouverte par `begin`, une seule fois. Sans `begin` préalable, réclame le droit et ouvre une racine
    /// (durée plus courte). Une fois la racine rendue, tout autre appel rend `nil` : jamais deux lancements par processus.
    public static func take(make: Make = app) -> DiagnosticJourney? {
        lock.withLock {
            if let journey = pending { pending = nil; return journey }
            guard !claimed else { return nil }
            claimed = true
            return make()
        }
    }

    /// Ferme le lancement selon la règle ci-dessus.
    public static func finish(_ journey: DiagnosticJourney?, _ state: State) {
        guard let journey else { return }
        if state.restoreBlocked {
            journey.refuse("lancement_restauration_bloquee")
        } else if let error = state.databaseError {
            journey.fail("lancement_base", error)
        } else {
            var counts: [DiagnosticCount] = []
            if state.reviewFailed { counts.append(DiagnosticCount("cartes_hs", 1)) }
            if state.dictionaryFailed { counts.append(DiagnosticCount("dictionnaires_hs", 1)) }
            if state.settingsFailed { counts.append(DiagnosticCount("reglages_hs", 1)) }
            journey.succeed("lancement", counts: counts)
        }
    }

    /// **Tests seulement** : remet l'état du processus à zéro.
    static func resetForTests() { lock.withLock { pending = nil; claimed = false } }
}
