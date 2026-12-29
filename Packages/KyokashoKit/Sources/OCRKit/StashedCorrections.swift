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
/// corrigé si on lui servait le texte d'une version antérieure. Une ligne déjà corrigée (son
/// `originalText` est posé) n'est jamais retouchée. Limite : après un arrêt au pire moment, une
/// entrée sans rang (ancien fichier, texte alors unique) peut être posée sur une autre ligne identique.
///
/// Lignes au même texte lu (« 同上 » répété) : le rang gardé désigne la bonne. Si elle n'existe plus ou porte une autre
/// correction, la première libre la reçoit, comme avant ce rang. Une page enregistrée avec la correction juste avant un
/// arrêt (dossier pas encore vidé) peut repasser ici : la ligne de ce rang la porte déjà, elle n'est pas posée ailleurs.
/// Une entrée n'est retirée que si sa pose vient de changer le texte d'une ligne libre.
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
            // Sans rang, et déjà posée sur une ligne : l'app a pu s'arrêter entre l'écriture de la page et le retrait de
            // l'entrée. La reposer viserait une autre ligne de même texte ; l'entrée attend.
            if candidate.entry.rank == nil, same.contains(where: {
                result.lines[$0].originalText != nil && result.lines[$0].text == candidate.entry.corrected
            }) { continue }
            let isFree = { result.lines[$0].originalText == nil }
            let target = candidate.entry.rank.flatMap { same.indices.contains($0) ? same[$0] : nil }
            // La page reçue porte déjà cette correction sur cette ligne : rien ne dit quelle entrée l'a posée. L'entrée
            // attend ; ni posée ailleurs, ni retirée.
            if let target, page.lines[target].originalText != nil, page.lines[target].text == candidate.entry.corrected { continue }
            guard let index = target.flatMap({ isFree($0) ? $0 : nil }) ?? same.first(where: isFree) else { continue }
            result.lines[index] = result.lines[index].acceptingCorrection(candidate.entry.corrected)
            // Texte relu déjà égal à la correction : la ligne est marquée corrigée, mais rien ne la dit occupée. L'entrée
            // attend, sinon une autre correction posée sur cette ligne la ferait perdre.
            guard result.lines[index].originalText != nil else { continue }
            appliedPerFile[candidate.file, default: []].append(candidate.entry)
            applied += 1
        }
        // « Une correction appliquée est retirée du dossier, les autres restent » : fichier par
        // fichier, un seul passage, une fois le résultat enregistré.
        let commit = { for (file, entries) in appliedPerFile { aside.removeApplied(documentId: documentId, file: file, entries: entries) } }
        return result == page ? nil : (result, applied, commit)
    }
}
