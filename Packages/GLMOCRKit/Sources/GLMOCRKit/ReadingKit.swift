// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import OCRKit

/// Ce qui lit les pages avec l'IA (PLAN-FIN-KITS-001). Un kit se choisit et s'installe d'un bloc ; toute l'app passe par
/// `read`, et la lecture finale porte toujours la clé de fichier `ovisocr2`, quel que soit le kit.
public enum ReadingKit: String, CaseIterable, Sendable {
    /// OvisOCR3, puis PaddleOCR-VL sur ce qu'il lui désigne.
    case auto
    /// OvisOCR3 seul.
    case fast
    /// Ancien lecteur, gardé tant que le nouveau kit n'est pas validé sur l'iPad.
    case ovis2

    public static let key = "analysis.kit"

    public var models: [ModelSpec] {
        switch self {
        case .auto: return ModelSpec.duoModels
        case .fast: return [.ovisocr3]
        case .ovis2: return [.ovisocr2]
        }
    }

    public func isInstalled(in store: ModelStore = .shared) -> Bool { models.allSatisfy(store.isInstalled) }

    /// Kit choisi s'il est installé, sinon le premier qui l'est ; `nil` : aucune lecture IA possible.
    public static var current: ReadingKit? { pick(UserDefaults.standard.string(forKey: key)) { $0.isInstalled() } }

    static func pick(_ choice: String?, installed: (ReadingKit) -> Bool) -> ReadingKit? {
        if let choice = choice.flatMap(ReadingKit.init), installed(choice) { return choice }
        return allCases.first(where: installed)
    }

    /// Une page → Markdown. Annulée : lève `CancellationError`, ou rend un texte partiel que l'appelant jette.
    /// `replacing` : la page a déjà une lecture, une nouvelle incomplète est refusée.
    /// shortcut: kit Auto, les deux modèles sont rechargés à chaque page ; passer la lecture à l'ouverture par `DeepChain` si c'est trop lent sur l'iPad.
    public func read(_ input: OCRInput, language: OCRTargetLanguage, maxTokens: Int, antiLoop: Bool = false, replacing: Bool = false,
                     store: ModelStore = .shared) async throws -> String {
        guard self != .ovis2 else { return try await OvisOCR2Reader(store: store, language: language).read(input, maxTokens: maxTokens, antiLoop: antiLoop, replacing: replacing) }
        let reader = DuoReader(store: store, alone: self == .fast)
        var page = try await reader.first(input)
        try Task.checkCancellation()
        if !page.wanted.isEmpty {
            await reader.release(.first)
            page.second = try await reader.second(input, page)
            try Task.checkCancellation()
        }
        let result = DeepReading.merge(page)
        if replacing, result.incomplete { throw OCRError.engineFailed(String(localized: "Nouvelle lecture incomplète : l'ancienne est gardée.", bundle: .main)) }
        return result.markdown
    }

    public func unload() async {
        for model in models { await GLMModel.shared.unload(directory: ModelStore.shared.directory(model)) }
    }
}
