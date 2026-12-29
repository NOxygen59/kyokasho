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
    /// Textes examinés ; 0 : rien à examiner, ce qui n'est pas « aucune boucle ».
    public var examined: Int
    /// Textes illisibles au dernier examen : leurs pages sont dans `pending`.
    public var unreadable: Int
    /// Toutes les pages repérées, celles « signalées à tort » comprises (`DocumentAnalysis.loops` les écarte).
    public var pages: [RepetitionDetector.PageLoop]
    /// À réexaminer quelle que soit la date de leurs textes : pages restaurées, textes illisibles, et pages corrigées à la main
    /// (annuler la correction rend l'ancienne lecture sans la réécrire ; revue Codex, passage 4).
    public var pending: [Int]?
    /// La dernière actualisation n'a pas pu savoir quels textes ont changé : le résultat gardé peut dater.
    public var late: Bool?

    /// Langue de lecture du livre à cet examen : elle normalise les textes, donc peut révéler ou cacher une boucle sans
    /// qu'aucun fichier change (relecture finale Codex).
    public var language: OCRTargetLanguage?

    /// `previous` : résultat d'avant, gardé pour les seuls textes que cette recherche n'a pas pu lire.
    public init(date: Date, scan: RepetitionDetector.Scan, language: OCRTargetLanguage? = nil, previous: LoopCheck? = nil) {
        self.date = date
        self.language = language
        checked = date
        examined = scan.examined
        unreadable = scan.unreadable
        pages = Self.loops(scan, keeping: previous?.pages ?? [])
        pending = Self.waiting(scan)
    }

    /// Un texte illisible n'est pas un texte réparé : sa boucle connue reste. Celle d'une lecture corrigée à la main reste
    /// cachée : la correction annulée, elle revient même si la lecture ne peut pas être relue (revue Codex, passage 5).
    private static func loops(_ scan: RepetitionDetector.Scan, keeping old: [RepetitionDetector.PageLoop]) -> [RepetitionDetector.PageLoop] {
        var found = scan.loops
        for loop in old {
            let kept: [RepetitionDetector.PageLoop.Source] = loop.sources.compactMap { source in
                var source = source
                source.hidden = scan.corrected.contains(loop.page) && source.reader == scan.ocrReader ? true : nil
                return source.hidden == true || scan.unread[loop.page]?.contains(source.reader) == true ? source : nil
            }
            guard !kept.isEmpty else { continue }
            if let i = found.firstIndex(where: { $0.page == loop.page }) { found[i].sources += kept }
            else { found.append(.init(page: loop.page, sources: kept)) }
        }
        return found.sorted { $0.page < $1.page }
    }

    private static func waiting(_ scan: RepetitionDetector.Scan, and others: [Int] = []) -> [Int]? {
        let pages = scan.corrected.union(scan.unread.keys).union(others)
        return pages.isEmpty ? nil : pages.sorted()
    }

    /// Réexaminer les textes écrits depuis cette date : tous si la langue a changé, ou si l'horloge a été reculée.
    public func changes(language: OCRTargetLanguage, now: Date) -> Date {
        self.language == language && checked <= now ? checked : .distantPast
    }

    /// Textes qu'une recherche complète examinerait, d'après les noms de fichiers du livre (`<lecteur>-<page>.md`) : la lecture
    /// d'une page corrigée à la main n'en est pas.
    public static func examinable(files: [String], ocrReader: String, correctedReader: String, translations: Set<String>) -> Int {
        let texts = files.compactMap { name -> (reader: String, page: String)? in
            guard name.hasSuffix(".md"), let dash = name.lastIndex(of: "-") else { return nil }
            let page = String(name[name.index(after: dash)...].dropLast(3))
            // Seuls les noms que la recherche lira : pas « -01 ».
            guard let number = Int(page), String(number) == page else { return nil }
            return (String(name[..<dash]), page)
        }
        let corrected = Set(texts.filter { $0.reader == correctedReader }.map(\.page))
        return texts.filter { translations.contains($0.reader) || ($0.reader == ocrReader && !corrected.contains($0.page)) }.count
    }

    /// Remplace le résultat des seules pages réexaminées ; `targets` contient toujours `pending`. `texts` : textes présents dans
    /// tout le livre (`examinable`), recomptés car un texte peut partir sans qu'aucun fichier soit écrit (page retirée,
    /// traduction effacée ; relecture finale Codex).
    public mutating func replace(_ targets: Set<Int>, with scan: RepetitionDetector.Scan, texts: Int, checked: Date) {
        pages = (pages.filter { !targets.contains($0.page) } + Self.loops(scan, keeping: pages)).sorted { $0.page < $1.page }
        unreadable = scan.unreadable
        examined = max(0, texts - scan.unreadable)
        self.checked = checked
        pending = Self.waiting(scan, and: (pending ?? []).filter { !targets.contains($0) })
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
                source.hidden != true && known.contains { $0.reader == source.reader && $0.digest == source.digest } == rejected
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

    /// Page restaurée : sa boucle connue (son vote revient aussi, il ne doit pas passer pour fiable en attendant le réexamen),
    /// ce que l'utilisateur y avait signalé à tort et le texte de ses illustrations reviennent avec elle.
    public mutating func recoverPage(from saved: DocumentAnalysis, page: Int, at position: Int) {
        let back = (saved.loopRejected ?? []).filter { $0.page == page }.map { RepetitionDetector.PageLoop(page: position, sources: $0.sources) }
        if !back.isEmpty { loopRejected = (loopRejected ?? []) + back }
        let looping = (saved.loopCheck?.pages ?? []).filter { $0.page == page }.map { RepetitionDetector.PageLoop(page: position, sources: $0.sources) }
        if let check = loopCheck { loopCheck?.pages = (check.pages + looping).sorted { $0.page < $1.page } }
        if let lines = saved.imageText?[page] { imageText = (imageText ?? [:]).merging([position: lines]) { _, old in old } }
    }

    /// Fiabilité d'une page : nulle tant qu'elle boucle, même si des lignes concordent.
    public func reliability(of page: Page) -> Double {
        loops.contains { $0.page == page.source } ? 0 : page.reliability
    }
}
