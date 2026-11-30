// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Parcours critique (PLAN-DIAG-001 E4, contrat `E4-CONTRAT-v2.md` § 2, avenant AV-DIAG-010) : une action admise dit
/// dans le journal son début, ses étapes et **exactement une** issue terminale (`succes`, `erreur`, `annule`, `refus`),
/// avec un même `op`, la durée sur horloge monotone et, pour l'issue seulement, la mémoire de l'app.
///
/// Invariants :
/// - **une** issue : la première fermeture la réserve ; les suivantes sont ignorées et comptées (`extraFinishes`) ;
/// - **ordre** : une étape acceptée avant la fermeture est écrite avant l'issue ; une étape demandée après est ignorée ;
/// - `repli` n'est jamais une issue E4 (API fermée : pas de fermeture générique) ;
/// - aucune chaîne venue des données : étapes littérales, issue et cause fermées, nombres, `op`, `parent`, `ref`.
///
/// Concurrence : état sous `NSCondition` ; le récepteur n'est **jamais** appelé sous ce verrou. La fermeture attend que les
/// étapes en vol soient écrites. Restriction : le récepteur ne doit pas fermer ce même parcours (celui du centre ne le
/// fait jamais, et le centre abandonne déjà ses émissions réentrantes). L'objet se passe **explicitement** aux
/// `Task.detached` et fermetures : pas de « parcours courant » global.
public final class DiagnosticJourney: @unchecked Sendable {
    public typealias Report = @Sendable (DiagnosticEvent, DiagnosticLevel) -> Void
    public typealias Wants = @Sendable (DiagnosticLevel) -> Bool
    public static let center: Report = { event, level in DiagnosticCenter.shared.emit(level, event) }
    public static let centerWants: Wants = { DiagnosticCenter.shared.wants($0) }
    /// Plafond des sous-opérations **écrites** par parcours (contrat § 1, budget) ; au-delà, elles sont comptées.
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

    static func installedMemory() -> Int? {
        let provider = providerLock.withLock { self.provider }
        guard let value = provider?(), value > 0 else { return nil }
        return value
    }

    // MARK: État

    public let op: DiagnosticOperation
    public let parent: DiagnosticOperation?
    public let zone: DiagnosticZone
    private let ref: DiagnosticDocumentRef?
    private let report: Report
    private let wants: Wants
    private let now: @Sendable () -> UInt64
    private let memory: @Sendable () -> Int?
    private let started: UInt64
    /// `nil` pour un enfant tu (au-delà du plafond) : rien n'est écrit.
    private let silent: Bool

    private let state = NSCondition()
    private var closed = false
    private var inFlight = 0
    private var extra = 0
    private var children = 0
    private var silenced = 0
    private var late = 0

    /// Commence le parcours et écrit `debut` (niveau `info`). `now` rend des nanosecondes monotones (injectable).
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
        self.ref = ref
        self.report = report
        self.wants = wants
        self.now = now
        self.memory = memory
        self.silent = silent
        self.started = now()
        if !silent { report(DiagnosticEvent(.info, zone, step, outcome: .debut, op: op, parent: parent, ref: ref), .info) }
    }

    /// Sous-opération utile (un fichier d'un import multiple…) : son propre `op`, `parent` = celui-ci. Au-delà de
    /// `childBudget`, l'enfant est **tu** (rien d'écrit) et compté dans `silencedChildren`. Après la fermeture du parent,
    /// l'enfant reste permis (travail qui finit plus tard) mais est compté dans `lateChildren`.
    public func child(_ step: StaticString, zone: DiagnosticZone? = nil, ref: DiagnosticDocumentRef? = nil) -> DiagnosticJourney {
        let quiet: Bool = state.withLock {
            if closed { late += 1 }
            children += 1
            if children > Self.childBudget { silenced += 1; return true }
            return silent
        }
        return DiagnosticJourney(zone ?? self.zone, step, parent: op, ref: ref ?? self.ref, report: report, wants: wants,
                                 now: now, memory: memory, silent: quiet)
    }

    /// Étape intermédiaire (`info`) ; ignorée (et comptée) après la fermeture.
    public func step(_ step: StaticString, counts: [DiagnosticCount] = []) {
        let accepted: Bool = state.withLock {
            if closed { extra += 1; return false }
            inFlight += 1
            return true
        }
        guard accepted else { return }
        if !silent {
            report(DiagnosticEvent(.info, zone, step, outcome: .etape, op: op, parent: parent, counts: counts, ref: ref), .info)
        }
        state.withLock {
            inFlight -= 1
            if inFlight == 0 { state.broadcast() }
        }
    }

    // MARK: Issues (API fermée)

    /// Succès.
    @discardableResult
    public func succeed(_ step: StaticString, counts: [DiagnosticCount] = []) -> Bool {
        close(.succes, step, cause: .aucune, counts: counts)
    }

    /// Échec levé : `annule` pour une annulation reconnue (`CancellationError`, Cocoa `NSUserCancelledError`,
    /// `URLError(.cancelled)`), sinon `erreur` avec la cause réelle (domaine et numéro).
    @discardableResult
    public func fail(_ step: StaticString, _ error: Error, counts: [DiagnosticCount] = []) -> Bool {
        if Self.isCancellation(error) { return close(.annule, step, cause: .aucune, counts: counts) }
        return close(.erreur, step, cause: .from(error), counts: counts)
    }

    /// Échec **sans exception** (ex. une API qui rend `nil`) : cause fermée obligatoire, jamais `.aucune`.
    @discardableResult
    public func fail(_ step: StaticString, cause: DiagnosticCause, counts: [DiagnosticCount] = []) -> Bool {
        precondition(cause != .aucune && cause != .annulee, "échec sans exception : cause fermée requise")
        return close(.erreur, step, cause: cause, counts: counts)
    }

    /// Issue `erreur` reprise d'un événement E3 **capté à la source** (même étape littérale, même cause) : il n'est pas
    /// écrit une deuxième fois. Un événement d'annulation devient `annule`.
    @discardableResult
    public func transfer(_ event: DiagnosticEvent, counts: [DiagnosticCount] = []) -> Bool {
        if event.cause == .annulee { return close(.annule, event.step, cause: .aucune, counts: counts) }
        return close(.erreur, event.step, cause: event.cause == .aucune ? .inconnue : event.cause, counts: counts)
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

    /// Vrai si l'issue a été **réservée** (elle peut ne pas être encore écrite).
    public var isClosed: Bool { state.withLock { closed } }
    /// Fermetures ou étapes reçues après la première fermeture (ignorées).
    public var extraFinishes: Int { state.withLock { extra } }
    /// Enfants tus au-delà du plafond.
    public var silencedChildren: Int { state.withLock { silenced } }
    /// Enfants créés après la fermeture.
    public var lateChildren: Int { state.withLock { late } }

    /// Annulation reconnue par les parcours : `CancellationError`, Cocoa `NSUserCancelledError`, `URLError(.cancelled)`.
    public static func isCancellation(_ error: Error) -> Bool {
        DiagnosticCause.from(error) == .annulee || (error as? URLError)?.code == .cancelled
    }

    private func close(_ outcome: DiagnosticOutcome, _ step: StaticString, cause: DiagnosticCause, counts: [DiagnosticCount]) -> Bool {
        let first: Bool = state.withLock {
            if closed { extra += 1; return false }
            closed = true
            while inFlight > 0 { state.wait() }   // les étapes acceptées s'écrivent avant l'issue
            return true
        }
        guard first, !silent else { return first }
        let end = now()
        let elapsed: Int? = end >= started ? Int((end - started) / 1_000_000) : nil   // horloge qui recule : absente
        let level: DiagnosticLevel = outcome == .erreur ? .erreur : .info
        var allCounts = counts
        let quiet = silencedChildren
        if quiet > 0 { allCounts.append(DiagnosticCount("enfants_tus", quiet)) }
        let mb = wants(level) ? memory().flatMap { $0 > 0 ? $0 : nil } : nil   // mesurée seulement si la ligne s'écrit
        report(DiagnosticEvent(level, zone, step, outcome: outcome, cause: cause, op: op, parent: parent, durationMs: elapsed,
                               memoryMB: mb, counts: allCounts, ref: ref), level)
        return true
    }
}
