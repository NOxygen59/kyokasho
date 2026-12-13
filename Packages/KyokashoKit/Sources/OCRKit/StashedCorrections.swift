// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import ReaderCore

/// Remise des corrections manuelles mises de côté pendant un remplacement de document
/// (décision DEC-C3, voir `CorrectionAsideStore`) : quand un nouveau résultat OCR est
/// enregistré pour le document remplacé, chaque ligne relue dont le texte est **identique** au
/// texte lu d'origine d'une correction mise de côté pour cette page et ce moteur reçoit la
/// correction, exactement comme une correction faite à la main (`OCRLine.acceptingCorrection`) ;
/// la correction appliquée est retirée du dossier, les autres restent pour une relecture suivante.
///
/// Invariant : le rapprochement se fait sur le texte relu **tel qu'enregistré** (résultat déjà
/// normalisé par `OCRService`), par égalité stricte — un texte différent n'est jamais retouché :
/// une ligne ou un paragraphe nouvellement lus décriraient un contenu que l'utilisateur n'a pas
/// corrigé si on lui servait le texte d'une version antérieure. Une entrée restée dans le dossier
/// après un arrêt au pire moment ne s'applique jamais deux fois : la ligne déjà corrigée (son
/// `originalText` est posé) ne concorde plus avec le texte lu d'origine.
///
/// Lignes au même texte lu (« 同上 » répété) : le rang gardé désigne la bonne. Si elle n'existe plus ou porte une autre
/// correction, la première libre la reçoit, comme avant ce rang. Une page enregistrée avec la correction juste avant un
/// arrêt (dossier pas encore vidé) peut repasser ici : la ligne de ce rang la porte déjà, elle n'est pas posée ailleurs.
public enum StashedCorrections {
    /// Lignes corrigées à la main d'un résultat, à mettre de côté.
    public static func entries(of page: OCRPage) -> [KeptCorrection] {
        let read = page.lines.map { $0.originalText ?? $0.text }
        return page.lines.indices.compactMap { index in
            guard let original = page.lines[index].originalText else { return nil }
            let same = read.indices.filter { read[$0] == read[index] }
            return KeptCorrection(original: original, corrected: page.lines[index].text,
                                  rank: same.count > 1 ? same.firstIndex(of: index) : nil)
        }
    }

    /// Applique les corrections mises de côté à un nouveau résultat. Retourne la page corrigée
    /// et le nombre de corrections appliquées, ou `nil` si rien ne concorde (le dossier peut
    /// très bien ne pas exister : le document n'a pas été remplacé).
    /// `commit` retire les corrections appliquées du dossier de côté : à appeler **après** l'écriture réussie du
    /// résultat (revue R2, S3 : sinon un échec d'écriture perdait la correction des deux côtés).
    static func applied(to page: OCRPage, documentId: String, pageIndex: Int) -> (page: OCRPage, applied: Int, commit: () -> Void)? {
        let aside = CorrectionAsideStore.shared
        let pending = aside.pendingCorrections(documentId: documentId, pageIndex: pageIndex, engine: page.engine)
        guard !pending.isEmpty else { return nil }
        var result = page
        var applied = 0
        var appliedPerFile: [URL: [KeptCorrection]] = [:]
        /// Une ligne ne justifie le retrait que d'une seule correction par passage.
        var used: Set<Int> = []
        for candidate in pending {
            // Une ligne pas encore corrigée du nouveau PDF porte le texte lu : c'est à elle que
            // la correction s'applique (une ligne déjà corrigée concordait, mais son texte est
            // celui de la correction ; le rapprochement ne peut pas la viser deux fois).
            // Analyse avant candidate 1.5.5 (DeepSeek #2) : le texte relu est normalisé (table T6), le texte mis
            // de côté peut ne pas l'être (correction faite avant 1.5.5) : les deux formes sont acceptées.
            let original = candidate.entry.original, normalizedOriginal = JapaneseOCRText.normalize(original)
            let read = result.lines.map { $0.originalText ?? $0.text }
            // Le texte exact d'abord : en langue automatique, 对 et 対 sont deux lignes différentes.
            let exact = read.indices.filter { read[$0] == original }
            let same = exact.isEmpty ? read.indices.filter { read[$0] == normalizedOriginal } : exact
            let isFree = { !used.contains($0) && result.lines[$0].originalText == nil }
            // Seul le rang désigne une ligne : sans lui, une correction déjà posée ne se devine pas (elle pourrait être
            // celle d'une jumelle, dont l'entrée serait perdue).
            let target = candidate.entry.rank.flatMap { same.indices.contains($0) ? same[$0] : nil }.flatMap {
                // « Déjà posée » : avant ce passage, donc dans la page reçue.
                isFree($0) || (!used.contains($0) && page.lines[$0].text == candidate.entry.corrected) ? $0 : nil
            }
            guard let index = target ?? same.first(where: isFree) else { continue }
            used.insert(index)
            appliedPerFile[candidate.file, default: []].append(candidate.entry)
            if result.lines[index].originalText != nil { continue }
            result.lines[index] = result.lines[index].acceptingCorrection(candidate.entry.corrected)
            applied += 1
        }
        // « Une correction appliquée est retirée du dossier, les autres restent » : fichier par
        // fichier, un seul passage, une fois le résultat enregistré.
        let commit = { for (file, entries) in appliedPerFile { aside.removeApplied(documentId: documentId, file: file, entries: entries) } }
        return appliedPerFile.isEmpty ? nil : (result, applied, commit)
    }
}
