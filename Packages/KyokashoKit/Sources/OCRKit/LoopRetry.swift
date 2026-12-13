// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Règles de la relance des pages en boucle (PLAN-OVIS-BOUCLES-001, AV-BOUCLES-02), sans IA ni écran.
public enum LoopRetry {
    /// Écrit `text` à la place du fichier seulement s'il porte du texte et ne boucle pas (DEC-02). Sinon le fichier reste
    /// tel quel, octet pour octet. `normalize` : forme lue ensuite par l'app, la seule à juger. Vrai si écrit.
    ///
    /// `dropping` : traductions de l'ancien texte. Elles partent avant l'écriture, et reviennent si l'une d'elles ne peut
    /// pas être effacée ou si l'écriture échoue : jamais une traduction périmée à côté d'une nouvelle lecture.
    public static func replace(at url: URL, with text: String, dropping: [URL] = [], normalize: (String) -> String = { $0 }) throws -> Bool {
        let shown = normalize(text)
        guard !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, RepetitionDetector.find(in: shown) == nil else { return false }
        var dropped: [(url: URL, data: Data)] = []
        do {
            for file in dropping where FileManager.default.fileExists(atPath: file.path) {
                let data = try Data(contentsOf: file)
                try FileManager.default.removeItem(at: file)
                dropped.append((file, data))
            }
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            for file in dropped { try file.data.write(to: file.url, options: .atomic) }
            throw error
        }
        return true
    }

    /// Traductions à refaire après le passage d'Ovis, dans l'ordre des pages. `looping` : traductions en boucle demandées,
    /// par page. `reread` : pages relues avec succès et langues qu'elles avaient (DEC-05). `kept` : pages dont la lecture
    /// a été refusée ; rien n'y change, pas même une traduction en boucle (§ 6.1).
    public static func translations(looping: [Int: Set<String>], reread: [Int: Set<String>], kept: Set<Int>) -> [(page: Int, language: String)] {
        looping.merging(reread) { $0.union($1) }.filter { !kept.contains($0.key) }
            .sorted { $0.key < $1.key }
            .flatMap { page, languages in languages.sorted().map { (page: page, language: $0) } }
    }
}
