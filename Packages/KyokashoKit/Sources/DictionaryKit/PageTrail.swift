// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

/// Identité de chaque page de la pile d'une fiche. Un numéro ne resert jamais : un nouveau mot, même à la profondeur
/// d'un ancien, est une autre page.
public struct PageTrail {
    private var ids: [Int] = []
    private var last = 0

    public init() {}

    public var current: Int { ids.last ?? 0 }

    public mutating func follow(depth: Int) {
        if depth < ids.count { ids.removeLast(ids.count - depth) }
        while ids.count < depth { last += 1; ids.append(last) }
    }
}

/// Positions de défilement des pages d'une fiche : une seule vue web les affiche toutes, rechargée à chaque fois.
public struct PageScroll {
    private var page = 0
    private var offsets: [Int: Double] = [:]
    /// Rubriques dépliées de chaque page, par rang : sans elles, la position rendue tomberait sur un autre passage.
    private var opened: [Int: [Int]] = [:]
    /// Position à rendre quand la page affichée aura fini de se charger.
    private var pending: Double?

    public init() {}

    /// `offset` : position de la page affichée jusqu'ici. Sans effet si la page reste la même.
    /// Renvoie `true` au retour sur une page déjà vue.
    @discardableResult
    public mutating func show(_ page: Int, leavingAt offset: Double) -> Bool {
        guard page != self.page else { return false }
        // Quittée avant la fin de son propre retour : sa vraie position est celle encore attendue.
        offsets[self.page] = pending ?? offset
        self.page = page
        pending = offsets[page]
        return pending != nil
    }

    /// Page affichée sur le point d'être rechargée : sa position sera rendue. Sans effet pour une autre page.
    public mutating func reload(_ page: Int, at offset: Double) {
        if page == self.page, pending == nil { pending = offset }
    }

    /// Rubriques dépliées de la page affichée. Pendant un retour, la page dit d'abord son état de départ : ignoré.
    public mutating func note(opened ranks: [Int]) {
        if pending == nil { opened[page] = ranks }
    }

    /// Page chargée : ce qu'il faut exécuter pour la rendre comme elle était, une seule fois.
    public mutating func loaded() -> String? {
        guard let y = pending else { return nil }
        pending = nil
        let ranks = opened[page].map { "document.querySelectorAll('details').forEach((d,i)=>{d.open=\($0).includes(i)});" } ?? ""
        return ranks + "window.scrollTo(0,\(y))"
    }

    /// Dit à l'app quelles rubriques sont dépliées, à chaque changement.
    public static let script = """
        document.addEventListener('toggle',function(){
          const open=[];document.querySelectorAll('details').forEach((d,i)=>{if(d.open)open.push(i)});
          window.webkit.messageHandlers.kyokasho.postMessage({type:'opened',ranks:open});
        },true);
        """
}
