// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

/// Liste « qui prend quoi » du moniteur déplié (PLAN-MONITEUR-LISTE-001, validé par NOxygen59 le 18/12/2026).
///
/// iPadOS ne donne ni le CPU ni la mémoire par fonction. Le CPU vient des fils de l'app, regroupés par travail (fils
/// `kyo.<travail>` et fil de l'interface) : c'est la même mesure que le total, donc le reste est une vraie différence.
/// La mémoire n'est connue que pour l'IA (compteur MLX, global à tous les modèles) et estimée pour les images de pages ;
/// le reste de l'empreinte n'est qu'approché (`≈`), car ces compteurs ne mesurent pas tout à fait la même chose.
/// Logique pure, testée sur Mac.
public enum MonitorBreakdown {
    public struct Line: Equatable, Sendable {
        public let title: String
        public let detail: String?
        /// Pourcentage d'un cœur (100 = un cœur plein) ; `nil` : pas de CPU propre mesuré.
        public let cpu: Double?
        public let memoryMB: Int?
        /// Mémoire estimée ou approchée, affichée avec « ≈ ».
        public let memoryEstimated: Bool
        /// Ligne « reste de l'app », toujours en dernier.
        public let isRest: Bool
    }

    public struct Usage: Sendable {
        public let title: String
        public let detail: String?
        public let cpu: Double?
        public let memoryMB: Int?
        public let memoryEstimated: Bool

        public init(title: String, detail: String? = nil, cpu: Double? = nil, memoryMB: Int? = nil, memoryEstimated: Bool = false) {
            self.title = title
            self.detail = detail
            self.cpu = cpu
            self.memoryMB = memoryMB
            self.memoryEstimated = memoryEstimated
        }
    }

    /// Fusionne les usages de même titre, trie par CPU puis mémoire, et ajoute le reste : CPU total moins CPU attribué,
    /// empreinte moins mémoire connue, jamais négatifs. Les lignes à moins de `minCPU` % sans mémoire ni détail sont
    /// omises (bruit), mais leur CPU reste compté hors du reste.
    public static func lines(_ usages: [Usage], totalCPU: Double, footprintMB: Int, restTitle: String,
                             minCPU: Double = 1) -> [Line] {
        var merged: [String: Usage] = [:]
        var order: [String] = []
        for usage in usages {
            guard let previous = merged[usage.title] else {
                merged[usage.title] = usage
                order.append(usage.title)
                continue
            }
            let cpu: Double? = (previous.cpu == nil && usage.cpu == nil) ? nil : (previous.cpu ?? 0) + (usage.cpu ?? 0)
            let memory: Int? = (previous.memoryMB == nil && usage.memoryMB == nil) ? nil
                : (previous.memoryMB ?? 0) + (usage.memoryMB ?? 0)
            merged[usage.title] = Usage(title: usage.title, detail: previous.detail ?? usage.detail, cpu: cpu, memoryMB: memory,
                                        memoryEstimated: previous.memoryEstimated || usage.memoryEstimated)
        }
        let all = order.compactMap { merged[$0] }
        let attributedCPU = all.reduce(0) { $0 + ($1.cpu ?? 0) }
        let knownMemory = all.reduce(0) { $0 + ($1.memoryMB ?? 0) }
        let shown = all
            .filter { ($0.cpu ?? 0) >= minCPU || $0.memoryMB != nil || $0.detail != nil }
            .sorted { (($0.cpu ?? 0), $0.memoryMB ?? 0, $1.title) > (($1.cpu ?? 0), $1.memoryMB ?? 0, $0.title) }
            .map { Line(title: $0.title, detail: $0.detail, cpu: $0.cpu, memoryMB: $0.memoryMB,
                        memoryEstimated: $0.memoryEstimated, isRest: false) }
        let rest = Line(title: restTitle, detail: nil, cpu: max(0, totalCPU - attributedCPU),
                        memoryMB: max(0, footprintMB - knownMemory), memoryEstimated: true, isRest: true)
        return shown + [rest]
    }
}
