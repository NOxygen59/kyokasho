// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Base des manuels livrée dans l'app : `base-etude.zip` et sa fiche `base-etude.json`, posées par `build_ipa.sh`. Une app publiée n'en a
/// pas. La fiche suffit à savoir s'il y a quelque chose à installer : l'archive ne s'ouvre qu'à l'installation.
public struct BundledBase: Codable, Equatable, Sendable {
    public struct Manual: Codable, Equatable, Sendable {
        public let id, title, level: String
        public let control: Int
        public init(id: String, title: String, level: String, control: Int) { (self.id, self.title, self.level, self.control) = (id, title, level, control) }
    }
    public let manuals: [Manual]
    public init(manuals: [Manual]) { self.manuals = manuals }

    /// `new` : jamais installée ; un manuel lu par l'app seule (contrôle 0) ne compte pas. `newer` : l'un d'eux est mieux contrôlé que celui de l'iPad. `partial` : un manuel manque, retiré
    /// par NOxygen59 ou jamais arrivé ; dit dans « Ma base » seulement.
    public enum State: Equatable, Sendable { case new, newer, partial, installed }

    public func state(of books: [StudyBook]) -> State {
        let here = Dictionary(books.map { ($0.id, $0.control) }, uniquingKeysWith: max), known = manuals.filter { here[$0.id, default: 0] > 0 }
        if known.isEmpty { return .new }
        if known.contains(where: { $0.control > here[$0.id, default: 0] }) { return .newer }
        return known.count < manuals.count ? .partial : .installed
    }
}
