// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Domaine d'une cause `systeme` : **non constructible depuis un texte** (E4 option A, A1, AV-DIAG-011). Il naît
/// seulement dans `reduce(_:)`, appelée par `DiagnosticCause.from(_:)` (domaine système attesté par le type de l'erreur,
/// ou identité du type) ; les tests passent par la porte `@_spi(Testing) test(_:)`, refusée hors de ce fichier dans l'app
/// et les paquets (`tests/test_diagnostic_cause_closed.py`). Ce fichier est figé (`tests/test_diagnostic_domain_frozen.py`,
/// analyse de dérive `E4-A1-ANALYSE-DERIVE-GARDE.md`). Le rendu reste borné (`safeDomain`), en défense.
public struct DiagnosticDomain: Sendable, Hashable {
    let raw: String
    /// `private` : seules `reduce(_:)` et la porte de test, **dans ce type**, créent un domaine. Ce fichier ne contient
    /// que ce type et il est **figé** (`tests/test_diagnostic_domain_frozen.py`) : aucun membre ne s'ajoute sans revue R2.
    private init(attested raw: String) { self.raw = raw }

    /// Réduction d'une erreur en cause (appelée seulement par `DiagnosticCause.from(_:)`) : voir sa documentation.
    static func reduce(_ error: Error) -> DiagnosticCause {
        if error is CancellationError { return .annulee }
        let ns = error as NSError
        let (declared, code) = (ns.domain, ns.code)
        // Attesté : rangé comme `NSError`, ou type Foundation de la liste fermée (`DecodingError`, `EncodingError` : enums
        // Swift non rangés comme `NSError`, dont le pont donne Cocoa 4864/4866 ; lignes E3 inchangées, mesuré le 01/12).
        let attested = Swift.type(of: error) is NSError.Type || error is DecodingError || error is EncodingError
        guard attested else {
            // Erreur Swift : l'identité vient du **type**, jamais du domaine fourni.
            return .systeme(domain: DiagnosticDomain(attested: String(reflecting: Swift.type(of: error))), code: code)
        }
        guard let system = DiagnosticCause.systemDomains.first(where: { $0 == declared }) else {
            return .systeme(domain: DiagnosticDomain(attested: "autre"), code: code)   // `NSError` libre : non attesté
        }
        if system == NSCocoaErrorDomain && code == NSUserCancelledError { return .annulee }
        return .systeme(domain: DiagnosticDomain(attested: system), code: code)
    }

    /// **Tests seulement** : domaine attendu dans une assertion.
    @_spi(Testing) public static func test(_ raw: String) -> DiagnosticDomain { DiagnosticDomain(attested: raw) }

    /// Texte de la ligne : domaine système, nom de type d'un module approuvé, sinon `autre`.
    public var text: String { DiagnosticCause.safeDomain(raw) }
}
