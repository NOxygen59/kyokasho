// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Qui cède la place quand plusieurs lectures IA veulent la mémoire : un modèle remplacé en pleine page y reste jusqu'à la
/// fin de cette page, à côté du nouveau. Seules les lectures **automatiques** cèdent ; une demande de l'utilisateur, jamais.
public enum AITurn {
    /// La lecture automatique d'un livre attend celle d'un livre lancé avant, et l'analyse d'un **autre** livre. L'analyse du
    /// même livre ne la fait pas attendre : elle lit les mêmes pages, la lecture automatique s'arrête. `readsBook` faux : ce
    /// livre est traduit ou corrigé, ses pages manquantes ne sont lues par personne, la lecture automatique reprend ensuite.
    public static func scanWaits(documentId: String, analyzing: String?, readsBook: Bool, earlierScan: Bool) -> Bool {
        earlierScan || (analyzing != nil && (analyzing != documentId || !readsBook))
    }

    /// La relecture automatique des lignes douteuses est remise à la prochaine visite de la page si un autre modèle sert ou
    /// se charge. `readingBook` : lecture ou analyse d'un livre en cours, même entre deux pages (modèle alors libre un instant).
    public static func rereadWaits(for directory: URL, loaded: URL?, loading: URL?, inUse: Bool, readingBook: Bool) -> Bool {
        readingBook || (inUse && (loading ?? loaded) != directory)
    }
}

/// Pages en échec d'une lecture de tout le document. Un arrêt n'est pas un échec.
public struct ReadFailureCount {
    public private(set) var pages = 0

    public init() {}

    /// `stopped` : l'arrêt a été demandé ; un moteur peut alors le signaler sous une autre forme d'erreur.
    public mutating func add(_ error: Error, stopped: Bool) {
        if !stopped, !(error is CancellationError) { pages += 1 }
    }
}
