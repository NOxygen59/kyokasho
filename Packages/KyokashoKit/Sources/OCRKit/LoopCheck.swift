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
    /// Pages restaurées, à réexaminer quelle que soit la date de leurs textes.
    public var pending: [Int]?
    /// La dernière actualisation n'a pas pu tout relire : le résultat gardé peut dater.
    public var late: Bool?

    public init(date: Date, scan: RepetitionDetector.Scan) {
        self.date = date
        checked = date
        examined = scan.examined
        unreadable = scan.unreadable
        pages = scan.loops
    }

    /// Remplace le résultat des seules pages réexaminées.
    public mutating func replace(_ targets: Set<Int>, with scan: RepetitionDetector.Scan, checked: Date) {
        pages = (pages.filter { !targets.contains($0.page) } + scan.loops).sorted { $0.page < $1.page }
        // Livre sans aucun texte à la dernière recherche, lu depuis : il y a maintenant de quoi dire « aucune boucle ».
        examined = max(examined, scan.examined)
        self.checked = checked
        let left = (pending ?? []).filter { !targets.contains($0) }
        pending = left.isEmpty ? nil : left
        late = nil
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
    /// Numéros de page des votes et des boucles : une opération sur les pages les vérifie avant de les déplacer (RET-048).
    public var pageNumbers: [Int] {
        Array(pages.keys) + (loopCheck?.pages.map(\.page) ?? []) + (loopCheck?.pending ?? []) + (loopRejected ?? []).map(\.page)
    }

    /// Pages en boucle à traiter : sans ce que l'utilisateur a signalé à tort.
    public var loops: [RepetitionDetector.PageLoop] { split(rejected: false) }
    /// Pages que l'utilisateur a signalées à tort et dont le texte n'a pas changé depuis.
    public var rejectedLoops: [RepetitionDetector.PageLoop] { split(rejected: true) }

    private func split(rejected: Bool) -> [RepetitionDetector.PageLoop] {
        (loopCheck?.pages ?? []).compactMap { loop in
            let known = (loopRejected ?? []).filter { $0.page == loop.page }.flatMap(\.sources)
            let sources = loop.sources.filter { source in
                known.contains { $0.reader == source.reader && $0.digest == source.digest } == rejected
            }
            return sources.isEmpty ? nil : .init(page: loop.page, sources: sources)
        }
    }

    /// Le rejet vise le texte de cette page : deux pages au même texte se rejettent séparément, et il tombe si le texte change.
    public mutating func rejectLoops(page: Int) {
        loopRejected = (loopRejected ?? []) + loops.filter { $0.page == page }
    }

    public mutating func restoreLoops(page: Int) { loopRejected?.removeAll { $0.page == page } }

    /// Ajoute une ligne à l'historique (20 gardées au plus).
    public mutating func recordLoops(_ event: LoopEvent) { loopEvents = Array(((loopEvents ?? []) + [event]).suffix(20)) }

    /// Pages ajoutées, supprimées ou revenues : boucles (repérées, écartées, à réexaminer) et textes d'illustrations suivent.
    /// `target` rend `nil` pour une page retirée ; `returned` : places des pages restaurées, dont les textes reviennent avec
    /// leur ancienne date.
    public mutating func movePages(returned: [Int] = [], _ target: (Int) -> Int?) {
        func moved(_ loops: [RepetitionDetector.PageLoop]) -> [RepetitionDetector.PageLoop] {
            loops.compactMap { loop in target(loop.page).map { .init(page: $0, sources: loop.sources) } }.sorted { $0.page < $1.page }
        }
        // Un extrait hors du livre (reste d'avant le 14/12/2026, où ils ne suivaient pas) s'en va sans bloquer l'opération.
        imageText = imageText.map { texts in
            Dictionary(uniqueKeysWithValues: texts.compactMap { page, lines in target(page).map { ($0, lines) } })
        }
        loopRejected = loopRejected.map(moved)
        guard var check = loopCheck else { return }
        check.pages = moved(check.pages)
        let pending = (check.pending ?? []).compactMap(target) + returned
        check.pending = pending.isEmpty ? nil : pending.sorted()
        loopCheck = check
    }

    /// Page restaurée : ce que l'utilisateur y avait signalé à tort et le texte de ses illustrations reviennent avec elle.
    public mutating func recoverPage(from saved: DocumentAnalysis, page: Int, at position: Int) {
        let back = (saved.loopRejected ?? []).filter { $0.page == page }.map { RepetitionDetector.PageLoop(page: position, sources: $0.sources) }
        if !back.isEmpty { loopRejected = (loopRejected ?? []) + back }
        if let lines = saved.imageText?[page] { imageText = (imageText ?? [:]).merging([position: lines]) { _, old in old } }
    }

    /// Fiabilité d'une page : nulle tant qu'elle boucle, même si des lignes concordent.
    public func reliability(of page: Page) -> Double {
        loops.contains { $0.page == page.source } ? 0 : page.reliability
    }
}
