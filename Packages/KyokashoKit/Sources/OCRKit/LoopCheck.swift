// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Dernière recherche de pages en boucle d'un livre, gardée dans son rapport d'analyse (demandes R-8 à R-10 de NOxygen59,
/// 14/12/2026) : rouvrir la fenêtre ne cherche plus tout à nouveau.
public struct LoopCheck: Codable, Sendable, Equatable {
    /// Recherche complète lancée par l'utilisateur (« Dernière vérification »).
    public var date: Date
    /// Dernier examen, même partiel : un texte écrit après est à réexaminer.
    public var checked: Date
    public var examined: Int
    public var unreadable: Int
    /// Toutes les pages repérées, celles « signalées à tort » comprises (`DocumentAnalysis.loops` les écarte).
    public var pages: [RepetitionDetector.PageLoop]

    public init(date: Date, scan: RepetitionDetector.Scan) {
        self.date = date
        checked = date
        examined = scan.examined
        unreadable = scan.unreadable
        pages = scan.loops
    }

    /// Remplace le résultat des seules pages réexaminées.
    public mutating func replace(_ examined: Set<Int>, with loops: [RepetitionDetector.PageLoop], checked: Date) {
        pages = (pages.filter { !examined.contains($0.page) } + loops).sorted { $0.page < $1.page }
        self.checked = checked
    }
}

/// Une ligne de l'historique des boucles : recherche, ou relance.
public struct LoopEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case search, retry }
    public var date: Date
    public var kind: Kind
    /// Pages en boucle trouvées, ou pages relancées.
    public var pages: Int
    /// Relance : pages corrigées.
    public var fixed: Int

    public init(date: Date, kind: Kind, pages: Int, fixed: Int = 0) {
        self.date = date
        self.kind = kind
        self.pages = pages
        self.fixed = fixed
    }
}

extension DocumentAnalysis {
    /// Pages en boucle à traiter : sans ce que l'utilisateur a signalé à tort.
    public var loops: [RepetitionDetector.PageLoop] { split(rejected: false) }
    /// Pages que l'utilisateur a signalées à tort et dont le texte n'a pas changé depuis.
    public var rejectedLoops: [RepetitionDetector.PageLoop] { split(rejected: true) }

    private func split(rejected: Bool) -> [RepetitionDetector.PageLoop] {
        let known = Set(loopRejected ?? [])
        return (loopCheck?.pages ?? []).compactMap { loop in
            let sources = loop.sources.filter { known.contains(Self.rejection($0)) == rejected }
            return sources.isEmpty ? nil : .init(page: loop.page, sources: sources)
        }
    }

    /// Le rejet vise un texte, pas un numéro de page : il suit la page déplacée, et tombe si le texte change.
    private static func rejection(_ source: RepetitionDetector.PageLoop.Source) -> String { source.reader + ":" + source.digest }

    public mutating func rejectLoops(page: Int) {
        let new = loops.filter { $0.page == page }.flatMap(\.sources).map(Self.rejection)
        if !new.isEmpty { loopRejected = (loopRejected ?? []) + new }
    }

    public mutating func restoreLoops(page: Int) {
        let gone = Set(rejectedLoops.filter { $0.page == page }.flatMap(\.sources).map(Self.rejection))
        loopRejected?.removeAll { gone.contains($0) }
    }

    /// Ajoute une ligne à l'historique (20 gardées au plus).
    public mutating func recordLoops(_ event: LoopEvent) { loopEvents = Array(((loopEvents ?? []) + [event]).suffix(20)) }

    /// Pages ajoutées ou supprimées : les pages repérées suivent. `nil` : page retirée.
    public mutating func moveLoops(_ target: (Int) -> Int?) {
        guard var check = loopCheck else { return }
        check.pages = check.pages.compactMap { loop in
            target(loop.page).map { .init(page: $0, sources: loop.sources) }
        }.sorted { $0.page < $1.page }
        loopCheck = check
    }

    /// Fiabilité d'une page : nulle tant qu'elle boucle, même si des lignes concordent.
    public func reliability(of page: Page) -> Double {
        loops.contains { $0.page == page.source } ? 0 : page.reliability
    }
}
