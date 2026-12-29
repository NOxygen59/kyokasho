// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Étiquettes d'une définition en mots simples : « nom · très courant » à la place de « n ⭐ ichi news1k ».
///
/// Seuls les codes connus sont traduits ; les autres (domaine, dictionnaire importé) restent des étiquettes, avec leur explication.
enum WordTags {
    /// - Parameter code: étiquette telle que JMdict ou Jitendex l'écrit. `nil` : code inconnu ; vide : rien à en dire.
    static func name(_ code: String) -> String? {
        func text(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .main) }
        switch code.replacingOccurrences(of: "\u{A0}", with: " ") {
        case "n", "n-t", "n-adv", "n-pr": return text("nom")
        case "pn": return text("pronom")
        case "vs": return text("verbe avec する")
        case "vs-s", "vs-i", "vs-c", "vz": return text("verbe en する")
        case "vk": return text("verbe")
        case let verb where verb.range(of: #"^v[1245]"#, options: .regularExpression) != nil: return text("verbe")
        case "vt": return text("transitif")
        case "vi": return text("intransitif")
        case "adj-i", "adj-ix": return text("adjectif en い")
        case "adj-na": return text("adjectif en な")
        case "adj-no": return text("s'emploie avec の")
        case "adj-f", "adj-pn": return text("devant un nom")
        case let adjective where adjective.hasPrefix("adj-"): return text("adjectif")
        case "adv", "adv-to": return text("adverbe")
        case "exp", "id": return text("expression")
        case "int": return text("interjection")
        case "conj": return text("conjonction")
        case "prt": return text("particule")
        case "ctr": return text("compteur")
        case "num": return text("nombre")
        case "pref", "n-pref": return text("préfixe")
        case "suf", "n-suf": return text("suffixe")
        case "aux", "aux-v", "aux-adj", "cop": return text("auxiliaire")
        case "abbr": return text("abréviation")
        case "arch", "obs": return text("ancien")
        case "col": return text("familier")
        case "sl", "net-sl", "m-sl": return text("argot")
        case "vulg", "X": return text("vulgaire")
        case "hon": return text("respectueux")
        case "hum": return text("humble")
        case "pol": return text("poli")
        case "uk": return text("souvent en kana")
        case "on-mim": return text("onomatopée")
        case "rare": return text("rare")
        case "R", "rarely used form": return text("écriture rare")
        case "⛬", "io", "iK", "irregular form": return text("écriture irrégulière")
        case "⚠️", "oK", "old kanji form": return text("écriture ancienne")
        case "ok", "obsolete reading": return text("lecture ancienne")
        case "ateji", "gikun", "ateji form", "special reading": return text("lecture spéciale")
        // Rang dans les journaux et listes de mots : `frequency` le résume. « unc » : non classé.
        case "⭐", "★", "ichi", "spec", "gai", "P", "priority form", "unc": return ""
        case let news where news.range(of: #"^(news\d+k|\d+)$"#, options: .regularExpression) != nil: return ""
        default: return nil
        }
    }

    /// Ce que disent les dictionnaires de la fréquence du mot. `nil` : rien.
    static func frequency(_ codes: [String]) -> String? {
        guard codes.contains(where: { $0 == "⭐" || $0 == "★" || $0 == "P" }) else { return nil }
        let rank = codes.compactMap { $0.hasPrefix("news") ? Int($0.dropFirst(4).dropLast()) : nil }.min()
        // « ichi » : vocabulaire de base ; « news12k » : parmi les 12 000 mots les plus lus dans la presse.
        return codes.contains("ichi") || rank ?? .max <= 12 ? String(localized: "très courant", bundle: .main) : String(localized: "courant", bundle: .main)
    }

    /// Ligne sous le mot, puis étiquettes restantes.
    static func line(_ tags: [TagRow]) -> (text: String, others: [TagRow]) {
        let codes = tags.map(\.name)
        var words: [String] = [], others: [TagRow] = []
        for tag in tags where !tag.name.isEmpty {
            // « verbe, intransitif, transitif » n'apprend rien : le verbe est les deux.
            if ["vt", "vi"].contains(tag.name), codes.contains("vt"), codes.contains("vi") { continue }
            guard let name = name(tag.name) else { others.append(tag); continue }
            if !name.isEmpty, !words.contains(name) { words.append(name) }
        }
        return ([words.joined(separator: ", "), frequency(codes) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), others)
    }
}
