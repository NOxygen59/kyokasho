// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

/// Règle **unique** de choix de l'OCR d'une page (« OCR retenu »), partagée par tous les chemins du lecteur : page
/// posée, panneau Texte, toucher d'un mot, surlignage, rafraîchissement après une lecture IA.
///
/// Avant (recette iPad 1.5.2, enquête `ENQUETE-CLAUDE-FURIGANA-IPAD-VS-MAC-5ec3952`), la page posée relisait le cache dans
/// l'ordre des moteurs, tandis que « Lire la page », la file de lecture et le toucher choisissaient d'après les modèles
/// **installés** : en Auto sans NDLOCR ni PP-OCRv5, ils rendaient le cache Vision d'un livre déjà lu par NDLOCR, et les
/// deux résultats se remplaçaient à chaque geste (223 furigana, puis 74).
///
/// Décisions de NOxygen59 du 07/11/2026 (plan `PLAN-RECONSTRUCTION-OCR-PDF-5ec3952`, D1 et D2) et du 23/12/2026
/// (`PLAN-KITS-OCR-001` : des kits à la place du choix du moteur) :
/// - une lecture **déjà faite** et valide passe avant une nouvelle lecture, même si son modèle n'est plus installé : texte du
///   PDF s'il est vrai, puis NDLOCR, PP-OCRv5, GLM-OCR, Apple Vision ;
/// - « Relire avec le kit » retient ce moteur **pour la page** (`pinned`) tant que le lecteur est ouvert.
///
/// `hasTextLayer` : vraie couche de texte (pas un scan avec image pleine page), que le livre accepte d'utiliser
/// (`ReaderSettings.usesPDFText`).
public enum OCRSelectionPolicy {
    /// Ordre de recherche des lectures déjà faites. `pinned` : moteur retenu pour cette page.
    public static func cacheOrder(pinned: String?, hasTextLayer: Bool) -> [String] {
        if let pinned { return [pinned] }
        let scans = [OCREngineID.ndlocr, OCREngineID.ppocr5, OCREngineID.glmocr, OCREngineID.vision]
        return hasTextLayer ? [OCREngineID.pdfText] + scans : scans
    }

    /// Moteur d'une **nouvelle** lecture, quand aucune lecture faite n'est réutilisable : texte du PDF s'il est vrai, sinon le
    /// kit de base (NDLOCR ; PP-OCRv5 seul si le kit est incomplet), sinon Apple Vision, toujours présent.
    public static func engineToRead(pinned: String?, hasTextLayer: Bool, isInstalled: (String) -> Bool) -> String {
        if let pinned { return pinned }
        if hasTextLayer { return OCREngineID.pdfText }
        return [OCREngineID.ndlocr, OCREngineID.ppocr5].first(where: isInstalled) ?? OCREngineID.vision
    }

    /// Ordre dans lequel lire les lectures déjà faites d'une page : celles de `cacheOrder` d'abord, puis tous les autres
    /// moteurs, **texte du PDF compris**, sans doublon. Les suivants ne servent qu'à trouver une version **corrigée** (D7) :
    /// non corrigés, ils ne sont jamais pris à la place (contre-revue Codex de 4522367).
    public static func lookupOrder(pinned: String?, hasTextLayer: Bool) -> [String] {
        let all = [OCREngineID.pdfText, OCREngineID.ndlocr, OCREngineID.ppocr5, OCREngineID.glmocr, OCREngineID.vision]
        var seen = Set<String>()
        return (cacheOrder(pinned: pinned, hasTextLayer: hasTextLayer) + all).filter { seen.insert($0).inserted }
    }

    /// OCR retenu parmi les lectures déjà faites, données dans l'ordre de `lookupOrder`.
    ///
    /// D7 et décision F4 de NOxygen59 (07/11/2026) : les corrections restent attachées à leur moteur, mais l'OCR retenu
    /// les prend **toujours** en premier. Plusieurs versions corrigées : la première dans l'ordre de recherche. Sans
    /// correction : la première lecture d'un moteur de `choiceOrder` qui a du texte, une lecture vide seulement à défaut
    /// (le kit peut ne rien trouver là où Apple Vision avait lu). Aucune version n'est supprimée, fusionnée ni déplacée.
    public static func retained(among pages: [OCRPage], choiceOrder: [String]) -> OCRPage? {
        if let corrected = pages.first(where: isCorrected) { return corrected }
        let chosen = pages.filter { choiceOrder.contains($0.engine) }
        return chosen.first { !$0.lines.isEmpty } ?? chosen.first
    }

    /// Lecture dont au moins une ligne a été corrigée à la main.
    public static func isCorrected(_ page: OCRPage) -> Bool { page.hasManualEdits }
}
