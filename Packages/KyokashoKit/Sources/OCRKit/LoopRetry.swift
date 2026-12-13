// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Règles de la relance des pages en boucle (PLAN-OVIS-BOUCLES-001, AV-BOUCLES-02), sans IA ni écran.
public enum LoopRetry {
    /// Écrit `text` à la place du fichier seulement s'il porte du texte et ne boucle pas (DEC-02). Sinon le fichier reste
    /// tel quel, octet pour octet. `normalize` : forme lue ensuite par l'app, la seule à juger. Vrai si écrit.
    ///
    /// `dropping` : traductions de l'ancien texte, qui partent avec lui. Jamais une traduction périmée à côté d'une nouvelle
    /// lecture : elles sont renommées, la nouvelle lecture (déjà écrite à côté) est mise en place, puis elles sont jetées.
    /// En cas de panne chacune reprend son nom ; celle qui n'y arrive pas reste sur le disque, en « .ancien ». Renommer ne
    /// demande aucune place : un disque plein échoue avant d'avoir touché à quoi que ce soit. `move` : remplacé par les tests.
    public static func replace(at url: URL, with text: String, dropping: [URL] = [], normalize: (String) -> String = { $0 },
                               move: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }) throws -> Bool {
        let shown = normalize(text), files = FileManager.default
        guard !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, RepetitionDetector.find(in: shown) == nil else { return false }
        let fresh = url.appendingPathExtension("nouveau")
        defer { try? files.removeItem(at: fresh) }  // absent après une réussite
        try text.write(to: fresh, atomically: true, encoding: .utf8)
        var aside: [(url: URL, kept: URL)] = []
        do {
            for file in dropping where files.fileExists(atPath: file.path) {
                let kept = file.appendingPathExtension("ancien")
                // Reste d'une panne passée : l'original est là, cette copie ne sert plus.
                if files.fileExists(atPath: kept.path) { try files.removeItem(at: kept) }
                try move(file, kept)
                aside.append((file, kept))
            }
            _ = try files.replaceItemAt(url, withItemAt: fresh)
        } catch {
            for file in aside { try? move(file.kept, file.url) }  // l'erreur d'origine est levée et signalée
            throw error
        }
        for file in aside { try? files.removeItem(at: file.kept) }  // resté là, ce nom n'est lu par personne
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
