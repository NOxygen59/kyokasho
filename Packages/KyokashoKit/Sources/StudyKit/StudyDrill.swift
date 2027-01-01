// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

/// Une séance d'une liste (maquette choisie par NOxygen59 le 01/01/2027) : découvrir, retrouver le sens, puis retrouver le japonais. Un raté
/// revient un peu plus tard, jusqu'à être retrouvé. Aucune date : les révisions restent seules à en donner.
public struct StudyDrill: Equatable, Sendable {
    public enum Step: Int, CaseIterable, Sendable { case discover, meaning, japanese }

    public let ids: [Int]
    /// `nil` : tout est retrouvé.
    public private(set) var step: Step?
    public private(set) var queue: [Int]
    /// Ratés au moins une fois.
    public private(set) var missed: Set<Int> = []

    public init(_ ids: [Int], from step: Step = .discover) {
        self.ids = ids
        self.step = ids.isEmpty ? nil : step
        queue = step == .discover ? ids : ids.shuffled()
    }

    public var current: Int? { step == nil ? nil : queue.first }

    public mutating func pass() {
        guard let step else { return }
        let last = queue.removeFirst()
        guard queue.isEmpty else { return }
        self.step = Step(rawValue: step.rawValue + 1)
        queue = ids.shuffled()
        // Le mot qu'il vient de voir ne se redemande pas aussitôt.
        if queue.count > 1, queue[0] == last { queue.append(queue.removeFirst()) }
    }

    public mutating func miss() {
        guard let step, step != .discover else { return }
        let id = queue.removeFirst()
        missed.insert(id)
        queue.insert(id, at: min(2, queue.count))
    }
}
