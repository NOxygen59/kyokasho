// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

extension DiagnosticEvent {
    /// Repli silencieux devenu visible (PLAN-DIAG-001 E3, AV-DIAG-003 AV3-01) : une vraie erreur a été rattrapée et
    /// l'opération a continué avec son repli habituel. Niveau `erreur`, issue **locale** `repli` (pas l'issue terminale
    /// de l'opération, réservée à E4), cause réduite au domaine et au numéro de l'erreur capturée.
    ///
    /// Une seule fabrique pour l'app et le harnais de tests : les essais comparent le même événement que celui écrit.
    /// `ref` se calcule seulement si l'identifiant est déjà en main (aucune relecture pour le diagnostic).
    public static func fallback(_ step: StaticString, zone: DiagnosticZone, error: Error,
                                ref: DiagnosticDocumentRef?) -> DiagnosticEvent {
        DiagnosticEvent(.erreur, zone, step, outcome: .repli, cause: .from(error), ref: ref)
    }
}

/// Plafond d'émission des replis lus souvent (AV-DIAG-003 AV3-01, AV3-04) : **une** émission par lancement pour
/// chaque couple (étape, texte de la cause), quels que soient l'appelant, la copie ou le remplacement. La clé ne
/// contient ni chemin ni identifiant ; le filtre ne garde aucun résultat du disque et ne touche qu'à l'émission :
/// lecture, décodage et repli se refont à chaque appel.
///
/// Mémoire bornée : au-delà de `capacity` clés, toute clé nouvelle est refusée (rien n'est émis) et comptée dans
/// `saturated`. Concurrence : état sous `NSLock`, décision atomique (deux fils ne peuvent pas émettre la même clé).
public final class DiagnosticOnceFilter: @unchecked Sendable {
    /// Filtre du lancement, partagé par l'app (`Diagnostics.failure(…, once: true)`) et le harnais.
    public static let shared = DiagnosticOnceFilter()

    public let capacity: Int
    private let lock = NSLock()
    private var seen: Set<String> = []
    private var refused = 0

    public init(capacity: Int = 64) { self.capacity = capacity }

    /// Vrai si l'événement doit être émis : première fois pour cette clé, et place disponible.
    public func admit(_ step: StaticString, _ cause: DiagnosticCause) -> Bool {
        let key = step.description + "|" + cause.text
        return lock.withLock {
            if seen.contains(key) { return false }
            guard seen.count < capacity else { refused += 1; return false }
            seen.insert(key)
            return true
        }
    }

    /// Clés refusées faute de place depuis le dernier `reset()`.
    public var saturated: Int { lock.withLock { refused } }

    /// Remise à neuf (essais, ou nouveau lancement simulé). Jamais appelée par l'app.
    public func reset() { lock.withLock { seen.removeAll(); refused = 0 } }
}

/// Absence normale d'un fichier (PLAN-DIAG-001 E3, AV-DIAG-004 AV4-02) : **seulement** l'erreur de premier niveau
/// « introuvable » (Cocoa 4 ou 260, POSIX `ENOENT`). L'erreur sous-jacente n'est jamais consultée : une permission ou
/// une E/S (257, 513, 256…) reste une panne. Réservé aux opérations de fichier, jamais à un décodage ni à une base.
/// Même règle que `PageShift.isMissingFile` (app), laissé tel quel.
public enum DiagnosticFileError {
    public static func isMissing(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain { return ns.code == NSFileNoSuchFileError || ns.code == NSFileReadNoSuchFileError }
        return ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOENT)
    }
}

/// Opération à repli silencieux qui ne peut pas quitter l'app (API propre à iOS, ex. `AVAudioSession`) : exécutée telle
/// quelle ; si elle lève, l'opération appelante continue comme avant et une ligne `repli` est émise (PLAN-DIAG-001 E3,
/// AV-DIAG-006 AV6-01). Plafond facultatif ; l'annulation n'est jamais un repli.
public enum DiagnosticAttempt {
    @discardableResult
    public static func run(_ step: StaticString, zone: DiagnosticZone, filter: DiagnosticOnceFilter? = nil,
                           report: (DiagnosticEvent) -> Void = { DiagnosticCenter.shared.emit(.erreur, $0) },
                           _ body: () throws -> Void) -> Bool {
        do { try body(); return true } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return false } // annulation : jamais un repli
            let event = DiagnosticEvent.fallback(step, zone: zone, error: error, ref: nil)
            if let filter, !filter.admit(step, event.cause) { return false }
            report(event)
            return false
        }
    }
}
