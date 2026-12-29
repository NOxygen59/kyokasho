// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Parcours critique (PLAN-DIAG-001 E4, contrat `E4-CONTRAT-v5.md` § 1, avenants AV-DIAG-010 et AV-DIAG-011) : un objet
/// **réserve** son début, ses étapes et **exactement une** issue terminale (`succes`, `erreur`, `annule`, `refus`), avec
/// un même `op`, la durée sur horloge monotone et, pour l'issue seulement, la mémoire de l'app. Ce qui est réservé est
/// ensuite **remis** au récepteur ; l'**écriture** au journal dépend de l'app et peut manquer (voir plus bas).
///
/// Invariants :
/// - **une** issue : la première fermeture la réserve (sous verrou) ; les suivantes sont ignorées et comptées ;
/// - **ordre** : chaque événement est remis au récepteur sur une file **série** propre au parcours, dans l'ordre de son
///   acceptation sous le verrou : une étape acceptée avant la fermeture est toujours remise avant l'issue ; une étape
///   demandée après la fermeture est refusée. Aucun appel ne **bloque** en attendant un récepteur : pas d'attente
///   cyclique possible entre parcours, même si un récepteur en ferme un autre ;
/// - le **bilan** (enfants tus, tardifs) est photographié au moment de la réservation de l'issue ;
/// - `repli` n'est jamais une issue E4 (API fermée) ; `transfer` n'accepte qu'un repli E3 en erreur ;
/// - aucune chaîne venue des données : étapes littérales, issue et cause fermées, nombres, `op`, `parent`, `ref`.
///
/// `op` corrèle les lignes d'un objet de façon **probabiliste** (`DiagnosticOperation`, 32 bits, collision non contrôlée).
/// Remise asynchrone : la ligne peut suivre l'appel de peu. L'ordre est garanti **par objet**, pas entre un
/// parent et ses enfants (chacun sa file) ni avec les lignes E3. Trois états : issue **réservée** (sous verrou), événement
/// **remis** au récepteur, ligne **écrite** par l'app (peut manquer : pas de récepteur, journal à l'écart, file pleine,
/// écriture en échec). Le plafond porte sur les enfants **admis** au budget, pas sur les lignes écrites.
/// L'objet se passe **explicitement** aux `Task.detached` et fermetures : pas de « parcours courant » global.
public final class DiagnosticJourney: @unchecked Sendable {
    public typealias Report = @Sendable (DiagnosticEvent, DiagnosticLevel) -> Void
    public typealias Wants = @Sendable (DiagnosticLevel) -> Bool
    public static let center: Report = { event, level in DiagnosticCenter.shared.emit(level, event) }
    public static let centerWants: Wants = { DiagnosticCenter.shared.wants($0) }
    /// Plafond des sous-opérations **admises** par parcours (budget E4 seulement ; les règles E3 ne changent pas). Un
    /// enfant admis est remis, pas forcément écrit.
    public static let childBudget = 20

    // MARK: Mémoire (installée une fois par l'app)

    private static let providerLock = NSLock()
    nonisolated(unsafe) private static var provider: (@Sendable () -> Int?)?

    /// Installe le fournisseur de mémoire (Mo) une seule fois ; renvoie `false` s'il y en avait déjà un. Une valeur
    /// `nil` ou `0` (mesure en échec) donne un champ absent, jamais `0`.
    @discardableResult
    public static func installMemoryProvider(_ provider: @escaping @Sendable () -> Int?) -> Bool {
        providerLock.withLock {
            guard self.provider == nil else { return false }
            self.provider = provider
            return true
        }
    }

    /// Réservé aux tests : retire le fournisseur installé.
    static func resetMemoryProviderForTests() { providerLock.withLock { provider = nil } }

    static func installedMemory() -> Int? {
        let provider = providerLock.withLock { self.provider }
        return provider?()
    }

    // MARK: Dernières durées (moniteur, 1.9.1)

    private static let durationsLock = NSLock()
    /// Une entrée par nom de parcours, des littéraux du code : la table ne grandit pas avec l'usage.
    nonisolated(unsafe) private static var durations: [String: Int] = [:]

    /// Durée (ms) du dernier parcours racine **réussi** de ce nom, mode diagnostic allumé ou non ; `nil` : aucun depuis le lancement.
    public static func lastDurationMs(_ name: String) -> Int? { durationsLock.withLock { durations[name] } }

    // MARK: État

    public let op: DiagnosticOperation
    public let parent: DiagnosticOperation?
    public let zone: DiagnosticZone
    /// Étape du début : nom du parcours.
    private let name: StaticString
    private let ref: DiagnosticDocumentRef?
    private let report: Report
    private let wants: Wants
    private let now: @Sendable () -> UInt64
    private let memory: @Sendable () -> Int?
    private let started: UInt64
    /// Enfant tu (au-delà du plafond) : rien n'est remis.
    private let silent: Bool
    /// File série de remise (ordre garanti, jamais d'attente du récepteur sous un verrou).
    private let delivery: DispatchQueue

    private let lock = NSLock()
    private var closed = false
    private var extra = 0
    private var children = 0
    private var silenced = 0
    private var late = 0

    /// Commence le parcours et remet `debut` (niveau `info`). `now` rend des nanosecondes monotones (injectable).
    public convenience init(_ zone: DiagnosticZone, _ step: StaticString, ref: DiagnosticDocumentRef? = nil,
                            report: @escaping Report = center, wants: @escaping Wants = centerWants,
                            now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
                            memory: (@Sendable () -> Int?)? = nil) {
        self.init(zone, step, parent: nil, ref: ref, report: report, wants: wants, now: now,
                  memory: memory ?? { DiagnosticJourney.installedMemory() }, silent: false)
    }

    private init(_ zone: DiagnosticZone, _ step: StaticString, parent: DiagnosticOperation?, ref: DiagnosticDocumentRef?,
                 report: @escaping Report, wants: @escaping Wants, now: @escaping @Sendable () -> UInt64,
                 memory: @escaping @Sendable () -> Int?, silent: Bool) {
        self.op = .new()
        self.parent = parent
        self.zone = zone
        self.name = step
        self.ref = ref
        self.report = report
        self.wants = wants
        self.now = now
        self.memory = memory
        self.silent = silent
        self.delivery = DispatchQueue(label: "kyokasho.diagnostic.parcours", qos: .utility)
        self.started = now()
        let event = DiagnosticEvent(.info, zone, step, outcome: .debut, op: op, parent: parent, ref: ref)
        if !silent { delivery.async { report(event, .info) } }
    }

    /// Sous-opération utile (un fichier d'un import multiple…) : son propre `op`, `parent` = celui-ci. Au-delà de
    /// `childBudget`, l'enfant est **tu** et compté (`enfants_tus`). Après la fermeture du parent, l'enfant reste permis
    /// (travail qui finit plus tard) mais compté à part (`lateChildren`), hors du bilan déjà photographié : remis s'il
    /// reste sous le budget, **tu au-delà** (ni début ni issue, compté seulement dans `lateChildren`, jamais dans
    /// `silencedChildren`). Un enfant d'un parcours tu est toujours tu.
    public func child(_ step: StaticString, zone: DiagnosticZone? = nil, ref: DiagnosticDocumentRef? = nil) -> DiagnosticJourney {
        let quiet: Bool = lock.withLock {
            if closed { late += 1 }
            children += 1
            if children > Self.childBudget { if !closed { silenced += 1 }; return true }
            return silent
        }
        return DiagnosticJourney(zone ?? self.zone, step, parent: op, ref: ref ?? self.ref, report: report, wants: wants,
                                 now: now, memory: memory, silent: quiet)
    }

    /// Étape intermédiaire (`info`) ; refusée (et comptée) après la fermeture.
    public func step(_ step: StaticString, counts: [DiagnosticCount] = []) {
        let event = DiagnosticEvent(.info, zone, step, outcome: .etape, op: op, parent: parent, counts: counts, ref: ref)
        let report = self.report, silent = self.silent
        lock.withLock {
            if closed { extra += 1; return }
            // Mise en file **sous** le verrou : l'ordre de la file suit l'ordre d'acceptation (la remise, elle, est hors verrou).
            if !silent { delivery.async { report(event, .info) } }
        }
    }

    // MARK: Issues (API fermée)

    /// Succès.
    @discardableResult
    public func succeed(_ step: StaticString, counts: [DiagnosticCount] = []) -> Bool {
        close(.succes, step, cause: .aucune, counts: counts)
    }

    /// Échec levé : `annule` pour une annulation reconnue (`isCancellation`), sinon `erreur` avec la cause réelle.
    @discardableResult
    public func fail(_ step: StaticString, _ error: Error, counts: [DiagnosticCount] = []) -> Bool {
        let cause = DiagnosticCause.from(error)   // une seule réduction pour décider et fermer
        if cause.isCancellation { return close(.annule, step, cause: .aucune, counts: counts) }
        return close(.erreur, step, cause: cause, counts: counts)
    }

    /// Échec **sans exception** (ex. une API qui rend `nil`) : cause fermée obligatoire (jamais `.aucune`). Une cause
    /// d'annulation (Swift, Cocoa, URL) donne `annule`, comme pour une erreur levée ou un repli capté.
    @discardableResult
    public func fail(_ step: StaticString, cause: DiagnosticCause, counts: [DiagnosticCount] = []) -> Bool {
        precondition(cause != .aucune, "échec sans exception : cause fermée requise")
        if cause.isCancellation { return close(.annule, step, cause: .aucune, counts: counts) }
        return close(.erreur, step, cause: cause, counts: counts)
    }

    /// Issue reprise d'un **repli E3 en erreur** capté à la source (même étape littérale, même cause), qui arrête ce
    /// parcours : il n'est pas écrit une deuxième fois. Une cause d'annulation (Swift, Cocoa, URL) donne `annule`.
    /// Tout autre événement est refusé (`false`, rien n'est fermé).
    @discardableResult
    public func transfer(_ event: DiagnosticEvent, counts: [DiagnosticCount] = []) -> Bool {
        guard event.outcome == .repli, event.level == .erreur, event.cause != .aucune else { return false }
        if event.cause.isCancellation { return close(.annule, event.step, cause: .aucune, counts: counts) }
        return close(.erreur, event.step, cause: event.cause, counts: counts)
    }

    /// Annulation (fenêtre fermée, action remplacée…).
    @discardableResult
    public func cancel(_ step: StaticString, counts: [DiagnosticCount] = []) -> Bool {
        close(.annule, step, cause: .aucune, counts: counts)
    }

    /// Refus : une garde empêche l'action (cause fermée facultative, ex. `doublon`).
    @discardableResult
    public func refuse(_ step: StaticString, cause: DiagnosticCause = .aucune, counts: [DiagnosticCount] = []) -> Bool {
        close(.refus, step, cause: cause, counts: counts)
    }

    /// **Tests seulement** (interne) : attend, **au plus** `timeout` secondes, la remise de ce qui a été accepté ; `false`
    /// si la file n'a pas fini à temps. Jamais depuis un récepteur ; n'attend pas l'écriture du journal par l'app.
    @discardableResult
    func flush(timeout: TimeInterval = 5) -> Bool {
        let done = DispatchSemaphore(value: 0)
        delivery.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    /// Vrai si l'issue a été **réservée** (elle peut ne pas être encore remise : voir `flush`).
    public var isClosed: Bool { lock.withLock { closed } }
    /// Fermetures ou étapes reçues après la première fermeture (ignorées).
    public var extraFinishes: Int { lock.withLock { extra } }
    /// Enfants tus au-delà du plafond, avant la fermeture.
    public var silencedChildren: Int { lock.withLock { silenced } }
    /// Enfants créés après la fermeture.
    public var lateChildren: Int { lock.withLock { late } }
    /// **Tests seulement** (interne) : enfants réservés jusqu'ici (tus compris), pour observer l'ordre d'une réservation.
    var reservedChildren: Int { lock.withLock { children } }

    /// Annulation reconnue par les parcours : `CancellationError`, Cocoa `NSUserCancelledError`, `URLError(.cancelled)`.
    public static func isCancellation(_ error: Error) -> Bool { DiagnosticCause.from(error).isCancellation }

    private func close(_ outcome: DiagnosticOutcome, _ step: StaticString, cause: DiagnosticCause, counts: [DiagnosticCount]) -> Bool {
        let end = now()
        let level: DiagnosticLevel = outcome == .erreur ? .erreur : .info
        let elapsed: Int? = end >= started ? Int((end - started) / 1_000_000) : nil   // horloge qui recule : absente
        let (op, parent, zone, ref) = (self.op, self.parent, self.zone, self.ref)
        let (report, wants, memory, silent) = (self.report, self.wants, self.memory, self.silent)
        return lock.withLock {
            if closed { extra += 1; return false }
            closed = true
            if outcome == .succes, parent == nil, let elapsed { Self.durationsLock.withLock { Self.durations[name.description] = elapsed } }
            var allCounts = counts
            if silenced > 0 { allCounts.append(DiagnosticCount("enfants_tus", silenced)) }   // bilan photographié ici
            if !silent {
                delivery.async {
                    // Mémoire mesurée seulement si le centre admet ce niveau **à la remise** (photographie : le centre refiltre
                    // ensuite ; la ligne peut encore manquer). Exception E4 assumée à la politique E2b (mémoire détaillée en
                    // mode manuel) : une `erreur` hors mode, ou une `info` en fenêtre automatique, peut porter `mem`.
                    let mb = wants(level) ? memory().flatMap { $0 > 0 ? $0 : nil } : nil
                    report(DiagnosticEvent(level, zone, step, outcome: outcome, cause: cause, op: op, parent: parent,
                                           durationMs: elapsed, memoryMB: mb, counts: allCounts, ref: ref), level)
                }
            }
            return true
        }
    }
}
